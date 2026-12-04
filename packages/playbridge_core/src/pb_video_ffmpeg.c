// SPDX-License-Identifier: AGPL-3.0-only
//
// Desktop video path: H.264/H.265 -> FFmpeg (optionally D3D11VA / VAAPI)
// -> RGBA (swscale) -> double buffer -> Flutter pixel-buffer texture.

#include "pb_internal.h"

#include <chiaki/thread.h>
#include <chiaki/time.h>

#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libswscale/swscale.h>
#include <libavutil/opt.h>
#ifdef _WIN32
#define COBJMACROS
#include <libavutil/hwcontext_d3d11va.h>
#endif

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PB_VQ_SIZE 64

typedef struct {
	bool active;
	AVCodecContext *ctx;
	AVBufferRef *hw_device;
	enum AVPixelFormat hw_fmt;
	AVFrame *frame;
	AVFrame *sw_frame;
	AVPacket *pkt;
	struct SwsContext *sws;
	int sws_w, sws_h, sws_fmt, sws_dst;
	AVFrame *rgba_frame;

	uint8_t *back;
	size_t back_cap;

	ChiakiMutex frame_mutex; // protects front/front_w/front_h
	uint8_t *front;
	size_t front_cap;
	int32_t front_w;
	int32_t front_h;

	volatile uint64_t presented;

	// Decoding runs on its own thread: the network thread only queues the
	// packet, so it keeps draining the socket during bursts (no lost packets
	// while a frame is being decoded / converted).
	ChiakiMutex q_mutex;
	ChiakiCond q_cond;
	ChiakiThread q_thread;
	bool q_running;
	uint8_t *q_data[PB_VQ_SIZE];
	size_t q_size[PB_VQ_SIZE];
	int q_head, q_count;
	bool wait_key; // references lost: skip until the next key frame
	uint64_t wait_key_ms; // since when (PS Cloud may ignore the request: give up after 2 s)
	uint64_t n_key; // key frames received (5 s)
	bool chiaki_codec_h265;
	// diagnostics (Journal every 5 s): packets in, frames out of the
	// decoder, frames shown, packets skipped waiting for a key frame
	uint64_t n_in, n_dec, n_shown, n_skip, n_overrun, n_late, stat_ms;
	uint64_t us_dec, us_draw, us_dec_max, us_draw_max; // time spent decoding / drawing (5 s)
} PBVideo;

static PBVideo g_video;
static void *decode_thread(void *user);
static void queue_clear(PBVideo *v);
static bool g_video_mutex_init = false;
static PBFrameListener g_listener = NULL;
static void *g_listener_user = NULL;

PB_API void pb_video_set_frame_listener(PBFrameListener listener, void *user)
{
	g_listener_user = user;
	g_listener = listener;
}

// Tells the texture a new frame is ready (the D3D11 pacer calls it on vblank).
void pb_video_notify_frame(void)
{
	PBFrameListener l = g_listener;
	if(l)
		l(g_listener_user);
}

// FFmpeg's own warnings and errors (corrupt slices, concealment...) into the
// Journal, at most a few per second.
static void pb_av_log(void *avcl, int level, const char *fmt, va_list vl)
{
	(void)avcl;
	if(level > AV_LOG_WARNING)
		return;
	static uint64_t win_ms = 0;
	static int count = 0;
	uint64_t now = chiaki_time_now_monotonic_ms();
	if(now - win_ms > 1000)
	{
		win_ms = now;
		count = 0;
	}
	if(++count > 5)
		return;
	char buf[256];
	vsnprintf(buf, sizeof(buf), fmt, vl);
	size_t n = strlen(buf);
	while(n && (buf[n - 1] == '\n' || buf[n - 1] == '\r'))
		buf[--n] = 0;
	if(n)
		CHIAKI_LOGW(&pb_log, "FFmpeg: %s", buf);
}

