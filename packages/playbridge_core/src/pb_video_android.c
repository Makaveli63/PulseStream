// SPDX-License-Identifier: AGPL-3.0-only
//
// Android video path: H.264/H.265 -> AMediaCodec (hardware) rendering
// directly into the Surface of a Flutter SurfaceProducer texture.

#include "pb_internal.h"
#include "pb_android.h"

#include <chiaki/thread.h>

#include <android/native_window.h>
#include <media/NdkMediaCodec.h>
#include <media/NdkMediaFormat.h>

#include <string.h>
#include <time.h>

#define INPUT_TIMEOUT_US 10000
#define OUTPUT_TIMEOUT_US 10000

typedef struct {
	ChiakiMutex mutex;
	bool mutex_init;
	ANativeWindow *window;
	AMediaCodec *codec;
	ChiakiThread output_thread;
	volatile bool output_running;
	bool wanted; // a session wants video
	PBVideoParams params;
	uint64_t timestamp_us;
	volatile uint64_t presented;
	volatile int32_t out_w;
	volatile int32_t out_h;
} PBAndroidVideo;

static PBAndroidVideo g;

static void ensure_mutex(void)
{
	if(!g.mutex_init)
	{
		chiaki_mutex_init(&g.mutex, false);
		g.mutex_init = true;
	}
}

static int64_t now_ns(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts); // same clock as System.nanoTime()
	return (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

static void *output_thread_func(void *user)
{
	AMediaCodec *codec = user;
	// Frame pacing: frames that come out of the decoder in a burst (network
	// jitter) are given evenly spaced display times instead of all being
	// shown at once (the screen would then drop some: stutter). At most two
	// frames ahead, and the lead melts away when the stream is steady.
	const int64_t interval = 1000000000LL / (g.params.fps > 0 ? g.params.fps : 60);
	int64_t next = 0;
	int ahead = 0;
	while(g.output_running)
	{
		AMediaCodecBufferInfo info;
		ssize_t idx = AMediaCodec_dequeueOutputBuffer(codec, &info, OUTPUT_TIMEOUT_US);
		if(idx >= 0)
		{
			if(info.size != 0)
			{
				int64_t now = now_ns();
				int64_t t = pb_low_latency ? now : next; // lowest latency: no pacing
				if(t < now)
					t = now;
				if(t > now + 2 * interval)
					t = now + 2 * interval;
				if(t - now > interval / 2)
				{
					if(++ahead > 20) // a third of a second behind for nothing: catch up
						t -= interval / 8;
				}
				else
					ahead = 0;
				if(t < now)
					t = now;
				AMediaCodec_releaseOutputBufferAtTime(codec, (size_t)idx, t);
				next = t + interval;
			}
			else
				AMediaCodec_releaseOutputBuffer(codec, (size_t)idx, false);
			if(info.size != 0)
				g.presented++;
			if(info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM)
				break;
		}
		else if(idx == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED)
		{
			AMediaFormat *format = AMediaCodec_getOutputFormat(codec);
			int32_t w = 0, h = 0;
			AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_WIDTH, &w);
			AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_HEIGHT, &h);
			g.out_w = w;
			g.out_h = h;
			AMediaFormat_delete(format);
			CHIAKI_LOGI(&pb_log, "MediaCodec output format: %dx%d", w, h);
		}
	}
	return NULL;
}

static void codec_destroy_locked(void)
{
	if(!g.codec)
		return;
	g.output_running = false;
	chiaki_thread_join(&g.output_thread, NULL);
	AMediaCodec_stop(g.codec);
	AMediaCodec_delete(g.codec);
	g.codec = NULL;
}

static void codec_create_locked(void)
{
	if(g.codec || !g.window || !g.wanted)
		return;
	const char *mime = chiaki_codec_is_h265(g.params.codec) ? "video/hevc" : "video/avc";
	AMediaCodec *codec = AMediaCodec_createDecoderByType(mime);
	if(!codec)
	{
		CHIAKI_LOGE(&pb_log, "No MediaCodec decoder for %s", mime);
		return;
	}
	AMediaFormat *format = AMediaFormat_new();
	AMediaFormat_setString(format, AMEDIAFORMAT_KEY_MIME, mime);
	AMediaFormat_setInt32(format, AMEDIAFORMAT_KEY_WIDTH, g.params.width);
	AMediaFormat_setInt32(format, AMEDIAFORMAT_KEY_HEIGHT, g.params.height);
	AMediaFormat_setInt32(format, AMEDIAFORMAT_KEY_FRAME_RATE, g.params.fps);
	// Room for a whole key frame in one input buffer (idea from chiaki-jv):
	// a frame split over several buffers corrupts HEVC on many phones.
	{
		int64_t max_in = (int64_t)g.params.width * g.params.height * 3 / 2;
		if(max_in < 2 * 1024 * 1024)
			max_in = 2 * 1024 * 1024;
		AMediaFormat_setInt32(format, AMEDIAFORMAT_KEY_MAX_INPUT_SIZE, (int32_t)max_in);
	}
	// Low-latency decoding (Android 11+, ignored elsewhere) and realtime priority.
	AMediaFormat_setInt32(format, "low-latency", 1);
	AMediaFormat_setInt32(format, "priority", 0);
	// Vendor specific low latency hints (Qualcomm / Exynos / MediaTek).
	AMediaFormat_setInt32(format, "vendor.qti-ext-dec-low-latency.enable", 1);
	AMediaFormat_setInt32(format, "vendor.rtc-ext-dec-low-latency.enable", 1);

	media_status_t r = AMediaCodec_configure(codec, format, g.window, NULL, 0);
	AMediaFormat_delete(format);
	if(r != AMEDIA_OK)
	{
		CHIAKI_LOGE(&pb_log, "AMediaCodec_configure failed: %d", (int)r);
		AMediaCodec_delete(codec);
		return;
	}
	r = AMediaCodec_start(codec);
	if(r != AMEDIA_OK)
	{
		CHIAKI_LOGE(&pb_log, "AMediaCodec_start failed: %d", (int)r);
		AMediaCodec_delete(codec);
		return;
	}
	g.codec = codec;
	g.output_running = true;
	if(chiaki_thread_create(&g.output_thread, output_thread_func, codec) != CHIAKI_ERR_SUCCESS)
	{
		g.output_running = false;
		AMediaCodec_stop(codec);
		AMediaCodec_delete(codec);
		g.codec = NULL;
		return;
	}
	chiaki_thread_set_name(&g.output_thread, "PB Video Out");
	CHIAKI_LOGI(&pb_log, "MediaCodec %s started (%dx%d@%d)", mime, g.params.width, g.params.height, g.params.fps);
}

