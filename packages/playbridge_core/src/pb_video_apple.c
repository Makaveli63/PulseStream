// SPDX-License-Identifier: AGPL-3.0-only
//
// iOS / Apple video path: H.264 / H.265 (Annex B from the console)
// -> VideoToolbox hardware decoder -> BGRA CVPixelBuffer (IOSurface backed)
// -> Flutter texture (the plugin returns the latest buffer from
// copyPixelBuffer, zero copy).

#include "pb_internal.h"

#include <chiaki/thread.h>

#include <CoreFoundation/CoreFoundation.h>
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>

#include <stdlib.h>
#include <string.h>

#define MAX_PARAM_SET 512

typedef struct {
	bool active;
	bool hevc;
	PBVideoParams params;
	VTDecompressionSessionRef session;
	CMVideoFormatDescriptionRef format;

	// parameter sets seen in the stream (H.264: SPS/PPS, H.265: VPS/SPS/PPS)
	uint8_t vps[MAX_PARAM_SET], sps[MAX_PARAM_SET], pps[MAX_PARAM_SET];
	size_t vps_size, sps_size, pps_size;
	bool params_dirty;

	ChiakiMutex mutex; // protects latest / width / height
	bool mutex_init;
	CVPixelBufferRef latest;
	// frames waiting to be shown, one per screen refresh (pb_video_advance)
	CVPixelBufferRef queue[3];
	int qn;
	int backlog;
	int32_t width, height;
	volatile uint64_t presented;
} PBAppleVideo;

static PBAppleVideo g;
static int g_cb_errors = 0, g_decode_errors = 0; // logged at most 10 times per session
static PBFrameListener g_listener = NULL;
static void *g_listener_user = NULL;
static volatile bool g_paced = false; // the plugin calls pb_video_advance on each refresh

static void ensure_mutex(void)
{
	if(!g.mutex_init)
	{
		chiaki_mutex_init(&g.mutex, false);
		g.mutex_init = true;
	}
}

PB_API void pb_video_set_frame_listener(PBFrameListener listener, void *user)
{
	g_listener_user = user;
	g_listener = listener;
}

/** Latest decoded frame, retained (+1) for Flutter's copyPixelBuffer. */
PB_API void *pb_video_copy_pixel_buffer(void)
{
	ensure_mutex();
	chiaki_mutex_lock(&g.mutex);
	CVPixelBufferRef pb = g.latest;
	if(pb)
		CVPixelBufferRetain(pb);
	chiaki_mutex_unlock(&g.mutex);
	return pb;
}

/**
 * Called on every display refresh (CADisplayLink): shows the next waiting
 * frame. Network bursts thus come out evenly spaced instead of being dropped
 * (stutter). Returns 1 if a new frame is now current.
 */
PB_API int32_t pb_video_advance(void)
{
	ensure_mutex();
	g_paced = true;
	CVPixelBufferRef old = NULL;
	int32_t shown = 0;
	chiaki_mutex_lock(&g.mutex);
	if(g.qn > 0)
	{
		int take = 0;
		if(pb_low_latency)
			take = g.qn - 1; // lowest latency: newest frame right away
		else if(g.qn > 1)
		{
			if(++g.backlog > 20) // a frame late for a third of a second: catch up
			{
				take = 1;
				g.backlog = 0;
			}
		}
		else
			g.backlog = 0;
		for(int i = 0; i < take; i++)
			CVPixelBufferRelease(g.queue[i]);
		old = g.latest;
		g.latest = g.queue[take];
		for(int i = take + 1; i < g.qn; i++)
			g.queue[i - take - 1] = g.queue[i];
		g.qn -= take + 1;
		g.width = (int32_t)CVPixelBufferGetWidth(g.latest);
		g.height = (int32_t)CVPixelBufferGetHeight(g.latest);
		shown = 1;
	}
	chiaki_mutex_unlock(&g.mutex);
	if(old)
		CVPixelBufferRelease(old);
	return shown;
}

/* Desktop RGBA API, unused on Apple platforms. */
PB_API int32_t pb_video_acquire_frame(const uint8_t **rgba, int32_t *width, int32_t *height)
{
	*rgba = NULL;
	*width = *height = 0;
	return 0;
}

PB_API void pb_video_release_frame(void) {}