static void video_stats(PBVideo *v)
{
	uint64_t now = chiaki_time_now_monotonic_ms();
	if(!v->stat_ms)
	{
		v->stat_ms = now;
		return;
	}
	if(now - v->stat_ms < 5000)
		return;
	CHIAKI_LOGI(&pb_log, "Vidéo 5 s : reçues %llu (clés %llu), décodées %llu, affichées %llu, en retard %llu, sautées %llu, débordements %llu, "
			"décodage %.1f ms (max %.0f), affichage %.1f ms (max %.0f) (%s)",
			(unsigned long long)v->n_in, (unsigned long long)v->n_key, (unsigned long long)v->n_dec, (unsigned long long)v->n_shown,
			(unsigned long long)v->n_late, (unsigned long long)v->n_skip, (unsigned long long)v->n_overrun,
			v->n_dec ? (double)v->us_dec / (double)v->n_dec / 1000.0 : 0.0, (double)v->us_dec_max / 1000.0,
			v->n_shown ? (double)v->us_draw / (double)v->n_shown / 1000.0 : 0.0, (double)v->us_draw_max / 1000.0,
			v->hw_device ? (v->hw_fmt == AV_PIX_FMT_D3D11 ? "d3d11va" : av_get_pix_fmt_name(v->hw_fmt)) : "logiciel");
	v->n_in = v->n_dec = v->n_shown = v->n_skip = v->n_overrun = v->n_late = v->n_key = 0;
	v->us_dec = v->us_draw = v->us_dec_max = v->us_draw_max = 0;
	v->stat_ms = now;
}

static void ensure_mutex(void)
{
	if(!g_video_mutex_init)
	{
		chiaki_mutex_init(&g_video.frame_mutex, false);
		chiaki_mutex_init(&g_video.q_mutex, false);
		chiaki_cond_init(&g_video.q_cond);
		g_video_mutex_init = true;
	}
}

PB_API int32_t pb_video_acquire_frame(const uint8_t **rgba, int32_t *width, int32_t *height)
{
	ensure_mutex();
	chiaki_mutex_lock(&g_video.frame_mutex);
	if(!g_video.front || g_video.front_w <= 0)
	{
		*rgba = NULL;
		*width = *height = 0;
		return 0;
	}
	*rgba = g_video.front;
	*width = g_video.front_w;
	*height = g_video.front_h;
	return 1;
}

PB_API void pb_video_release_frame(void)
{
	chiaki_mutex_unlock(&g_video.frame_mutex);
}

static enum AVPixelFormat get_format(AVCodecContext *ctx, const enum AVPixelFormat *fmts)
{
	PBVideo *v = ctx->opaque;
	for(const enum AVPixelFormat *p = fmts; *p != AV_PIX_FMT_NONE; p++)
	{
		if(v->hw_device && *p == v->hw_fmt)
		{
#ifdef _WIN32
			// Like PXPlay: decoder textures also bindable as shader resources,
			// so the renderer samples them directly.
			if(*p == AV_PIX_FMT_D3D11 && pb_d3d11_device() && ctx->hw_device_ctx)
			{
				AVBufferRef *fr = NULL;
				if(avcodec_get_hw_frames_parameters(ctx, ctx->hw_device_ctx, AV_PIX_FMT_D3D11, &fr) >= 0)
				{
					AVHWFramesContext *fc = (AVHWFramesContext *)fr->data;
					AVD3D11VAFramesContext *hw = fc->hwctx;
					hw->BindFlags |= D3D11_BIND_SHADER_RESOURCE;
					if(av_hwframe_ctx_init(fr) >= 0)
					{
						av_buffer_unref(&ctx->hw_frames_ctx);
						ctx->hw_frames_ctx = fr;
						CHIAKI_LOGI(&pb_log, "D3D11 hw_frames_ctx %dx%d, SRV bind forced", fc->width, fc->height);
					}
					else
					{
						av_buffer_unref(&fr);
						CHIAKI_LOGW(&pb_log, "D3D11: SRV-bindable decoder surfaces refused, default pool");
					}
				}
			}
#endif
			return *p;
		}
	}
	// software fallback: first non hw-accel format
	for(const enum AVPixelFormat *p = fmts; *p != AV_PIX_FMT_NONE; p++)
	{
		const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get(*p);
		if(desc && !(desc->flags & AV_PIX_FMT_FLAG_HWACCEL))
			return *p;
	}
	return fmts[0];
}

