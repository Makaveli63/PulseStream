// SPDX-License-Identifier: AGPL-3.0-only
//
// PulseStream core – flat C API exposed to Dart (dart:ffi) and to the
// platform plugins (Android JNI, Linux GTK, Windows).
//
// The heavy lifting (Remote Play protocol: discovery, registration,
// session, Takion transport, FEC, crypto) is done by libchiaki from the
// chiaki-ng project. This layer adds:
//   * a thread-safe event bus towards Dart (JSON payloads),
//   * audio decoding (Opus) + playback (miniaudio),
//   * video decoding (FFmpeg on desktop, MediaCodec on Android),
//   * input merging (touch UI, keyboard, Android gamepads, SDL gamepads).

#ifndef PB_CORE_H
#define PB_CORE_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#  if defined(PB_BUILDING_CORE)
#    define PB_API __declspec(dllexport)
#  else
#    define PB_API __declspec(dllimport)
#  endif
#else
#define PB_API __attribute__((visibility("default"))) __attribute__((used))
#endif

/* ---------------------------------------------------------------------- */
/* Events                                                                  */
/* ---------------------------------------------------------------------- */

typedef enum {
	PB_EVENT_LOG = 0,       // {"level":int,"msg":str}
	PB_EVENT_DISCOVERY = 1, // {"hosts":[{...}]}
	PB_EVENT_REGIST = 2,    // {"ok":bool, ...}
	PB_EVENT_SESSION = 3,   // {"type":str, ...}
	PB_EVENT_PSN = 4,       // {"type":"devices","devices":[...]} | {"type":"error","error":str}
} PBEventType;

/**
 * Called from arbitrary native threads. `json` is heap allocated and
 * ownership is transferred to the receiver, which must release it with
 * pb_free().
 */
typedef void (*PBEventCallback)(int32_t type, char *json);

/* Log levels (bitmask, same values as ChiakiLogLevel) */
#define PB_LOG_ERROR   (1 << 0)
#define PB_LOG_WARNING (1 << 1)
#define PB_LOG_INFO    (1 << 2)
#define PB_LOG_VERBOSE (1 << 3)
#define PB_LOG_DEBUG   (1 << 4)

PB_API int32_t pb_init(PBEventCallback cb, uint32_t log_mask);
PB_API void pb_set_log_mask(uint32_t log_mask);
PB_API void pb_free(void *ptr);
PB_API const char *pb_version(void);
PB_API const char *pb_error_string(int32_t err);
/** Mobile: PEM bundle of trusted root certificates for HTTPS (PSN). Call
 *  before any PSN request. */
PB_API void pb_set_ca_file(const char *path);

/* ---------------------------------------------------------------------- */
/* Discovery / wake-up                                                     */
/* ---------------------------------------------------------------------- */

/** Starts LAN broadcast discovery (PS4 + PS5). Idempotent. */
PB_API int32_t pb_discovery_start(void);
PB_API void pb_discovery_stop(void);
/** Adds a unicast probe for a host that cannot be reached by broadcast
 *  (other subnet, VPN, internet with port forwarding). */
PB_API int32_t pb_discovery_add_host(const char *host);
PB_API void pb_discovery_clear_hosts(void);

/** regist_key: 16 bytes as stored after registration. */
PB_API int32_t pb_wakeup(const char *host, const uint8_t *regist_key, int32_t ps5);

/* ---------------------------------------------------------------------- */
/* Registration                                                            */
/* ---------------------------------------------------------------------- */

/**
 * target: ChiakiTarget value (800 = PS4 < 7.0, 900 = PS4 7.x,
 *         1000 = PS4 >= 8.0, 1000100 = PS5)
 * psn_account_id: 8 bytes (may be NULL when psn_online_id is used, PS4 < 7)
 * Result is delivered as PB_EVENT_REGIST.
 */
PB_API int32_t pb_regist_start(const char *host, int32_t target, const uint8_t *psn_account_id,
		const char *psn_online_id, uint32_t pin, int32_t broadcast);
PB_API void pb_regist_cancel(void);