static void output_callback(void *ref, void *frame_ref, OSStatus status, VTDecodeInfoFlags flags,
		CVImageBufferRef image, CMTime pts, CMTime duration)
{
	(void)ref;
	(void)frame_ref;
	(void)flags;
	(void)pts;
	(void)duration;
	if(status != noErr || !image)
	{
		if(g_cb_errors++ < 10)
			CHIAKI_LOGE(&pb_log, "VideoToolbox decode error %d", (int)status);
		return;
	}
	if(g.presented == 0)
		CHIAKI_LOGI(&pb_log, "VideoToolbox: first frame %dx%d", (int)CVPixelBufferGetWidth(image),
				(int)CVPixelBufferGetHeight(image));
	CVPixelBufferRetain(image);
	CVPixelBufferRef old = NULL;
	chiaki_mutex_lock(&g.mutex);
	if(g_paced)
	{
		if(g.qn >= 2) // never more than 2 frames behind
		{
			old = g.queue[0];
			for(int i = 1; i < g.qn; i++)
				g.queue[i - 1] = g.queue[i];
			g.qn--;
		}
		g.queue[g.qn++] = image;
	}
	else
	{
		old = g.latest;
		g.latest = image;
		g.width = (int32_t)CVPixelBufferGetWidth(image);
		g.height = (int32_t)CVPixelBufferGetHeight(image);
	}
	chiaki_mutex_unlock(&g.mutex);
	if(old)
		CVPixelBufferRelease(old);
	g.presented++;
	if(g.presented % 600 == 0)
		CHIAKI_LOGI(&pb_log, "VideoToolbox: %llu frames decoded", (unsigned long long)g.presented);
	PBFrameListener l = g_listener;
	if(l && !g_paced)
		l(g_listener_user);
}

static void destroy_session(void)
{
	if(g.session)
	{
		VTDecompressionSessionWaitForAsynchronousFrames(g.session);
		VTDecompressionSessionInvalidate(g.session);
		CFRelease(g.session);
		g.session = NULL;
	}
	if(g.format)
	{
		CFRelease(g.format);
		g.format = NULL;
	}
}

static bool create_session(void)
{
	destroy_session();
	OSStatus st;
	if(g.hevc)
	{
		if(!g.vps_size || !g.sps_size || !g.pps_size)
			return false;
		const uint8_t *sets[3] = { g.vps, g.sps, g.pps };
		const size_t sizes[3] = { g.vps_size, g.sps_size, g.pps_size };
		st = CMVideoFormatDescriptionCreateFromHEVCParameterSets(kCFAllocatorDefault, 3, sets, sizes, 4, NULL, &g.format);
	}
	else
	{
		if(!g.sps_size || !g.pps_size)
			return false;
		const uint8_t *sets[2] = { g.sps, g.pps };
		const size_t sizes[2] = { g.sps_size, g.pps_size };
		st = CMVideoFormatDescriptionCreateFromH264ParameterSets(kCFAllocatorDefault, 2, sets, sizes, 4, &g.format);
	}
	if(st != noErr)
	{
		CHIAKI_LOGE(&pb_log, "VideoToolbox: invalid parameter sets (%d), sps %zu pps %zu vps %zu bytes", (int)st,
				g.sps_size, g.pps_size, g.vps_size);
		return false;
	}

	int32_t fmt = kCVPixelFormatType_32BGRA;
	CFNumberRef fmt_num = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &fmt);
	CFDictionaryRef empty = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0,
			&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	const void *keys[] = { kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey,
		kCVPixelBufferMetalCompatibilityKey };
	const void *values[] = { fmt_num, empty, kCFBooleanTrue };
	CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 3,
			&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);

	// ask for low-latency real-time decoding
	const void *skeys[] = { kVTDecompressionPropertyKey_RealTime };
	const void *svals[] = { kCFBooleanTrue };
	CFDictionaryRef spec = CFDictionaryCreate(kCFAllocatorDefault, skeys, svals, 1,
			&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);

	VTDecompressionOutputCallbackRecord cb = { output_callback, NULL };
	st = VTDecompressionSessionCreate(kCFAllocatorDefault, g.format, NULL, attrs, &cb, &g.session);
	if(st == noErr)
		VTSessionSetProperties(g.session, spec);
	CFRelease(spec);
	CFRelease(attrs);
	CFRelease(empty);
	CFRelease(fmt_num);
	if(st != noErr)
	{
		CHIAKI_LOGE(&pb_log, "VTDecompressionSessionCreate failed (%d)", (int)st);
		g.session = NULL;
		return false;
	}
	CHIAKI_LOGI(&pb_log, "VideoToolbox %s decoder ready", g.hevc ? "HEVC" : "H.264");
	return true;
}

static void store_param(uint8_t *dst, size_t *dst_size, const uint8_t *nal, size_t size)
{
	if(size > MAX_PARAM_SET)
		return;
	if(*dst_size != size || memcmp(dst, nal, size) != 0)
	{
		memcpy(dst, nal, size);
		*dst_size = size;
		g.params_dirty = true;
	}
}

/** Returns the start of the next NAL (after its start code) or NULL. */
static const uint8_t *next_nal(const uint8_t *p, const uint8_t *end, const uint8_t **nal_end)
{
	// find start code
	while(p + 3 <= end && !(p[0] == 0 && p[1] == 0 && p[2] == 1))
		p++;
	if(p + 3 > end)
		return NULL;
	const uint8_t *start = p + 3;
	const uint8_t *q = start;
	while(q + 3 <= end && !(q[0] == 0 && q[1] == 0 && (q[2] == 1 || (q[2] == 0 && q + 3 < end && q[3] == 1))))
		q++;
	*nal_end = (q + 3 <= end) ? q : end;
	return start;
}