static void try_init_hw(PBVideo *v, const AVCodec *codec)
{
#if defined(_WIN32)
	enum AVHWDeviceType types[] = { AV_HWDEVICE_TYPE_D3D11VA, AV_HWDEVICE_TYPE_DXVA2, AV_HWDEVICE_TYPE_CUDA };
#elif defined(__APPLE__)
	enum AVHWDeviceType types[] = { AV_HWDEVICE_TYPE_VIDEOTOOLBOX };
#else
	enum AVHWDeviceType types[] = { AV_HWDEVICE_TYPE_VAAPI, AV_HWDEVICE_TYPE_CUDA, AV_HWDEVICE_TYPE_VDPAU };
#endif
	for(size_t t = 0; t < sizeof(types) / sizeof(types[0]); t++)
	{
		enum AVPixelFormat fmt = AV_PIX_FMT_NONE;
		for(int i = 0;; i++)
		{
			const AVCodecHWConfig *config = avcodec_get_hw_config(codec, i);
			if(!config)
				break;
			if((config->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX) && config->device_type == types[t])
			{
				fmt = config->pix_fmt;
				break;
			}
		}
		if(fmt == AV_PIX_FMT_NONE)
			continue;
#ifdef _WIN32
		// Decode on the device the GPU presenter renders with, so frames
		// never leave the GPU.
		if(types[t] == AV_HWDEVICE_TYPE_D3D11VA && pb_d3d11_device())
		{
			AVBufferRef *ref = av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_D3D11VA);
			if(ref)
			{
				AVD3D11VADeviceContext *hw = (AVD3D11VADeviceContext *)((AVHWDeviceContext *)ref->data)->hwctx;
				hw->device = (ID3D11Device *)pb_d3d11_device();
				ID3D11Device_AddRef(hw->device);
				if(av_hwdevice_ctx_init(ref) >= 0)
				{
					v->hw_device = ref;
					v->hw_fmt = fmt;
					CHIAKI_LOGI(&pb_log, "Hardware decoding enabled (d3d11va, zero-copy to the screen)");
					return;
				}
				av_buffer_unref(&ref);
			}
		}
#endif
		if(av_hwdevice_ctx_create(&v->hw_device, types[t], NULL, NULL, 0) < 0)
		{
			v->hw_device = NULL;
			continue;
		}
		v->hw_fmt = fmt;
		CHIAKI_LOGI(&pb_log, "Hardware decoding enabled (%s)", av_hwdevice_get_type_name(types[t]));
		return;
	}
	CHIAKI_LOGW(&pb_log, "No hardware decoder available, using software decoding");
}

