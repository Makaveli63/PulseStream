// SPDX-License-Identifier: AGPL-3.0-only
#ifndef PB_INTERNAL_H
#define PB_INTERNAL_H

#include "pb_core.h"

#include <chiaki/common.h>
#include <chiaki/log.h>
#include <chiaki/session.h>
#include <chiaki/audioreceiver.h>

#include <stdbool.h>
#include <stdarg.h>

#ifdef __cplusplus
extern "C" {
#endif

extern ChiakiLog pb_log;

/* Presentation: 1 = lowest latency (newest frame at once, no pacing),
 * 0 = smooth (frames evenly spaced, up to 2 behind). */
extern volatile int pb_low_latency;

/* ---- event bus ---- */
void pb_emit(PBEventType type, char *json); // takes ownership of json
void pb_emit_session(const char *json_fmt, ...);

/* ---- tiny JSON builder ---- */
typedef struct {
	char *buf;
	size_t len;
	size_t cap;
	bool first;
} PBJson;

void pbj_init(PBJson *j);
void pbj_begin_obj(PBJson *j);
void pbj_end_obj(PBJson *j);
void pbj_begin_arr(PBJson *j, const char *key);
void pbj_end_arr(PBJson *j);
void pbj_str(PBJson *j, const char *key, const char *val);
void pbj_int(PBJson *j, const char *key, long long val);
void pbj_bool(PBJson *j, const char *key, bool val);
void pbj_hex(PBJson *j, const char *key, const uint8_t *data, size_t size);
char *pbj_finish(PBJson *j); // returns owned string

/* ---- video backend (pb_video_ffmpeg.c / pb_video_android.c) ---- */
typedef struct {
	ChiakiCodec codec;
	int32_t width;
	int32_t height;
	int32_t fps;
	bool hw_decode;
} PBVideoParams;

ChiakiErrorCode pb_video_start(const PBVideoParams *params);
void pb_video_stop(void);
/** ChiakiVideoSampleCallback */
// Texture listener: a frame is ready (pb_video_ffmpeg.c)
void pb_video_notify_frame(void);
#ifdef _WIN32
// Windows GPU presenter (pb_video_d3d11.cpp)
void *pb_d3d11_device(void); // ID3D11Device* once pb_video_d3d11_setup succeeded
bool pb_d3d11_present_texture(void *texture, int index, int w, int h);
bool pb_d3d11_present_bgra(const uint8_t *bgra, int w, int h);
void pb_d3d11_reset_pacing(void); // new stream: empty the frame queue
#endif
// Ask the console for a full (IDR) frame after the decoder lost its references.
void pb_request_idr(void);
/** False in PS Cloud: its servers take no key frame request, so the
 *  decoder must not wait for one (it may never come). */
bool pb_idr_available(void);
bool pb_video_sample_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user);
/** frames successfully presented since start */
uint64_t pb_video_frames_presented(void);
void pb_video_get_size(int32_t *width, int32_t *height);

/* ---- audio (pb_audio.c) ---- */
ChiakiErrorCode pb_audio_start(int32_t buffer_ms);
void pb_audio_stop(void);
void pb_audio_get_sink(ChiakiAudioSink *sink);
double pb_audio_latency_ms(void);
void pb_mic_attach(ChiakiSession *session);
void pb_mic_detach(void);
int32_t pb_mic_enable(bool on);

/* ---- gamepads (pb_gamepad_sdl.c on desktop, no-op elsewhere) ---- */
void pb_gamepad_init(void);
void pb_gamepad_shutdown(void);
void pb_gamepad_rumble(uint8_t left, uint8_t right);
/* DualSense adaptive triggers (type 0x05 = off) */
void pb_gamepad_trigger_effects(uint8_t type_left, const uint8_t left[10], uint8_t type_right, const uint8_t right[10]);


#ifdef __cplusplus
}
#endif

#endif // PB_INTERNAL_H