ChiakiErrorCode pb_video_start(const PBVideoParams *params)
{
	ensure_mutex();
	pb_video_stop();
	memset(g.vps, 0, sizeof(g.vps));
	g.vps_size = g.sps_size = g.pps_size = 0;
	g.params = *params;
	g.hevc = chiaki_codec_is_h265(params->codec);
	g.presented = 0;
	g_cb_errors = g_decode_errors = 0;
	g.active = true;
	CHIAKI_LOGI(&pb_log, "VideoToolbox: waiting for %s stream", g.hevc ? "HEVC" : "H.264");
	return CHIAKI_ERR_SUCCESS;
}

void pb_video_stop(void)
{
	ensure_mutex();
	g.active = false;
	destroy_session();
	chiaki_mutex_lock(&g.mutex);
	if(g.latest)
	{
		CVPixelBufferRelease(g.latest);
		g.latest = NULL;
	}
	for(int i = 0; i < g.qn; i++)
		CVPixelBufferRelease(g.queue[i]);
	g.qn = 0;
	g.backlog = 0;
	g.width = g.height = 0;
	chiaki_mutex_unlock(&g.mutex);
}

bool pb_video_sample_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user)
{
	(void)frames_lost;
	(void)frame_recovered;
	(void)user;
	if(!g.active)
		return false;

	// 1. split Annex B NAL units, keep parameter sets, build an AVCC sample
	uint8_t *avcc = malloc(buf_size + 64);
	if(!avcc)
		return false;
	size_t avcc_size = 0;
	const uint8_t *end = buf + buf_size;
	const uint8_t *p = buf, *nal_end = NULL;
	const uint8_t *nal;
	while((nal = next_nal(p, end, &nal_end)) != NULL)
	{
		size_t size = (size_t)(nal_end - nal);
		p = nal_end;
		// trailing_zero_8bits belong to the byte stream, not to the NAL:
		// VideoToolbox rejects parameter sets that still carry them
		while(size > 0 && nal[size - 1] == 0)
			size--;
		if(size == 0)
			continue;
		bool param = false;
		if(g.hevc)
		{
			int type = (nal[0] >> 1) & 0x3f;
			if(type == 32) { store_param(g.vps, &g.vps_size, nal, size); param = true; }
			else if(type == 33) { store_param(g.sps, &g.sps_size, nal, size); param = true; }
			else if(type == 34) { store_param(g.pps, &g.pps_size, nal, size); param = true; }
		}
		else
		{
			int type = nal[0] & 0x1f;
			if(type == 7) { store_param(g.sps, &g.sps_size, nal, size); param = true; }
			else if(type == 8) { store_param(g.pps, &g.pps_size, nal, size); param = true; }
		}
		if(param)
			continue;
		uint32_t be = (uint32_t)size;
		avcc[avcc_size++] = (uint8_t)(be >> 24);
		avcc[avcc_size++] = (uint8_t)(be >> 16);
		avcc[avcc_size++] = (uint8_t)(be >> 8);
		avcc[avcc_size++] = (uint8_t)be;
		memcpy(avcc + avcc_size, nal, size);
		avcc_size += size;
	}

	// 2. (re)create the decoder when the parameter sets changed
	if((g.params_dirty || !g.session) && !create_session())
	{
		free(avcc);
		return false; // wait for a key frame with parameter sets
	}
	g.params_dirty = false;
	if(avcc_size == 0)
	{
		free(avcc);
		return true;
	}

	// 3. decode (the block buffer takes ownership of avcc)
	CMBlockBufferRef block = NULL;
	OSStatus st = CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, avcc, avcc_size, kCFAllocatorMalloc,
			NULL, 0, avcc_size, 0, &block);
	if(st != noErr)
	{
		free(avcc);
		return false;
	}
	CMSampleBufferRef sample = NULL;
	const size_t sample_size = avcc_size;
	st = CMSampleBufferCreateReady(kCFAllocatorDefault, block, g.format, 1, 0, NULL, 1, &sample_size, &sample);
	CFRelease(block);
	if(st != noErr)
		return false;
	VTDecodeInfoFlags info = 0;
	st = VTDecompressionSessionDecodeFrame(g.session, sample, 0, NULL, &info);
	CFRelease(sample);
	if(st != noErr)
	{
		if(g_decode_errors++ < 10)
			CHIAKI_LOGE(&pb_log, "VTDecompressionSessionDecodeFrame failed (%d)", (int)st);
	}
	if(st == kVTInvalidSessionErr)
	{
		destroy_session(); // e.g. app came back from background
		return false;
	}
	return st == noErr;
}

uint64_t pb_video_frames_presented(void) { return g.presented; }

void pb_video_get_size(int32_t *width, int32_t *height)
{
	ensure_mutex();
	chiaki_mutex_lock(&g.mutex);
	*width = g.width;
	*height = g.height;
	chiaki_mutex_unlock(&g.mutex);
}