ChiakiErrorCode pb_video_start(const PBVideoParams *params)
{
	ensure_mutex();
	pb_video_stop();
	PBVideo *v = &g_video;
	av_log_set_callback(pb_av_log);
	v->n_in = v->n_dec = v->n_shown = v->n_skip = v->n_overrun = v->n_late = 0;
	v->us_dec = v->us_draw = v->us_dec_max = v->us_draw_max = 0;
	v->stat_ms = 0;
#ifdef _WIN32
	pb_d3d11_reset_pacing();
#endif

	const AVCodec *codec = avcodec_find_decoder(chiaki_codec_is_h265(params->codec) ? AV_CODEC_ID_HEVC : AV_CODEC_ID_H264);
	if(!codec)
	{
		CHIAKI_LOGE(&pb_log, "FFmpeg has no decoder for the requested codec");
		return CHIAKI_ERR_UNKNOWN;
	}
	v->ctx = avcodec_alloc_context3(codec);
	if(!v->ctx)
		return CHIAKI_ERR_MEMORY;
	v->ctx->opaque = v;
	v->ctx->flags |= AV_CODEC_FLAG_LOW_DELAY;
	v->ctx->get_format = get_format;
	v->chiaki_codec_h265 = chiaki_codec_is_h265(params->codec);
	v->wait_key = false;

	v->hw_device = NULL;
	v->hw_fmt = AV_PIX_FMT_NONE;
	if(params->hw_decode)
	{
		try_init_hw(v, codec);
		if(v->hw_device)
			v->ctx->hw_device_ctx = av_buffer_ref(v->hw_device);
	}
	if(v->hw_device)
	{
		v->ctx->thread_type = FF_THREAD_SLICE;
		v->ctx->thread_count = 1;
	}
	else
	{
		// The console sends one slice per frame, so slice threads leave a
		// single core decoding: too slow for 1080p60 on many PCs. Three frame
		// threads keep up for about two frames (~33 ms) of extra latency.
		v->ctx->flags &= ~AV_CODEC_FLAG_LOW_DELAY;
		v->ctx->thread_type = FF_THREAD_FRAME | FF_THREAD_SLICE;
		v->ctx->thread_count = 3;
	}

	if(avcodec_open2(v->ctx, codec, NULL) < 0)
	{
		CHIAKI_LOGE(&pb_log, "avcodec_open2 failed");
		pb_video_stop();
		return CHIAKI_ERR_UNKNOWN;
	}
	v->frame = av_frame_alloc();
	v->sw_frame = av_frame_alloc();
	v->pkt = av_packet_alloc();
	if(!v->frame || !v->sw_frame || !v->pkt)
	{
		pb_video_stop();
		return CHIAKI_ERR_MEMORY;
	}
	v->presented = 0;
	chiaki_mutex_lock(&v->q_mutex);
	queue_clear(v);
	v->q_running = true;
	chiaki_mutex_unlock(&v->q_mutex);
	if(chiaki_thread_create(&v->q_thread, decode_thread, v) != CHIAKI_ERR_SUCCESS)
	{
		v->q_running = false;
		pb_video_stop();
		return CHIAKI_ERR_THREAD;
	}
	chiaki_thread_set_name(&v->q_thread, "PB Video Decode");
	v->active = true;
	return CHIAKI_ERR_SUCCESS;
}

void pb_video_stop(void)
{
	ensure_mutex();
	PBVideo *v = &g_video;
	v->active = false;
	chiaki_mutex_lock(&v->q_mutex);
	bool was_running = v->q_running;
	v->q_running = false;
	chiaki_cond_signal(&v->q_cond);
	chiaki_mutex_unlock(&v->q_mutex);
	if(was_running)
		chiaki_thread_join(&v->q_thread, NULL);
	chiaki_mutex_lock(&v->q_mutex);
	queue_clear(v);
	chiaki_mutex_unlock(&v->q_mutex);
	if(v->ctx)
		avcodec_free_context(&v->ctx);
	if(v->hw_device)
		av_buffer_unref(&v->hw_device);
	if(v->frame)
		av_frame_free(&v->frame);
	if(v->sw_frame)
		av_frame_free(&v->sw_frame);
	if(v->pkt)
		av_packet_free(&v->pkt);
	if(v->sws)
	{
		sws_freeContext(v->sws);
		v->sws = NULL;
	}
	if(v->rgba_frame)
		av_frame_free(&v->rgba_frame);
	free(v->back);
	v->back = NULL;
	v->back_cap = 0;
	chiaki_mutex_lock(&v->frame_mutex);
	v->front_w = v->front_h = 0; // keep the buffer, the texture may still read it
	chiaki_mutex_unlock(&v->frame_mutex);
}

static void keep_buffer(void *opaque, uint8_t *data)
{
	(void)opaque;
	(void)data;
}