/* ---------------------------------------------------------------------- */
/* PlayStation Network                                                     */
/* ---------------------------------------------------------------------- */

/** Lists the PS4/PS5 consoles of the PSN account (async, PB_EVENT_PSN). */
PB_API int32_t pb_psn_list_devices(const char *psn_token);

/* ---------------------------------------------------------------------- */
/* Streaming session                                                       */
/* ---------------------------------------------------------------------- */

typedef struct {
	const char *host;
	int32_t ps5;
	uint8_t regist_key[16];
	uint8_t morning[16];
	uint8_t psn_account_id[8];
	int32_t width;          // 640/960/1280/1920
	int32_t height;         // 360/540/720/1080
	int32_t fps;            // 30/60
	int32_t bitrate_kbps;   // 0 = preset default
	int32_t codec;          // 0 = H.264, 1 = H.265, 2 = H.265 HDR
	int32_t enable_dualsense;
	int32_t hw_decode;      // desktop only
	int32_t audio_enabled;
	int32_t audio_buffer_ms;
	double packet_loss_max; // 0 = default
	/* Remote Play over the Internet through PSN (no PIN, no port forwarding) */
	const char *psn_token;  // PSN OAuth access token
	uint8_t duid[32];       // console id from pb_psn_list_devices()
	int32_t use_psn;
} PBSessionConfig;

typedef struct {
	int32_t running;
	int32_t width;
	int32_t height;
	double fps;             // decoded frames / s
	double bitrate_mbps;    // received video bitrate
	int32_t frames_lost;    // cumulative
	double rtt_ms;
	double audio_latency_ms;
} PBStats;

PB_API int32_t pb_session_start(const PBSessionConfig *config);
PB_API void pb_session_stop(void);
PB_API int32_t pb_session_set_login_pin(const char *pin);
PB_API void pb_session_go_home(void);
PB_API void pb_session_sleep_console(void);
PB_API void pb_session_request_idr(void);
PB_API void pb_session_keyboard_set_text(const char *text);
PB_API void pb_session_keyboard_accept(void);
PB_API void pb_session_keyboard_reject(void);
PB_API void pb_session_get_stats(PBStats *out);

/* PS Cloud: function table handed to libpscloud (see pb_cloud_bridge.h). */
struct pb_cloud_bridge_t;
PB_API const struct pb_cloud_bridge_t *pb_cloud_bridge(void);

/* ---------------------------------------------------------------------- */
/* Input                                                                   */
/* ---------------------------------------------------------------------- */

typedef enum {
	PB_INPUT_SOURCE_TOUCH_UI = 0, // on-screen controls (Dart)
	PB_INPUT_SOURCE_KEYBOARD = 1, // keyboard / mouse mapping (Dart)
	PB_INPUT_SOURCE_PLATFORM = 2, // Android InputDevice gamepads (JNI)
	PB_INPUT_SOURCE_SDL = 3,      // SDL game controllers (desktop)
	PB_INPUT_SOURCE_COUNT = 4
} PBInputSource;

/** buttons: ChiakiControllerButton bitmask. Axes: -32768..32767. */
PB_API void pb_input_set_state(int32_t source, uint32_t buttons, uint8_t l2, uint8_t r2,
		int16_t lx, int16_t ly, int16_t rx, int16_t ry);
/** Touchpad. action: 0 = down, 1 = move, 2 = up. x: 0..1919, y: 0..1079.
 *  Returns the touch id used by the console (or -1). */
PB_API int32_t pb_input_touch(int32_t action, int32_t touch_id, uint16_t x, uint16_t y);
/** Motion sensors (rad/s and g). */
PB_API uint32_t pb_input_nav_state(void);
PB_API void pb_input_motion(float gyro_x, float gyro_y, float gyro_z, float accel_x, float accel_y, float accel_z);
PB_API void pb_input_set_rumble_enabled(int32_t enabled);
/* DualSense adaptive triggers on/off (off also releases them). */
PB_API void pb_input_set_triggers_enabled(int32_t enabled);

