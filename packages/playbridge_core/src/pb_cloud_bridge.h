// SPDX-License-Identifier: AGPL-3.0-only
//
// Bridge between libplaybridge_core (Remote Play, decoders, audio, input)
// and libpscloud (PS Cloud: Pylux's fork of chiaki, built as a separate
// library so its symbols never clash with our chiaki-ng).
//
// Dart reads the table with pb_cloud_bridge() and hands the pointer to
// psc_init(). No chiaki header here: both chiakis share the same
// ChiakiControllerState and ChiakiAudioSink layouts, passed as void *.

#ifndef PB_CLOUD_BRIDGE_H
#define PB_CLOUD_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define PB_CLOUD_BRIDGE_VERSION 1

typedef struct pb_cloud_bridge_t
{
	int32_t version;
	/** Event towards Dart (copies json). type = PBEventType. */
	void (*emit)(int32_t type, const char *json);
	/** Log line in the app log. level = ChiakiLogLevel bit. */
	void (*log)(int32_t level, const char *msg);
	/** Prepares the video decoder and the audio output.
	 *  codec: 0 = H.264, 1 = H.265. Returns 0 on success. */
	int32_t (*av_start)(int32_t codec, int32_t width, int32_t height, int32_t fps,
			int32_t hw_decode, int32_t audio_buffer_ms);
	void (*av_stop)(void);
	/** ChiakiVideoSampleCallback */
	bool (*video_sample)(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user);
	/** Fills a ChiakiAudioSink (stream audio). */
	void (*audio_sink)(void *chiaki_audio_sink);
	/** Fills a ChiakiAudioSink (DualSense haptics turned into rumble). */
	void (*haptics_sink)(void *chiaki_audio_sink);
	/** Stream connected: input is now forwarded with push(ChiakiControllerState *),
	 *  key frames are requested with idr(). */
	void (*attach)(void (*push)(const void *controller_state), void (*idr)(void));
	/** Stream ended: stops forwarding input, motors and adaptive triggers. */
	void (*detach)(void);
	void (*rumble)(uint8_t left, uint8_t right);
	void (*triggers)(uint8_t type_left, const uint8_t *left, uint8_t type_right, const uint8_t *right);
	/** Round-trip time for the statistics overlay. */
	void (*set_rtt_us)(uint64_t rtt_us);
} PBCloudBridge;

#ifdef __cplusplus
}
#endif

#endif // PB_CLOUD_BRIDGE_H