void pb_android_set_window(ANativeWindow *window)
{
	ensure_mutex();
	chiaki_mutex_lock(&g.mutex);
	if(window == g.window)
	{
		if(window)
			ANativeWindow_release(window);
		chiaki_mutex_unlock(&g.mutex);
		return;
	}
	if(g.codec)
	{
		if(window && AMediaCodec_setOutputSurface(g.codec, window) == AMEDIA_OK)
		{
			// seamless surface swap
		}
		else
			codec_destroy_locked();
	}
	if(g.window)
		ANativeWindow_release(g.window);
	g.window = window;
	codec_create_locked();
	chiaki_mutex_unlock(&g.mutex);
}

ChiakiErrorCode pb_video_start(const PBVideoParams *params)
{
	ensure_mutex();
	chiaki_mutex_lock(&g.mutex);
	codec_destroy_locked();
	g.params = *params;
	g.wanted = true;
	g.timestamp_us = 0;
	g.presented = 0;
	g.out_w = params->width;
	g.out_h = params->height;
	codec_create_locked();
	chiaki_mutex_unlock(&g.mutex);
	return CHIAKI_ERR_SUCCESS;
}

void pb_video_stop(void)
{
	ensure_mutex();
	chiaki_mutex_lock(&g.mutex);
	g.wanted = false;
	codec_destroy_locked();
	chiaki_mutex_unlock(&g.mutex);
}

bool pb_video_sample_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user)
{
	(void)frames_lost;
	(void)frame_recovered;
	(void)user;
	chiaki_mutex_lock(&g.mutex);
	if(!g.codec)
	{
		chiaki_mutex_unlock(&g.mutex);
		return false; // asks the console for a new key frame once we have a surface
	}
	bool ok = true;
	ssize_t idx = AMediaCodec_dequeueInputBuffer(g.codec, INPUT_TIMEOUT_US);
	for(int attempt = 1; idx < 0 && attempt < 3; attempt++)
		idx = AMediaCodec_dequeueInputBuffer(g.codec, INPUT_TIMEOUT_US);
	if(idx < 0)
	{
		CHIAKI_LOGW(&pb_log, "MediaCodec input buffer unavailable, dropping frame");
		ok = false;
	}
	else
	{
		size_t cap = 0;
		uint8_t *in = AMediaCodec_getInputBuffer(g.codec, (size_t)idx, &cap);
		if(!in || buf_size > cap)
		{
			// Never split a frame over several input buffers (the decoder
			// would see broken pieces): hand the buffer back empty and let
			// chiaki ask the console for a fresh key frame (chiaki-jv fix).
			CHIAKI_LOGW(&pb_log, "Frame of %zu bytes larger than decoder buffer (%zu), key frame requested", buf_size, cap);
			AMediaCodec_queueInputBuffer(g.codec, (size_t)idx, 0, 0, g.timestamp_us, 0);
			ok = false;
		}
		else
		{
			memcpy(in, buf, buf_size);
			AMediaCodec_queueInputBuffer(g.codec, (size_t)idx, 0, buf_size, g.timestamp_us, 0);
		}
	}
	g.timestamp_us += 1000000ull / (uint64_t)(g.params.fps > 0 ? g.params.fps : 60);
	chiaki_mutex_unlock(&g.mutex);
	return ok;
}

uint64_t pb_video_frames_presented(void) { return g.presented; }

void pb_video_get_size(int32_t *width, int32_t *height)
{
	*width = g.codec ? g.out_w : 0;
	*height = g.codec ? g.out_h : 0;
}

/* Desktop texture API is not used on Android (MediaCodec renders directly). */
PB_API void pb_video_set_frame_listener(PBFrameListener listener, void *user)
{
	(void)listener;
	(void)user;
}

PB_API int32_t pb_video_acquire_frame(const uint8_t **rgba, int32_t *width, int32_t *height)
{
	*rgba = NULL;
	*width = *height = 0;
	return 0;
}

PB_API void pb_video_release_frame(void) {}