#define PB_STICK_SWAP          (1 << 0)
#define PB_STICK_INVERT_LEFT_Y (1 << 1)
#define PB_STICK_INVERT_RIGHT_Y (1 << 2)
#define PB_STICK_INVERT_RIGHT_X (1 << 3)
#define PB_COMBO_SHORTCUTS     (1 << 4) /* SHARE + OPTIONS = PS button */
/** Button remapping applied to every input source. map[i] = target of
 *  source button i (0..15 = ChiakiControllerButton bit index, 16 = L2,
 *  17 = R2, -1 = disabled); NULL resets. */
PB_API void pb_input_set_remap(const int8_t *map, int32_t count, uint32_t stick_flags);
/** Phone gyroscope: 0 = off, 1 = aim (right stick), 2 = aim while L2 is
 *  held, 3 = forwarded as DualSense motion (gyro games). */
PB_API void pb_input_set_aim(int32_t mode, float sensitivity);
/** Phone sensors in screen axes (x right, y up, z towards the player):
 *  rotation rates in rad/s, acceleration in g (gravity reaction, +y when
 *  upright). Used for gyro aiming (right stick) or as DualSense motion. */
PB_API void pb_input_phone_motion(float gx, float gy, float gz, float ax, float ay, float az);

/* ---------------------------------------------------------------------- */
/* Audio                                                                   */
/* ---------------------------------------------------------------------- */

PB_API void pb_audio_set_volume(float volume); // 0..1
PB_API void pb_audio_set_muted(int32_t muted);
/** Voice chat: sends the device microphone to the console (needs the
 *  record-audio permission on Android / iOS). Returns 0 on success. */
PB_API int32_t pb_mic_set_enabled(int32_t enabled);

/* ---------------------------------------------------------------------- */
/* Video (desktop – consumed by the Flutter texture plugin)                */
/* ---------------------------------------------------------------------- */

typedef void (*PBFrameListener)(void *user);

/** Called (from the decoder thread) whenever a new RGBA frame is ready. */
PB_API void pb_video_set_frame_listener(PBFrameListener listener, void *user);
/** Locks the most recent RGBA frame. Always pair with pb_video_release_frame(). */
PB_API int32_t pb_video_acquire_frame(const uint8_t **rgba, int32_t *width, int32_t *height);
PB_API void pb_video_release_frame(void);

/** Windows: creates the D3D11 device on Flutter's adapter (IDXGIAdapter*,
 *  may be NULL). When it returns 1, frames are presented as DXGI shared
 *  BGRA textures: use pb_video_d3d11_acquire()/release() instead of the
 *  RGBA buffer. */
PB_API int32_t pb_video_d3d11_setup(void *adapter);
PB_API void pb_video_d3d11_disable(void); // compatibility mode (CPU pixel buffer)
// FSR-style upscale to width x height (0 = video size) + RCAS sharpening 0..1.
PB_API void pb_video_d3d11_set_fsr(int32_t width, int32_t height, float sharpness);
/** Windows: frame generation (in-between frames on 120 Hz+ screens). */
PB_API void pb_video_d3d11_set_framegen(int32_t on, float stream_fps);
/** Windows: anti-banding + dithering of the picture. */
PB_API void pb_video_d3d11_set_deband(int32_t on);

/* 1 = lowest latency presentation, 0 = smooth (default). All platforms. */
PB_API void pb_video_set_low_latency(int32_t on);
/** Shared HANDLE of the latest frame (or NULL); pair with release. */
PB_API void *pb_video_d3d11_acquire(int32_t *width, int32_t *height);
PB_API void pb_video_d3d11_release(void);

/** Apple platforms: latest decoded frame as a retained CVPixelBufferRef
 *  (or NULL), for Flutter's copyPixelBuffer. */
PB_API void *pb_video_copy_pixel_buffer(void);
/** Apple: on each display refresh, show the next waiting frame (1 if one). */
PB_API int32_t pb_video_advance(void);

#ifdef __cplusplus
}
#endif

#endif // PB_CORE_H