static void present_frame(PBVideo *v, AVFrame *src)
{
	int w = src->width, h = src->height;
	size_t needed = (size_t)w * (size_t)h * 4;
	if(v->back_cap < needed)
	{
		uint8_t *nb = realloc(v->back, needed);
		if(!nb)
			return;
		v->back = nb;
		v->back_cap = needed;
	}
#ifdef _WIN32
	const bool gpu = pb_d3d11_device() != NULL;
#else
	const bool gpu = false;
#endif
	const int dst_fmt = gpu ? AV_PIX_FMT_BGRA : AV_PIX_FMT_RGBA;
	if(!v->sws || v->sws_w != w || v->sws_h != h || v->sws_fmt != src->format || v->sws_dst != dst_fmt)
	{
		// Colour conversion of a 1080p frame takes most of a core: split it
		// over several threads (slice threading of sws_scale_frame).
		if(v->sws)
			sws_freeContext(v->sws);
		v->sws = sws_alloc_context();
		if(!v->sws)
			return;
		av_opt_set_int(v->sws, "srcw", w, 0);
		av_opt_set_int(v->sws, "srch", h, 0);
		av_opt_set_int(v->sws, "src_format", src->format, 0);
		av_opt_set_int(v->sws, "dstw", w, 0);
		av_opt_set_int(v->sws, "dsth", h, 0);
		av_opt_set_int(v->sws, "dst_format", dst_fmt, 0);
		av_opt_set_int(v->sws, "sws_flags", SWS_FAST_BILINEAR, 0);
		av_opt_set_int(v->sws, "threads", 0, 0); // one per core
		if(sws_init_context(v->sws, NULL, NULL) < 0)
		{
			sws_freeContext(v->sws);
			v->sws = NULL;
			return;
		}
		v->sws_w = w;
		v->sws_h = h;
		v->sws_fmt = src->format;
		v->sws_dst = dst_fmt;
	}
	if(!v->rgba_frame && !(v->rgba_frame = av_frame_alloc()))
		return;
	AVFrame *dst = v->rgba_frame;
	av_frame_unref(dst);
	dst->format = dst_fmt;
	dst->width = w;
	dst->height = h;
	dst->data[0] = v->back;
	dst->linesize[0] = w * 4;
	// sws_scale_frame() allocates a buffer of its own when the frame has
	// none (recent FFmpeg): our image would then stay black. Wrap ours.
	dst->buf[0] = av_buffer_create(v->back, v->back_cap, keep_buffer, NULL, 0);
	if(!dst->buf[0])
		return;
	int sr = sws_scale_frame(v->sws, dst, src);
	bool ours = dst->data[0] == v->back;
	av_frame_unref(dst);
	if(sr < 0 || !ours)
		return;
#ifdef _WIN32
	if(gpu)
	{
		if(pb_d3d11_present_bgra(v->back, w, h))
		{
			chiaki_mutex_lock(&v->frame_mutex);
			v->front_w = w;
			v->front_h = h;
			v->presented++;
			chiaki_mutex_unlock(&v->frame_mutex);
			// (the D3D11 presenter notifies the texture itself, paced on vblank)
		}
		return;
	}
#endif

	chiaki_mutex_lock(&v->frame_mutex);
	uint8_t *tmp = v->front;
	size_t tmp_cap = v->front_cap;
	v->front = v->back;
	v->front_cap = v->back_cap;
	v->front_w = w;
	v->front_h = h;
	v->back = tmp;
	v->back_cap = tmp_cap;
	v->presented++;
	chiaki_mutex_unlock(&v->frame_mutex);

	PBFrameListener l = g_listener;
	if(l)
		l(g_listener_user);
}

// True if the Annex-B access unit holds an IDR / IRAP picture.
static bool is_key_frame(const uint8_t *buf, size_t size, bool h265)
{
	for(size_t i = 0; i + 3 < size; i++)
	{
		if(buf[i] != 0 || buf[i + 1] != 0 || buf[i + 2] != 1)
			continue;
		uint8_t nal = buf[i + 3];
		if(h265)
		{
			int type = (nal >> 1) & 0x3f;
			if(type >= 16 && type <= 21)
				return true;
		}
		else if((nal & 0x1f) == 5)
			return true;
		i += 2;
	}
	return false;
}

static bool queue_pending(PBVideo *v)
{
	chiaki_mutex_lock(&v->q_mutex);
	bool pending = v->q_count > 0;
	chiaki_mutex_unlock(&v->q_mutex);
	return pending;
}

static int queue_backlog(PBVideo *v)
{
	chiaki_mutex_lock(&v->q_mutex);
	int n = v->q_count;
	chiaki_mutex_unlock(&v->q_mutex);
	return n;
}

/** Still waiting for a key frame? Gives up after 2 s (a server that ignores
 *  key frame requests would otherwise freeze the picture for good). */
static bool waiting_key(PBVideo *v)
{
	if(!v->wait_key)
		return false;
	if(chiaki_time_now_monotonic_ms() - v->wait_key_ms > 2000)
	{
		CHIAKI_LOGW(&pb_log, "Pas d'image complète reçue en 2 s : reprise de l'affichage");
		v->wait_key = false;
		return false;
	}
	return true;
}

static void start_wait_key(PBVideo *v)
{
	if(!v->wait_key)
		v->wait_key_ms = chiaki_time_now_monotonic_ms();
	v->wait_key = true;
}

static bool decode_packet(PBVideo *v, uint8_t *buf, size_t buf_size)
{
	video_stats(v);
	if(waiting_key(v))
	{
		if(!is_key_frame(buf, buf_size, v->chiaki_codec_h265))
		{
			v->n_skip++;
			pb_request_idr();
			return false;
		}
		v->wait_key = false;
	}
	v->pkt->data = buf;
	v->pkt->size = (int)buf_size;
	uint64_t t_dec = chiaki_time_now_monotonic_us();
	int r = avcodec_send_packet(v->ctx, v->pkt);
	if(r < 0 && r != AVERROR(EAGAIN))
	{
		char errbuf[128];
		av_strerror(r, errbuf, sizeof(errbuf));
		CHIAKI_LOGW(&pb_log, "avcodec_send_packet: %s", errbuf);
		if(r != AVERROR_EOF && pb_idr_available())
		{
			start_wait_key(v);
			pb_request_idr();
		}
		return false;
	}

	while((r = avcodec_receive_frame(v->ctx, v->frame)) == 0)
	{
		v->n_dec++;
		{
			uint64_t d = chiaki_time_now_monotonic_us() - t_dec;
			v->us_dec += d;
			if(d > v->us_dec_max)
				v->us_dec_max = d;
		}
		// Behind? Skip the GPU download and RGBA conversion (the slow part)
		// of every frame but the newest, so the stream catches up instead of
		// dropping packets the next frames depend on.
		// (Not with D3D11: drawing a frame on the GPU costs almost nothing, and
		// skipping them made the picture stutter on every network burst.)
#ifdef _WIN32
		const bool gpu_present = v->frame->format == AV_PIX_FMT_D3D11 && pb_d3d11_device();
#else
		const bool gpu_present = false;
#endif
		// D3D11 too: when the GPU can't keep up (each drawn frame waits for
		// it), frames pile up here and the picture runs seconds late. Several
		// frames behind: decode them (cheap) but draw only the newest.
		if((!gpu_present && queue_pending(v)) || (gpu_present && queue_backlog(v) >= 3))
		{
			v->n_late++;
			av_frame_unref(v->frame);
			continue;
		}
#ifdef _WIN32
		uint64_t t_draw = chiaki_time_now_monotonic_us();
		if(v->frame->format == AV_PIX_FMT_D3D11 && pb_d3d11_device()
				&& pb_d3d11_present_texture(v->frame->data[0], (int)(intptr_t)v->frame->data[1], v->frame->width, v->frame->height))
		{
			uint64_t d = chiaki_time_now_monotonic_us() - t_draw;
			v->us_draw += d;
			if(d > v->us_draw_max)
				v->us_draw_max = d;
			chiaki_mutex_lock(&v->frame_mutex);
			v->front_w = v->frame->width;
			v->front_h = v->frame->height;
			v->presented++;
			v->n_shown++;
			chiaki_mutex_unlock(&v->frame_mutex);
			av_frame_unref(v->frame);
			continue;
		}
#endif
		AVFrame *src = v->frame;
		if(v->hw_device && v->frame->format == v->hw_fmt)
		{
			if(av_hwframe_transfer_data(v->sw_frame, v->frame, 0) < 0)
			{
				av_frame_unref(v->frame);
				CHIAKI_LOGW(&pb_log, "Failed to download hardware frame");
				return false;
			}
			src = v->sw_frame;
		}
		present_frame(v, src);
		v->n_shown++;
		av_frame_unref(v->sw_frame);
		av_frame_unref(v->frame);
	}
	return true;
}

static void *decode_thread(void *user)
{
	PBVideo *v = user;
	chiaki_mutex_lock(&v->q_mutex);
	while(true)
	{
		while(v->q_running && v->q_count == 0)
			chiaki_cond_wait(&v->q_cond, &v->q_mutex);
		if(!v->q_running)
			break;
		uint8_t *data = v->q_data[v->q_head];
		size_t size = v->q_size[v->q_head];
		v->q_data[v->q_head] = NULL;
		v->q_head = (v->q_head + 1) % PB_VQ_SIZE;
		v->q_count--;
		chiaki_mutex_unlock(&v->q_mutex);
		decode_packet(v, data, size);
		free(data);
		chiaki_mutex_lock(&v->q_mutex);
	}
	chiaki_mutex_unlock(&v->q_mutex);
	return NULL;
}

static void queue_clear(PBVideo *v)
{
	for(int i = 0; i < PB_VQ_SIZE; i++)
	{
		free(v->q_data[i]);
		v->q_data[i] = NULL;
	}
	v->q_head = v->q_count = 0;
}

bool pb_video_sample_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user)
{
	(void)user;
	PBVideo *v = &g_video;
	if(!v->active)
		return false;
	// Waiting for a key frame: refuse the others right here. Returning false
	// tells chiaki's video receiver this frame is NOT a valid reference, so
	// after a loss the console is never told to predict from a picture the
	// decoder doesn't have (that gives blocks of an older image, "smear").
	bool key = is_key_frame(buf, buf_size, v->chiaki_codec_h265);
	// Frames lost on the way: the next ones are predicted from a picture we
	// don't have. Keep the last good one on screen until a key frame (asked
	// for right away), rather than showing smeared, discoloured blocks.
	if(frames_lost > 0 && !frame_recovered && !key && pb_idr_available())
	{
		start_wait_key(v);
		pb_request_idr();
	}
	if(key)
		v->n_key++;
	if(waiting_key(v) && !key)
	{
		v->n_skip++;
		pb_request_idr();
		return false;
	}
	uint8_t *copy = malloc(buf_size + AV_INPUT_BUFFER_PADDING_SIZE);
	if(!copy)
		return false;
	memcpy(copy, buf, buf_size);
	memset(copy + buf_size, 0, AV_INPUT_BUFFER_PADDING_SIZE);
	chiaki_mutex_lock(&v->q_mutex);
	if(v->q_count == PB_VQ_SIZE)
	{
		// decoder hopelessly behind: start over (the next frames resync)
		CHIAKI_LOGW(&pb_log, "Video decoder overrun, dropping %d queued frames", v->q_count);
		queue_clear(v);
		v->n_overrun++;
		if(pb_idr_available())
			start_wait_key(v);
		pb_request_idr();
	}
	v->n_in++;
	int tail = (v->q_head + v->q_count) % PB_VQ_SIZE;
	v->q_data[tail] = copy;
	v->q_size[tail] = buf_size;
	v->q_count++;
	chiaki_cond_signal(&v->q_cond);
	chiaki_mutex_unlock(&v->q_mutex);
	return true;
}

uint64_t pb_video_frames_presented(void)
{
	ensure_mutex();
	chiaki_mutex_lock(&g_video.frame_mutex);
	uint64_t n = g_video.presented;
	chiaki_mutex_unlock(&g_video.frame_mutex);
	return n;
}

void pb_video_get_size(int32_t *width, int32_t *height)
{
	ensure_mutex();
	chiaki_mutex_lock(&g_video.frame_mutex);
	*width = g_video.front_w;
	*height = g_video.front_h;
	chiaki_mutex_unlock(&g_video.frame_mutex);
}
