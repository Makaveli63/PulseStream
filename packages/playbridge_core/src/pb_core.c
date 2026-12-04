// SPDX-License-Identifier: AGPL-3.0-only
//
// PulseStream core: event bus, discovery, registration, session & input.

#include "pb_internal.h"
#include "pb_cloud_bridge.h"

#include <chiaki/controller.h>
#include <chiaki/discovery.h>
#include <chiaki/discoveryservice.h>
#include <chiaki/orientation.h>
#include <chiaki/regist.h>
#include <chiaki/remote/holepunch.h>
#include <chiaki/thread.h>
#include <chiaki/time.h>

#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <timeapi.h>
#include <avrt.h>
#else
#include <sys/resource.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <pthread.h>
#include <pthread/qos.h>
#endif
#if defined(__ANDROID__)
#include <sys/syscall.h>
#endif
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#endif

#ifdef __ANDROID__
#include <android/log.h>
#endif

#define PB_VERSION "0.1.0"

ChiakiLog pb_log;

static PBEventCallback g_event_cb = NULL;
static bool g_initialized = false;
static ChiakiMutex g_api_mutex; // serialises public API calls touching global state

/* ========================================================================== */
/* JSON builder                                                               */
/* ========================================================================== */

static void pbj_reserve(PBJson *j, size_t extra)
{
	if(!j->buf)
		return;
	if(j->len + extra + 1 <= j->cap)
		return;
	size_t ncap = j->cap * 2;
	while(ncap < j->len + extra + 1)
		ncap *= 2;
	char *nbuf = realloc(j->buf, ncap);
	if(!nbuf)
	{
		free(j->buf);
		j->buf = NULL;
		return;
	}
	j->buf = nbuf;
	j->cap = ncap;
}

static void pbj_raw(PBJson *j, const char *s, size_t n)
{
	pbj_reserve(j, n);
	if(!j->buf)
		return;
	memcpy(j->buf + j->len, s, n);
	j->len += n;
	j->buf[j->len] = '\0';
}

static void pbj_rawz(PBJson *j, const char *s) { pbj_raw(j, s, strlen(s)); }

static void pbj_escaped(PBJson *j, const char *s)
{
	pbj_raw(j, "\"", 1);
	for(const unsigned char *p = (const unsigned char *)(s ? s : ""); *p; p++)
	{
		char tmp[8];
		switch(*p)
		{
			case '"': pbj_raw(j, "\\\"", 2); break;
			case '\\': pbj_raw(j, "\\\\", 2); break;
			case '\n': pbj_raw(j, "\\n", 2); break;
			case '\r': pbj_raw(j, "\\r", 2); break;
			case '\t': pbj_raw(j, "\\t", 2); break;
			default:
				if(*p < 0x20)
				{
					snprintf(tmp, sizeof(tmp), "\\u%04x", *p);
					pbj_rawz(j, tmp);
				}
				else
					pbj_raw(j, (const char *)p, 1);
		}
	}
	pbj_raw(j, "\"", 1);
}

static void pbj_key(PBJson *j, const char *key)
{
	if(!j->first)
		pbj_raw(j, ",", 1);
	j->first = false;
	if(key)
	{
		pbj_escaped(j, key);
		pbj_raw(j, ":", 1);
	}
}

void pbj_init(PBJson *j)
{
	j->cap = 256;
	j->len = 0;
	j->buf = malloc(j->cap);
	if(j->buf)
		j->buf[0] = '\0';
	j->first = true;
}

void pbj_begin_obj(PBJson *j)
{
	if(j->len > 0)
		pbj_key(j, NULL);
	pbj_raw(j, "{", 1);
	j->first = true;
}

void pbj_end_obj(PBJson *j)
{
	pbj_raw(j, "}", 1);
	j->first = false;
}

void pbj_begin_arr(PBJson *j, const char *key)
{
	pbj_key(j, key);
	pbj_raw(j, "[", 1);
	j->first = true;
}

void pbj_end_arr(PBJson *j)
{
	pbj_raw(j, "]", 1);
	j->first = false;
}

void pbj_str(PBJson *j, const char *key, const char *val)
{
	pbj_key(j, key);
	if(val)
		pbj_escaped(j, val);
	else
		pbj_rawz(j, "null");
}

void pbj_int(PBJson *j, const char *key, long long val)
{
	char tmp[32];
	snprintf(tmp, sizeof(tmp), "%lld", val);
	pbj_key(j, key);
	pbj_rawz(j, tmp);
}

void pbj_bool(PBJson *j, const char *key, bool val)
{
	pbj_key(j, key);
	pbj_rawz(j, val ? "true" : "false");
}

void pbj_hex(PBJson *j, const char *key, const uint8_t *data, size_t size)
{
	static const char digits[] = "0123456789abcdef";
	pbj_key(j, key);
	pbj_raw(j, "\"", 1);
	for(size_t i = 0; i < size; i++)
	{
		char c[2] = { digits[data[i] >> 4], digits[data[i] & 0xf] };
		pbj_raw(j, c, 2);
	}
	pbj_raw(j, "\"", 1);
}

char *pbj_finish(PBJson *j)
{
	char *r = j->buf;
	j->buf = NULL;
	return r;
}

/* ========================================================================== */
/* Event bus / logging                                                        */
/* ========================================================================== */

void pb_emit(PBEventType type, char *json)
{
	if(!json)
		return;
	PBEventCallback cb = g_event_cb;
	if(cb)
		cb((int32_t)type, json);
	else
		free(json);
}

void pb_emit_session(const char *json_fmt, ...)
{
	char tmp[1024];
	va_list args;
	va_start(args, json_fmt);
	vsnprintf(tmp, sizeof(tmp), json_fmt, args);
	va_end(args);
	pb_emit(PB_EVENT_SESSION, strdup(tmp));
}

static void log_cb(ChiakiLogLevel level, const char *msg, void *user)
{
	(void)user;
#ifdef __ANDROID__
	int prio = ANDROID_LOG_DEBUG;
	switch(level)
	{
		case CHIAKI_LOG_ERROR: prio = ANDROID_LOG_ERROR; break;
		case CHIAKI_LOG_WARNING: prio = ANDROID_LOG_WARN; break;
		case CHIAKI_LOG_INFO: prio = ANDROID_LOG_INFO; break;
		case CHIAKI_LOG_VERBOSE: prio = ANDROID_LOG_VERBOSE; break;
		default: break;
	}
	__android_log_write(prio, "PulseStream", msg);
#else
	fprintf(stderr, "[PulseStream %c] %s\n", chiaki_log_level_char(level), msg);
#endif
	PBJson j;
	pbj_init(&j);
	pbj_begin_obj(&j);
	pbj_int(&j, "level", (long long)level);
	pbj_str(&j, "msg", msg);
	pbj_end_obj(&j);
	pb_emit(PB_EVENT_LOG, pbj_finish(&j));
}

PB_API int32_t pb_init(PBEventCallback cb, uint32_t log_mask)
{
	g_event_cb = cb;
	chiaki_log_init(&pb_log, log_mask ? log_mask : (CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE & ~CHIAKI_LOG_DEBUG), log_cb, NULL);
	if(g_initialized)
		return CHIAKI_ERR_SUCCESS;
	ChiakiErrorCode err = chiaki_lib_init();
	if(err != CHIAKI_ERR_SUCCESS)
		return err;
	err = chiaki_mutex_init(&g_api_mutex, true);
	if(err != CHIAKI_ERR_SUCCESS)
		return err;
	pb_gamepad_init();
	g_initialized = true;
	CHIAKI_LOGI(&pb_log, "PulseStream core " PB_VERSION " initialised");
	return CHIAKI_ERR_SUCCESS;
}

PB_API void pb_set_log_mask(uint32_t log_mask) { chiaki_log_set_level(&pb_log, log_mask); }
PB_API void pb_free(void *ptr) { free(ptr); }
PB_API const char *pb_version(void) { return PB_VERSION; }
PB_API const char *pb_error_string(int32_t err) { return chiaki_error_string((ChiakiErrorCode)err); }

/* ========================================================================== */
/* Discovery                                                                  */
/* ========================================================================== */

#define PB_DISCOVERY_SLOTS 9 // slot 0 = broadcast, 1..8 = manual hosts

typedef struct {
	bool active;
	char host[256];
	ChiakiDiscoveryService service;
} PBDiscoverySlot;

static PBDiscoverySlot g_discovery[PB_DISCOVERY_SLOTS];

static const char *host_state_str(ChiakiDiscoveryHostState state)
{
	switch(state)
	{
		case CHIAKI_DISCOVERY_HOST_STATE_READY: return "ready";
		case CHIAKI_DISCOVERY_HOST_STATE_STANDBY: return "standby";
		default: return "unknown";
	}
}

static void discovery_cb(ChiakiDiscoveryHost *hosts, size_t hosts_count, void *user)
{
	PBDiscoverySlot *slot = user;
	PBJson j;
	pbj_init(&j);
	pbj_begin_obj(&j);
	pbj_str(&j, "probe", slot->host[0] ? slot->host : NULL);
	pbj_begin_arr(&j, "hosts");
	for(size_t i = 0; i < hosts_count; i++)
	{
		ChiakiDiscoveryHost *h = &hosts[i];
		pbj_begin_obj(&j);
		pbj_str(&j, "state", host_state_str(h->state));
		pbj_int(&j, "port", h->host_request_port);
		pbj_str(&j, "addr", h->host_addr);
		pbj_str(&j, "name", h->host_name);
		pbj_str(&j, "type", h->host_type);
		pbj_str(&j, "id", h->host_id);
		pbj_str(&j, "system_version", h->system_version);
		pbj_str(&j, "protocol_version", h->device_discovery_protocol_version);
		pbj_str(&j, "app_name", h->running_app_name);
		pbj_str(&j, "app_titleid", h->running_app_titleid);
		pbj_bool(&j, "ps5", chiaki_discovery_host_is_ps5(h));
		pbj_end_obj(&j);
	}
	pbj_end_arr(&j);
	pbj_end_obj(&j);
	pb_emit(PB_EVENT_DISCOVERY, pbj_finish(&j));
}

static ChiakiErrorCode discovery_slot_start(PBDiscoverySlot *slot, const char *host)
{
	ChiakiDiscoveryServiceOptions options;
	memset(&options, 0, sizeof(options));
	options.ping_ms = 500;
	options.ping_initial_ms = 100;
	options.hosts_max = 16;
	options.host_drop_pings = 4;
	options.cb = discovery_cb;
	options.cb_user = slot;

	struct sockaddr_storage addr;
	memset(&addr, 0, sizeof(addr));
	if(host && strchr(host, ':'))
	{
		struct sockaddr_in6 *a6 = (struct sockaddr_in6 *)&addr;
		a6->sin6_family = AF_INET6;
		options.send_addr_size = sizeof(struct sockaddr_in6);
	}
	else
	{
		struct sockaddr_in *a4 = (struct sockaddr_in *)&addr;
		a4->sin_family = AF_INET;
		a4->sin_addr.s_addr = host ? 0 : 0xffffffff; // broadcast
		options.send_addr_size = sizeof(struct sockaddr_in);
	}
	options.send_addr = &addr;

	if(host)
	{
		snprintf(slot->host, sizeof(slot->host), "%s", host);
		options.send_host = slot->host;
	}
	else
		slot->host[0] = '\0';

	ChiakiErrorCode err = chiaki_discovery_service_init(&slot->service, &options, &pb_log);
	slot->active = err == CHIAKI_ERR_SUCCESS;
	return err;
}

static void discovery_slot_stop(PBDiscoverySlot *slot)
{
	if(!slot->active)
		return;
	chiaki_discovery_service_fini(&slot->service);
	slot->active = false;
	slot->host[0] = '\0';
}

PB_API int32_t pb_discovery_start(void)
{
	chiaki_mutex_lock(&g_api_mutex);
	ChiakiErrorCode err = CHIAKI_ERR_SUCCESS;
	if(!g_discovery[0].active)
		err = discovery_slot_start(&g_discovery[0], NULL);
	chiaki_mutex_unlock(&g_api_mutex);
	if(err != CHIAKI_ERR_SUCCESS)
		CHIAKI_LOGE(&pb_log, "Failed to start discovery: %s", chiaki_error_string(err));
	return err;
}

PB_API void pb_discovery_stop(void)
{
	chiaki_mutex_lock(&g_api_mutex);
	for(int i = 0; i < PB_DISCOVERY_SLOTS; i++)
		discovery_slot_stop(&g_discovery[i]);
	chiaki_mutex_unlock(&g_api_mutex);
}

PB_API int32_t pb_discovery_add_host(const char *host)
{
	if(!host || !*host)
		return CHIAKI_ERR_PARSE_ADDR;
	chiaki_mutex_lock(&g_api_mutex);
	ChiakiErrorCode err = CHIAKI_ERR_OVERFLOW;
	for(int i = 1; i < PB_DISCOVERY_SLOTS; i++)
	{
		if(g_discovery[i].active && strcmp(g_discovery[i].host, host) == 0)
		{
			err = CHIAKI_ERR_SUCCESS;
			goto beach;
		}
	}
	for(int i = 1; i < PB_DISCOVERY_SLOTS; i++)
	{
		if(!g_discovery[i].active)
		{
			err = discovery_slot_start(&g_discovery[i], host);
			break;
		}
	}
beach:
	chiaki_mutex_unlock(&g_api_mutex);
	return err;
}

PB_API void pb_discovery_clear_hosts(void)
{
	chiaki_mutex_lock(&g_api_mutex);
	for(int i = 1; i < PB_DISCOVERY_SLOTS; i++)
		discovery_slot_stop(&g_discovery[i]);
	chiaki_mutex_unlock(&g_api_mutex);
}

PB_API int32_t pb_wakeup(const char *host, const uint8_t *regist_key, int32_t ps5)
{
	if(!host || !regist_key)
		return CHIAKI_ERR_INVALID_DATA;
	// The wake-up credential is the registration key (ASCII hex) parsed as a number.
	char key[CHIAKI_SESSION_AUTH_SIZE + 1];
	memcpy(key, regist_key, CHIAKI_SESSION_AUTH_SIZE);
	key[CHIAKI_SESSION_AUTH_SIZE] = '\0';
	uint64_t credential = strtoull(key, NULL, 16);

	ChiakiDiscovery discovery;
	ChiakiErrorCode err = chiaki_discovery_init(&discovery, &pb_log, strchr(host, ':') ? AF_INET6 : AF_INET);
	if(err != CHIAKI_ERR_SUCCESS)
		return err;
	err = chiaki_discovery_wakeup(&pb_log, &discovery, host, credential, ps5 != 0);
	chiaki_discovery_fini(&discovery);
	CHIAKI_LOGI(&pb_log, "Wake-up sent to %s: %s", host, chiaki_error_string(err));
	return err;
}

/* ========================================================================== */
/* Registration                                                               */
/* ========================================================================== */

static ChiakiRegist g_regist;
static bool g_regist_active = false;

static void regist_cb(ChiakiRegistEvent *event, void *user)
{
	(void)user;
	PBJson j;
	pbj_init(&j);
	pbj_begin_obj(&j);
	pbj_bool(&j, "ok", event->type == CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS);
	pbj_bool(&j, "canceled", event->type == CHIAKI_REGIST_EVENT_TYPE_FINISHED_CANCELED);
	if(event->type == CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS && event->registered_host)
	{
		ChiakiRegisteredHost *h = event->registered_host;
		pbj_int(&j, "target", (long long)h->target);
		pbj_bool(&j, "ps5", chiaki_target_is_ps5(h->target));
		pbj_str(&j, "nickname", h->server_nickname);
		pbj_str(&j, "ap_ssid", h->ap_ssid);
		pbj_str(&j, "ap_bssid", h->ap_bssid);
		pbj_str(&j, "ap_name", h->ap_name);
		pbj_hex(&j, "mac", h->server_mac, sizeof(h->server_mac));
		pbj_hex(&j, "regist_key", (const uint8_t *)h->rp_regist_key, sizeof(h->rp_regist_key));
		pbj_hex(&j, "morning", h->rp_key, sizeof(h->rp_key));
		pbj_int(&j, "rp_key_type", h->rp_key_type);
		pbj_int(&j, "console_pin", h->console_pin);
	}
	pbj_end_obj(&j);
	pb_emit(PB_EVENT_REGIST, pbj_finish(&j));
}

static void regist_cleanup_locked(void)
{
	if(!g_regist_active)
		return;
	chiaki_regist_stop(&g_regist);
	chiaki_regist_fini(&g_regist);
	g_regist_active = false;
}

PB_API int32_t pb_regist_start(const char *host, int32_t target, const uint8_t *psn_account_id,
		const char *psn_online_id, uint32_t pin, int32_t broadcast)
{
	if(!host || !*host)
		return CHIAKI_ERR_PARSE_ADDR;
	chiaki_mutex_lock(&g_api_mutex);
	regist_cleanup_locked();

	ChiakiRegistInfo info;
	memset(&info, 0, sizeof(info));
	info.target = (ChiakiTarget)target;
	info.host = host;
	info.broadcast = broadcast != 0;
	info.psn_online_id = (psn_online_id && *psn_online_id) ? psn_online_id : NULL;
	if(psn_account_id)
		memcpy(info.psn_account_id, psn_account_id, CHIAKI_PSN_ACCOUNT_ID_SIZE);
	info.pin = pin;
	info.console_pin = 0;
	info.holepunch_info = NULL;
	info.rudp = NULL;

	ChiakiErrorCode err = chiaki_regist_start(&g_regist, &pb_log, &info, regist_cb, NULL);
	g_regist_active = err == CHIAKI_ERR_SUCCESS;
	chiaki_mutex_unlock(&g_api_mutex);
	if(err != CHIAKI_ERR_SUCCESS)
		CHIAKI_LOGE(&pb_log, "Failed to start registration: %s", chiaki_error_string(err));
	return err;
}

PB_API void pb_regist_cancel(void)
{
	chiaki_mutex_lock(&g_api_mutex);
	regist_cleanup_locked();
	chiaki_mutex_unlock(&g_api_mutex);
}

/* ========================================================================== */
/* Input                                                                      */
/* ========================================================================== */

static ChiakiMutex g_input_mutex;
static bool g_input_mutex_init = false;
static ChiakiControllerState g_sources[PB_INPUT_SOURCE_COUNT];
static ChiakiControllerState g_touch_motion; // touchpad + motion (shared by all sources)
static bool g_rumble_enabled = true;
static bool g_triggers_enabled = true;
static uint64_t g_haptic_last_ms = 0;
static uint8_t g_haptic_l = 0, g_haptic_r = 0;

/* Remapping: target of each source button (0..15 = button bit, 16 = L2,
 * 17 = R2, -1 = disabled). Identity by default. */
#define PB_REMAP_COUNT 18
static int8_t g_remap[PB_REMAP_COUNT];
static bool g_remap_identity = true;
static uint32_t g_stick_flags = 0; // PB_STICK_*

/* Phone gyroscope aiming (added to the right stick) */
static int32_t g_aim_mode = 0; // 0 off, 1 aim always, 2 aim while L2 held, 3 DualSense motion
static float g_aim_sens = 1.0f;
static float g_aim_x = 0, g_aim_y = 0; // rad/s, screen axes

static ChiakiSession g_session;
static bool g_session_active = false;
static volatile bool g_session_connected = false;

/* PS Cloud (libpscloud, see pb_cloud_bridge.h) */
static void (*volatile g_cloud_push)(const void *controller_state) = NULL;
static void (*volatile g_cloud_idr)(void) = NULL;
static volatile bool g_cloud_active = false;
static volatile uint64_t g_cloud_rtt_us = 0;

static void input_init_once(void)
{
	if(g_input_mutex_init)
		return;
	chiaki_mutex_init(&g_input_mutex, false);
	for(int i = 0; i < PB_INPUT_SOURCE_COUNT; i++)
		chiaki_controller_state_set_idle(&g_sources[i]);
	chiaki_controller_state_set_idle(&g_touch_motion);
	for(int i = 0; i < PB_REMAP_COUNT; i++)
		g_remap[i] = (int8_t)i;
	g_input_mutex_init = true;
}

/** Must be called with g_input_mutex held. */
static void input_push_locked(void)
{
	ChiakiControllerState merged = g_touch_motion;
	for(int i = 0; i < PB_INPUT_SOURCE_COUNT; i++)
	{
		ChiakiControllerState tmp = merged;
		chiaki_controller_state_or(&merged, &tmp, &g_sources[i]);
	}
	// keep touchpad + motion from the dedicated state
	memcpy(merged.touches, g_touch_motion.touches, sizeof(merged.touches));
	merged.gyro_x = g_touch_motion.gyro_x;
	merged.gyro_y = g_touch_motion.gyro_y;
	merged.gyro_z = g_touch_motion.gyro_z;
	merged.accel_x = g_touch_motion.accel_x;
	merged.accel_y = g_touch_motion.accel_y;
	merged.accel_z = g_touch_motion.accel_z;
	merged.orient_x = g_touch_motion.orient_x;
	merged.orient_y = g_touch_motion.orient_y;
	merged.orient_z = g_touch_motion.orient_z;
	merged.orient_w = g_touch_motion.orient_w;

	// L3 + OPTIONS on a physical controller = the PS button (like Asobi),
	// for controllers whose home button the system keeps (iPhone, Xbox…).
	const uint32_t combo = CHIAKI_CONTROLLER_BUTTON_L3 | CHIAKI_CONTROLLER_BUTTON_OPTIONS;
	if((merged.buttons & combo) == combo)
		merged.buttons = (merged.buttons & ~combo) | CHIAKI_CONTROLLER_BUTTON_PS;

	// Controllers without a PS button (Backbone, Kishi…): SHARE + OPTIONS = PS
	const uint32_t ps_combo = CHIAKI_CONTROLLER_BUTTON_SHARE | CHIAKI_CONTROLLER_BUTTON_OPTIONS;
	if((g_stick_flags & PB_COMBO_SHORTCUTS) && (merged.buttons & ps_combo) == ps_combo)
		merged.buttons = (merged.buttons & ~ps_combo) | CHIAKI_CONTROLLER_BUTTON_PS;

	if(!g_remap_identity)
	{
		uint32_t out = 0;
		uint8_t l2 = 0, r2 = 0;
		for(int i = 0; i < 16; i++)
		{
			if(!(merged.buttons & (1u << i)))
				continue;
			int t = g_remap[i];
			if(t < 0) continue;
			if(t < 16) out |= 1u << t;
			else if(t == 16) l2 = 255;
			else r2 = 255;
		}
		uint8_t trig[2] = { merged.l2_state, merged.r2_state };
		for(int k = 0; k < 2; k++)
		{
			int t = g_remap[16 + k];
			if(t < 0 || !trig[k]) continue;
			if(t == 16) l2 = trig[k] > l2 ? trig[k] : l2;
			else if(t == 17) r2 = trig[k] > r2 ? trig[k] : r2;
			else if(trig[k] > 100) out |= 1u << t;
		}
		merged.buttons = out;
		merged.l2_state = l2;
		merged.r2_state = r2;
	}
	merged.buttons &= ~(uint32_t)(CHIAKI_CONTROLLER_ANALOG_BUTTON_L2 | CHIAKI_CONTROLLER_ANALOG_BUTTON_R2);
	if(merged.l2_state) merged.buttons |= CHIAKI_CONTROLLER_ANALOG_BUTTON_L2;
	if(merged.r2_state) merged.buttons |= CHIAKI_CONTROLLER_ANALOG_BUTTON_R2;

	if(g_stick_flags)
	{
		if(g_stick_flags & PB_STICK_SWAP)
		{
			int16_t x = merged.left_x, y = merged.left_y;
			merged.left_x = merged.right_x; merged.left_y = merged.right_y;
			merged.right_x = x; merged.right_y = y;
		}
		if(g_stick_flags & PB_STICK_INVERT_LEFT_Y) merged.left_y = (int16_t)(merged.left_y == -32768 ? 32767 : -merged.left_y);
		if(g_stick_flags & PB_STICK_INVERT_RIGHT_Y) merged.right_y = (int16_t)(merged.right_y == -32768 ? 32767 : -merged.right_y);
		if(g_stick_flags & PB_STICK_INVERT_RIGHT_X) merged.right_x = (int16_t)(merged.right_x == -32768 ? 32767 : -merged.right_x);
	}

	if((g_aim_mode == 1 || (g_aim_mode == 2 && merged.l2_state > 30)))
	{
		const float dead = 0.03f; // rad/s, hides sensor noise
		float ax = fabsf(g_aim_x) < dead ? 0 : g_aim_x;
		float ay = fabsf(g_aim_y) < dead ? 0 : g_aim_y;
		// ~2 rad/s turn = full stick at sensitivity 1
		float k = 16000.0f * g_aim_sens;
		float rx = merged.right_x + ax * k;
		float ry = merged.right_y + ay * k;
		merged.right_x = (int16_t)(rx > 32767 ? 32767 : (rx < -32768 ? -32768 : rx));
		merged.right_y = (int16_t)(ry > 32767 ? 32767 : (ry < -32768 ? -32768 : ry));
	}

	if(g_session_active && g_session_connected)
		chiaki_session_set_controller_state(&g_session, &merged);
	else if(g_cloud_push)
		g_cloud_push(&merged);
}

PB_API void pb_input_set_state(int32_t source, uint32_t buttons, uint8_t l2, uint8_t r2,
		int16_t lx, int16_t ly, int16_t rx, int16_t ry)
{
	if(source < 0 || source >= PB_INPUT_SOURCE_COUNT)
		return;
	input_init_once();
	chiaki_mutex_lock(&g_input_mutex);
	ChiakiControllerState *s = &g_sources[source];
	s->buttons = buttons;
	s->l2_state = l2;
	s->r2_state = r2;
	s->left_x = lx;
	s->left_y = ly;
	s->right_x = rx;
	s->right_y = ry;
	input_push_locked();
	chiaki_mutex_unlock(&g_input_mutex);
}

PB_API uint32_t pb_input_nav_state(void)
{
	// Physical controllers only (not the on-screen pad or the keyboard), for
	// navigating the app's menus. Bits 0-17: buttons; 24-27: left stick
	// left / right / up / down.
	input_init_once();
	chiaki_mutex_lock(&g_input_mutex);
	uint32_t r = 0;
	const int srcs[] = { PB_INPUT_SOURCE_PLATFORM, PB_INPUT_SOURCE_SDL };
	for(int i = 0; i < 2; i++)
	{
		const ChiakiControllerState *s = &g_sources[srcs[i]];
		r |= s->buttons & 0x3ffff;
		if(s->left_x < -16000) r |= 1u << 24;
		if(s->left_x > 16000) r |= 1u << 25;
		if(s->left_y < -16000) r |= 1u << 26;
		if(s->left_y > 16000) r |= 1u << 27;
	}
	chiaki_mutex_unlock(&g_input_mutex);
	return r;
}

PB_API int32_t pb_input_touch(int32_t action, int32_t touch_id, uint16_t x, uint16_t y)
{
	input_init_once();
	int32_t r = touch_id;
	chiaki_mutex_lock(&g_input_mutex);
	switch(action)
	{
		case 0:
			r = chiaki_controller_state_start_touch(&g_touch_motion, x, y);
			break;
		case 1:
			if(touch_id >= 0)
				chiaki_controller_state_set_touch_pos(&g_touch_motion, (uint8_t)touch_id, x, y);
			break;
		default:
			if(touch_id >= 0)
				chiaki_controller_state_stop_touch(&g_touch_motion, (uint8_t)touch_id);
			r = -1;
			break;
	}
	input_push_locked();
	chiaki_mutex_unlock(&g_input_mutex);
	return r;
}

// Motion controls (like chiaki-ng / PXPlay): games read the controller's
// orientation, not only its raw gyro/accel. It is integrated here from the
// sensors (Madgwick filter in chiaki's orientation tracker).
static ChiakiOrientationTracker g_orient;
static ChiakiAccelNewZero g_accel_zero;
static bool g_orient_init = false;

static void motion_update_locked(float gx, float gy, float gz, float ax, float ay, float az)
{
	if(!g_orient_init)
	{
		chiaki_orientation_tracker_init(&g_orient);
		chiaki_accel_new_zero_set_inactive(&g_accel_zero, false);
		g_orient_init = true;
	}
	uint32_t ts = (uint32_t)(chiaki_time_now_monotonic_us());
	chiaki_orientation_tracker_update(&g_orient, gx, gy, gz, ax, ay, az, &g_accel_zero, false, ts);
	chiaki_orientation_tracker_apply_to_controller_state(&g_orient, &g_touch_motion);
}

PB_API void pb_input_motion(float gyro_x, float gyro_y, float gyro_z, float accel_x, float accel_y, float accel_z)
{
	input_init_once();
	chiaki_mutex_lock(&g_input_mutex);
	motion_update_locked(gyro_x, gyro_y, gyro_z, accel_x, accel_y, accel_z);
	input_push_locked();
	chiaki_mutex_unlock(&g_input_mutex);
}

PB_API void pb_input_set_rumble_enabled(int32_t enabled)
{
	bool was = g_rumble_enabled;
	g_rumble_enabled = enabled != 0;
	if(was && !g_rumble_enabled)
	{
		// stop whatever is vibrating right now
		g_haptic_l = g_haptic_r = 0;
		pb_gamepad_rumble(0, 0);
		pb_emit_session("{\"type\":\"rumble\",\"left\":0,\"right\":0}");
	}
}
PB_API void pb_input_set_triggers_enabled(int32_t enabled)
{
	g_triggers_enabled = enabled != 0;
	if(!g_triggers_enabled)
	{
		static const uint8_t off[10] = { 0 };
		pb_gamepad_trigger_effects(0x05, off, 0x05, off);
	}
}

PB_API void pb_input_set_remap(const int8_t *map, int32_t count, uint32_t stick_flags)
{
	input_init_once();
	chiaki_mutex_lock(&g_input_mutex);
	g_remap_identity = true;
	for(int i = 0; i < PB_REMAP_COUNT; i++)
	{
		int8_t t = (map && i < count) ? map[i] : (int8_t)i;
		if(t < -1 || t >= PB_REMAP_COUNT) t = (int8_t)i;
		g_remap[i] = t;
		if(t != i) g_remap_identity = false;
	}
	g_stick_flags = stick_flags;
	input_push_locked();
	chiaki_mutex_unlock(&g_input_mutex);
}

PB_API void pb_input_set_aim(int32_t mode, float sensitivity)
{
	input_init_once();
	chiaki_mutex_lock(&g_input_mutex);
	g_aim_mode = mode;
	g_aim_sens = sensitivity < 0.1f ? 0.1f : (sensitivity > 4.0f ? 4.0f : sensitivity);
	g_aim_x = g_aim_y = 0;
	input_push_locked();
	chiaki_mutex_unlock(&g_input_mutex);
}

PB_API void pb_input_phone_motion(float gx, float gy, float gz, float ax, float ay, float az)
{
	if(!g_aim_mode)
		return;
	input_init_once();
	chiaki_mutex_lock(&g_input_mutex);
	if(g_aim_mode == 3)
	{
		// phone held in front of you ~ DualSense held normally (same axes)
		motion_update_locked(gx, gy, gz, ax, ay, az);
	}
	else
	{
		g_aim_x = -gy; // turning right = negative rotation around the up axis
		g_aim_y = -gx; // tilting up = positive rotation around the right axis; stick up is negative
	}
	input_push_locked();
	chiaki_mutex_unlock(&g_input_mutex);
}

/* ========================================================================== */
/* Session                                                                    */
/* ========================================================================== */

typedef struct {
	uint64_t window_start_ms;
	uint64_t bytes;
	uint64_t frames_at_window_start;
	double bitrate_mbps;
	double fps;
	int32_t frames_lost;
} PBStatsState;

static ChiakiMutex g_stats_mutex;
static PBStatsState g_stats;

static void stats_reset(void)
{
	chiaki_mutex_lock(&g_stats_mutex);
	memset(&g_stats, 0, sizeof(g_stats));
	g_stats.window_start_ms = chiaki_time_now_monotonic_ms();
	chiaki_mutex_unlock(&g_stats_mutex);
}

// ---- stream thread priority (idea from P5M): chiaki's network, feedback
// and control threads get the "Games" multimedia class on Windows (MMCSS),
// user-interactive QoS on iPhone/iPad, video priority on Android. A busy
// decoder or UI then never delays a packet or a button press.
static void pb_stream_thread_priority(ChiakiThreadName name, void *user)
{
	(void)user;
	switch(name)
	{
		case CHIAKI_THREAD_NAME_TAKION:
		case CHIAKI_THREAD_NAME_TAKION_SEND:
		case CHIAKI_THREAD_NAME_FEEDBACK:
		case CHIAKI_THREAD_NAME_CTRL:
		case CHIAKI_THREAD_NAME_CONGESTION:
		case CHIAKI_THREAD_NAME_RUDP_SEND:
			break;
		default:
			return;
	}
#if defined(_WIN32)
	DWORD task_index = 0;
	HANDLE task = AvSetMmThreadCharacteristicsW(L"Games", &task_index);
	if(task)
		AvSetMmThreadPriority(task, AVRT_PRIORITY_HIGH);
	else
		SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
#elif defined(__APPLE__)
	pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
#elif defined(__ANDROID__)
	setpriority(PRIO_PROCESS, (id_t)syscall(SYS_gettid), -10); // THREAD_PRIORITY_VIDEO
#endif
}

// Windows 11 throttles a process whose window is hidden or not in front
// (EcoQoS: efficiency cores, coarse timers). Opt out while streaming.
static void pb_stream_activity(bool active)
{
	static bool cb_set = false;
	if(!cb_set)
	{
		cb_set = true;
		chiaki_thread_set_affinity_cb(pb_stream_thread_priority, NULL);
	}
#if defined(_WIN32)
	static bool current = false;
	if(current == active)
		return;
	current = active;
	PROCESS_POWER_THROTTLING_STATE t;
	memset(&t, 0, sizeof(t));
	t.Version = PROCESS_POWER_THROTTLING_CURRENT_VERSION;
	t.ControlMask = active ? PROCESS_POWER_THROTTLING_EXECUTION_SPEED : 0;
#ifdef PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION
	if(active)
		t.ControlMask |= PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION;
#endif
	t.StateMask = 0;
	SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &t, sizeof(t));
	if(active)
		timeBeginPeriod(1);
	else
		timeEndPeriod(1);
#else
	(void)active;
#endif
}

volatile int pb_low_latency = 0;

PB_API void pb_video_set_low_latency(int32_t on)
{
	pb_low_latency = on ? 1 : 0;
	CHIAKI_LOGI(&pb_log, "Presentation: %s", on ? "lowest latency" : "smooth");
}

static bool session_video_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user)
{
#ifdef _WIN32
	// This runs on chiaki's receive thread. On a 4-core PC busy decoding and
	// converting 1080p, a normal-priority receive thread misses its turn and
	// the socket drops packets (blocky picture). Network first.
	static DWORD boosted_thread = 0;
	if(boosted_thread != GetCurrentThreadId())
	{
		boosted_thread = GetCurrentThreadId();
		SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
		timeBeginPeriod(1);
		CHIAKI_LOGI(&pb_log, "Receive thread priority raised");
	}
#endif
	chiaki_mutex_lock(&g_stats_mutex);
	g_stats.bytes += buf_size;
	g_stats.frames_lost += frames_lost;
	chiaki_mutex_unlock(&g_stats_mutex);
	return pb_video_sample_cb(buf, buf_size, frames_lost, frame_recovered, user);
}

// PS5 games with DualSense features send their vibrations as "haptics"
// audio (16-bit stereo PCM) instead of rumble events. Without a DualSense
// wired as an audio device we turn its loudness into regular rumble, like
// chiaki-ng's haptics-to-rumble fallback, so every controller (and the
// phone itself) still vibrates. Throttled to ~60 updates/s.

bool pb_idr_available(void)
{
	return g_session_connected || g_cloud_idr;
}

void pb_request_idr(void)
{
	static uint64_t last_ms = 0;
	uint64_t now = chiaki_time_now_monotonic_ms();
	void (*cloud_idr)(void) = g_cloud_idr;
	if((!g_session_connected && !cloud_idr) || now - last_ms < 500)
		return;
	last_ms = now;
	CHIAKI_LOGI(&pb_log, "Requesting a key frame");
	if(g_session_connected)
		chiaki_session_request_idr(&g_session);
	else
		cloud_idr();
}

static void haptics_frame_cb(uint8_t *buf, size_t buf_size, void *user)
{
	(void)user;
	if(!g_rumble_enabled || !buf || buf_size < 4)
		return;
	size_t n = buf_size / 4;
	uint64_t sum_l = 0, sum_r = 0;
	for(size_t i = 0; i < n; i++)
	{
		int16_t l, r;
		memcpy(&l, buf + i * 4, 2);
		memcpy(&r, buf + i * 4 + 2, 2);
		sum_l += (uint64_t)(l < 0 ? -(int32_t)l : l);
		sum_r += (uint64_t)(r < 0 ? -(int32_t)r : r);
	}
	// average amplitude 0..32767 -> 0..255, full strength from ~12000
	uint32_t vl = (uint32_t)(sum_l / n) / 47, vr = (uint32_t)(sum_r / n) / 47;
	uint8_t l8 = vl > 255 ? 255 : (uint8_t)vl, r8 = vr > 255 ? 255 : (uint8_t)vr;
	if(l8 < 8) l8 = 0; // silence / noise floor
	if(r8 < 8) r8 = 0;
	uint64_t now = chiaki_time_now_monotonic_ms();
	bool changed_state = (l8 == 0) != (g_haptic_l == 0) || (r8 == 0) != (g_haptic_r == 0);
	if(!changed_state && now - g_haptic_last_ms < 16) // ~60 updates/s: finer haptics
		return;
	if(l8 == g_haptic_l && r8 == g_haptic_r)
		return;
	g_haptic_last_ms = now;
	g_haptic_l = l8;
	g_haptic_r = r8;
	// DualSense: left = strong low-frequency motor, right = weak motor
	pb_gamepad_rumble(l8, r8);
	pb_emit_session("{\"type\":\"rumble\",\"left\":%d,\"right\":%d}", l8, r8);
}

// chiaki sizes the stream socket's OS buffer to its 100 KB advertised
// window. Over the Internet packets come in bursts; while the receive thread
// is busy, a buffer that small overflows and whole frames are lost (stutter,
// blocky picture). Enlarge it once the stream is up.
static void enlarge_stream_rcvbuf(void)
{
	chiaki_socket_t sock = g_session.stream_connection.takion.sock;
	if(CHIAKI_SOCKET_IS_INVALID(sock))
		return;
	int want = 8 * 1024 * 1024; // like PXPlay
	if(setsockopt(sock, SOL_SOCKET, SO_RCVBUF, (const CHIAKI_SOCKET_BUF_TYPE)&want, sizeof(want)) < 0)
		CHIAKI_LOGW(&pb_log, "Could not enlarge the stream receive buffer");
	else
		CHIAKI_LOGI(&pb_log, "Stream receive buffer set to 8 MB");
}

static void session_event_cb(ChiakiEvent *event, void *user)
{
	(void)user;
	switch(event->type)
	{
		case CHIAKI_EVENT_CONNECTED:
			enlarge_stream_rcvbuf();
			pb_emit_session("{\"type\":\"connected\"}");
			// push current input so the console sees a consistent state
			chiaki_mutex_lock(&g_input_mutex);
			g_session_connected = true;
			input_push_locked();
			chiaki_mutex_unlock(&g_input_mutex);
			break;
		case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
			pb_emit_session("{\"type\":\"login_pin\",\"incorrect\":%s}",
					event->login_pin_request.pin_incorrect ? "true" : "false");
			break;
		case CHIAKI_EVENT_QUIT:
		{
			g_session_connected = false;
			{
				// release the adaptive triggers and stop the motors
				static const uint8_t off[10] = { 0 };
				pb_gamepad_trigger_effects(0x05, off, 0x05, off);
				pb_gamepad_rumble(0, 0);
			}
			PBJson j;
			pbj_init(&j);
			pbj_begin_obj(&j);
			pbj_str(&j, "type", "quit");
			pbj_int(&j, "reason", event->quit.reason);
			pbj_str(&j, "reason_str", chiaki_quit_reason_string(event->quit.reason));
			pbj_str(&j, "remote_str", event->quit.reason_str);
			pbj_bool(&j, "error", chiaki_quit_reason_is_error(event->quit.reason));
			pbj_end_obj(&j);
			pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
			break;
		}
		case CHIAKI_EVENT_RUMBLE:
			if(g_rumble_enabled)
			{
				pb_gamepad_rumble(event->rumble.left, event->rumble.right);
				pb_emit_session("{\"type\":\"rumble\",\"left\":%d,\"right\":%d}",
						event->rumble.left, event->rumble.right);
			}
			break;
		case CHIAKI_EVENT_TRIGGER_EFFECTS:
		{
			ChiakiTriggerEffectsEvent *t = &event->trigger_effects;
			if(!g_triggers_enabled)
				break;
			pb_gamepad_trigger_effects(t->type_left, t->left, t->type_right, t->right);
			PBJson j;
			pbj_init(&j);
			pbj_begin_obj(&j);
			pbj_str(&j, "type", "triggers");
			pbj_int(&j, "type_left", t->type_left);
			pbj_int(&j, "type_right", t->type_right);
			pbj_hex(&j, "left", t->left, sizeof(t->left));
			pbj_hex(&j, "right", t->right, sizeof(t->right));
			pbj_end_obj(&j);
			pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
			break;
		}
		case CHIAKI_EVENT_KEYBOARD_OPEN:
			pb_emit_session("{\"type\":\"keyboard_open\"}");
			break;
		case CHIAKI_EVENT_KEYBOARD_TEXT_CHANGE:
		{
			PBJson j;
			pbj_init(&j);
			pbj_begin_obj(&j);
			pbj_str(&j, "type", "keyboard_text");
			pbj_str(&j, "text", event->keyboard.text_str);
			pbj_end_obj(&j);
			pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
			break;
		}
		case CHIAKI_EVENT_KEYBOARD_REMOTE_CLOSE:
			pb_emit_session("{\"type\":\"keyboard_close\"}");
			break;
		case CHIAKI_EVENT_NICKNAME_RECEIVED:
		{
			char nick[sizeof(event->server_nickname) + 1];
			memcpy(nick, event->server_nickname, sizeof(event->server_nickname));
			nick[sizeof(event->server_nickname)] = '\0';
			PBJson j;
			pbj_init(&j);
			pbj_begin_obj(&j);
			pbj_str(&j, "type", "nickname");
			pbj_str(&j, "name", nick);
			pbj_end_obj(&j);
			pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
			break;
		}
		case CHIAKI_EVENT_HOLEPUNCH:
			pb_emit_session("{\"type\":\"holepunch\",\"finished\":%s}",
					event->data_holepunch.finished ? "true" : "false");
			break;
		case CHIAKI_EVENT_REGIST:
		{
			// Automatic registration done during a PSN session: keep the keys
			// so the console can also be used on the local network.
			ChiakiRegisteredHost *h = &event->host;
			PBJson j;
			pbj_init(&j);
			pbj_begin_obj(&j);
			pbj_str(&j, "type", "regist");
			pbj_int(&j, "target", (long long)h->target);
			pbj_bool(&j, "ps5", chiaki_target_is_ps5(h->target));
			pbj_str(&j, "nickname", h->server_nickname);
			pbj_hex(&j, "mac", h->server_mac, sizeof(h->server_mac));
			pbj_hex(&j, "regist_key", (const uint8_t *)h->rp_regist_key, sizeof(h->rp_regist_key));
			pbj_hex(&j, "morning", h->rp_key, sizeof(h->rp_key));
			pbj_end_obj(&j);
			pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
			break;
		}
		case CHIAKI_EVENT_LED_COLOR:
			pb_emit_session("{\"type\":\"led\",\"r\":%d,\"g\":%d,\"b\":%d}",
					event->led_state[0], event->led_state[1], event->led_state[2]);
			break;
		default:
			break;
	}
}

/* Remote Play through PSN: the hole punching handshake runs on its own
 * thread because it involves several round trips to Sony's servers. */
static bool g_session_started = false;
static ChiakiThread g_psn_thread;
static bool g_psn_thread_active = false;
static volatile bool g_psn_cancel = false;
static ChiakiHolepunchSession g_psn_hp = NULL;
static uint8_t g_psn_duid[32];
static bool g_psn_ps5 = false;

static void session_teardown_locked(void)
{
	if(g_psn_thread_active)
	{
		g_psn_cancel = true;
		if(g_psn_hp)
			chiaki_holepunch_main_thread_cancel(g_psn_hp, true);
		chiaki_thread_join(&g_psn_thread, NULL);
		g_psn_thread_active = false;
	}
	if(!g_session_active)
		return;
	chiaki_mutex_lock(&g_input_mutex);
	g_session_connected = false; // stop pushing controller state
	chiaki_mutex_unlock(&g_input_mutex);
	if(g_session_started)
	{
		chiaki_session_stop(&g_session);
		chiaki_session_join(&g_session);
	}
	pb_stream_activity(false);
	pb_mic_detach();
	pb_mic_detach();
	chiaki_session_fini(&g_session); // also releases the holepunch session
	g_psn_hp = NULL;
	g_session_active = false;
	g_session_started = false;
	g_session_connected = false;
	pb_video_stop();
	pb_audio_stop();
}

static void psn_quit(const char *message)
{
	PBJson j;
	pbj_init(&j);
	pbj_begin_obj(&j);
	pbj_str(&j, "type", "quit");
	pbj_int(&j, "reason", -1);
	pbj_str(&j, "reason_str", message);
	pbj_str(&j, "remote_str", NULL);
	pbj_bool(&j, "error", true);
	pbj_end_obj(&j);
	pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
}

static void psn_progress(const char *step)
{
	PBJson j;
	pbj_init(&j);
	pbj_begin_obj(&j);
	pbj_str(&j, "type", "psn_progress");
	pbj_str(&j, "step", step);
	pbj_end_obj(&j);
	pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
}

static void stats_reset(void);

static void *psn_connect_thread(void *user)
{
	(void)user;
	ChiakiHolepunchSession hp = g_psn_hp;
	ChiakiHolepunchConsoleType type = g_psn_ps5 ? CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS5 : CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS4;

	psn_progress("upnp");
	ChiakiErrorCode err = chiaki_holepunch_upnp_discover(hp);
	if(err != CHIAKI_ERR_SUCCESS)
		CHIAKI_LOGW(&pb_log, "UPnP discovery failed (%s), continuing", chiaki_error_string(err));
	if(g_psn_cancel)
		return NULL;

	psn_progress("session");
	err = chiaki_holepunch_session_create(hp);
	if(err == CHIAKI_ERR_SUCCESS && !g_psn_cancel)
		err = holepunch_session_create_offer(hp);
	if(err == CHIAKI_ERR_SUCCESS && !g_psn_cancel)
	{
		psn_progress("console");
		err = chiaki_holepunch_session_start(hp, g_psn_duid, type);
	}
	if(err == CHIAKI_ERR_SUCCESS && !g_psn_cancel)
	{
		psn_progress("punch");
		err = chiaki_holepunch_session_punch_hole(hp, CHIAKI_HOLEPUNCH_PORT_TYPE_CTRL);
	}
	if(g_psn_cancel)
		return NULL;
	if(err != CHIAKI_ERR_SUCCESS)
	{
		CHIAKI_LOGE(&pb_log, "PSN connection failed: %s", chiaki_error_string(err));
		psn_quit("PSN Connection Failed");
		return NULL;
	}

	psn_progress("stream");
	stats_reset();
	pb_stream_activity(true);
	err = chiaki_session_start(&g_session);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		CHIAKI_LOGE(&pb_log, "Session start failed: %s", chiaki_error_string(err));
		psn_quit("Session start failed");
		return NULL;
	}
	g_session_started = true;
	return NULL;
}

/* ---- console list of the PSN account ---- */

static ChiakiThread g_psn_list_thread;
static bool g_psn_list_active = false;

static void psn_list_append(PBJson *j, const char *token, ChiakiHolepunchConsoleType type, ChiakiErrorCode *err_out)
{
	ChiakiHolepunchDeviceInfo *devices = NULL;
	size_t count = 0;
	ChiakiErrorCode err = chiaki_holepunch_list_devices(token, type, &devices, &count, &pb_log);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		*err_out = err;
		return;
	}
	for(size_t i = 0; i < count; i++)
	{
		char name[sizeof(devices[i].device_name) + 1];
		memcpy(name, devices[i].device_name, sizeof(devices[i].device_name));
		name[sizeof(devices[i].device_name)] = '\0';
		pbj_begin_obj(j);
		pbj_str(j, "name", name);
		pbj_hex(j, "duid", devices[i].device_uid, sizeof(devices[i].device_uid));
		pbj_bool(j, "ps5", type == CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS5);
		pbj_bool(j, "remoteplay", devices[i].remoteplay_enabled);
		pbj_end_obj(j);
	}
	chiaki_holepunch_free_device_list(&devices);
}

static void *psn_list_thread(void *user)
{
	char *token = user;
	ChiakiErrorCode e5 = CHIAKI_ERR_SUCCESS, e4 = CHIAKI_ERR_SUCCESS;
	PBJson j;
	pbj_init(&j);
	pbj_begin_obj(&j);
	pbj_str(&j, "type", "devices");
	pbj_begin_arr(&j, "devices");
	psn_list_append(&j, token, CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS5, &e5);
	psn_list_append(&j, token, CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS4, &e4);
	pbj_end_arr(&j);
	if(e5 != CHIAKI_ERR_SUCCESS && e4 != CHIAKI_ERR_SUCCESS)
		pbj_str(&j, "error", chiaki_error_string(e5));
	pbj_end_obj(&j);
	pb_emit(PB_EVENT_PSN, pbj_finish(&j));
	free(token);
	return NULL;
}

PB_API int32_t pb_psn_list_devices(const char *psn_token)
{
	if(!psn_token || !*psn_token)
		return CHIAKI_ERR_INVALID_DATA;
	chiaki_mutex_lock(&g_api_mutex);
	if(g_psn_list_active)
	{
		chiaki_thread_join(&g_psn_list_thread, NULL);
		g_psn_list_active = false;
	}
	char *token = strdup(psn_token);
	ChiakiErrorCode err = chiaki_thread_create(&g_psn_list_thread, psn_list_thread, token);
	if(err == CHIAKI_ERR_SUCCESS)
		g_psn_list_active = true;
	else
		free(token);
	chiaki_mutex_unlock(&g_api_mutex);
	return err;
}

static ChiakiVideoResolutionPreset preset_for_height(int32_t height)
{
	if(height >= 1080)
		return CHIAKI_VIDEO_RESOLUTION_PRESET_1080p;
	if(height >= 720)
		return CHIAKI_VIDEO_RESOLUTION_PRESET_720p;
	if(height >= 540)
		return CHIAKI_VIDEO_RESOLUTION_PRESET_540p;
	return CHIAKI_VIDEO_RESOLUTION_PRESET_360p;
}

PB_API int32_t pb_session_start(const PBSessionConfig *config)
{
	if(!config || (!config->host && !config->use_psn) || (config->use_psn && !config->psn_token))
		return CHIAKI_ERR_INVALID_DATA;
	static bool stats_mutex_init = false;
	if(!stats_mutex_init)
	{
		chiaki_mutex_init(&g_stats_mutex, false);
		stats_mutex_init = true;
	}
	input_init_once();

	chiaki_mutex_lock(&g_api_mutex);
	session_teardown_locked();

	ChiakiConnectInfo info;
	memset(&info, 0, sizeof(info));
	info.ps5 = config->ps5 != 0;
	info.host = config->host ? config->host : "";
	memcpy(info.regist_key, config->regist_key, sizeof(info.regist_key));
	memcpy(info.morning, config->morning, sizeof(info.morning));
	memcpy(info.psn_account_id, config->psn_account_id, sizeof(info.psn_account_id));

	chiaki_connect_video_profile_preset(&info.video_profile, preset_for_height(config->height),
			config->fps >= 60 ? CHIAKI_VIDEO_FPS_PRESET_60 : CHIAKI_VIDEO_FPS_PRESET_30);
	if(config->bitrate_kbps > 0)
		info.video_profile.bitrate = (unsigned int)config->bitrate_kbps;
	ChiakiCodec codec = CHIAKI_CODEC_H264;
	if(info.ps5 && config->codec == 1)
		codec = CHIAKI_CODEC_H265;
	else if(info.ps5 && config->codec == 2)
		codec = CHIAKI_CODEC_H265_HDR;
	info.video_profile.codec = codec;
	info.video_profile_auto_downgrade = true;
	info.enable_keyboard = false;
	info.enable_dualsense = config->enable_dualsense != 0;
	info.audio_video_disabled = config->audio_enabled ? CHIAKI_NONE_DISABLED : CHIAKI_AUDIO_DISABLED;
	info.auto_regist = false;
	info.rudp_sock = NULL;
	info.packet_loss_max = config->packet_loss_max > 0.0 ? config->packet_loss_max : 0.05;
	info.enable_idr_on_fec_failure = true;

	PBVideoParams vp;
	vp.codec = codec;
	vp.width = (int32_t)info.video_profile.width;
	vp.height = (int32_t)info.video_profile.height;
	vp.fps = (int32_t)info.video_profile.max_fps;
	vp.hw_decode = config->hw_decode != 0;

	ChiakiErrorCode err = pb_video_start(&vp);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		CHIAKI_LOGE(&pb_log, "Video decoder init failed: %s", chiaki_error_string(err));
		goto error;
	}
	if(config->audio_enabled)
	{
		err = pb_audio_start(config->audio_buffer_ms > 0 ? config->audio_buffer_ms : 60);
		if(err != CHIAKI_ERR_SUCCESS)
			CHIAKI_LOGW(&pb_log, "Audio output unavailable, continuing without sound");
	}

	if(config->use_psn)
	{
		g_psn_hp = chiaki_holepunch_session_init(config->psn_token, &pb_log);
		if(!g_psn_hp)
		{
			CHIAKI_LOGE(&pb_log, "Failed to initialise the PSN connection");
			err = CHIAKI_ERR_MEMORY;
			goto error_av;
		}
		info.holepunch_session = g_psn_hp;
	}

	err = chiaki_session_init(&g_session, &info, &pb_log);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		CHIAKI_LOGE(&pb_log, "Session init failed: %s", chiaki_error_string(err));
		g_psn_hp = NULL;
		goto error_av;
	}
	// MTU / RTT stay at 0 like in chiaki-ng (Senkusha is not built there
	// either): announcing 1454 made the console send packets too big for
	// some Internet paths (dropped, then smeared picture).
	chiaki_session_set_event_cb(&g_session, session_event_cb, NULL);
	chiaki_session_set_video_sample_cb(&g_session, session_video_cb, NULL);
	ChiakiAudioSink sink;
	pb_audio_get_sink(&sink);
	chiaki_session_set_audio_sink(&g_session, &sink);
	pb_mic_attach(&g_session);
	if(info.enable_dualsense)
	{
		ChiakiAudioSink haptics;
		memset(&haptics, 0, sizeof(haptics));
		haptics.frame_cb = haptics_frame_cb;
		chiaki_session_set_haptics_sink(&g_session, &haptics);
	}
	g_haptic_l = g_haptic_r = 0;
	g_haptic_last_ms = 0;

	g_session_connected = false;
	if(config->use_psn)
	{
		memcpy(g_psn_duid, config->duid, sizeof(g_psn_duid));
		g_psn_ps5 = info.ps5;
		g_psn_cancel = false;
		g_session_active = true;
		g_session_started = false;
		err = chiaki_thread_create(&g_psn_thread, psn_connect_thread, NULL);
		if(err != CHIAKI_ERR_SUCCESS)
		{
			pb_mic_detach();
			chiaki_session_fini(&g_session);
			g_session_active = false;
			g_psn_hp = NULL;
			goto error_av;
		}
		g_psn_thread_active = true;
		chiaki_mutex_unlock(&g_api_mutex);
		CHIAKI_LOGI(&pb_log, "Connecting through PlayStation Network…");
		return CHIAKI_ERR_SUCCESS;
	}

	stats_reset();
	pb_stream_activity(true);
	err = chiaki_session_start(&g_session);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		CHIAKI_LOGE(&pb_log, "Session start failed: %s", chiaki_error_string(err));
		pb_mic_detach();
		chiaki_session_fini(&g_session);
		goto error_av;
	}
	g_session_active = true;
	g_session_started = true;
	chiaki_mutex_unlock(&g_api_mutex);
	CHIAKI_LOGI(&pb_log, "Session started: %ux%u@%u, %u kbps, codec %d",
			info.video_profile.width, info.video_profile.height, info.video_profile.max_fps,
			info.video_profile.bitrate, (int)codec);
	return CHIAKI_ERR_SUCCESS;

error_av:
	pb_audio_stop();
	pb_video_stop();
error:
	chiaki_mutex_unlock(&g_api_mutex);
	return err;
}

PB_API void pb_session_stop(void)
{
	if(!g_initialized)
		return;
	chiaki_mutex_lock(&g_api_mutex);
	session_teardown_locked();
	chiaki_mutex_unlock(&g_api_mutex);
}

PB_API int32_t pb_session_set_login_pin(const char *pin)
{
	if(!pin)
		return CHIAKI_ERR_INVALID_DATA;
	chiaki_mutex_lock(&g_api_mutex);
	ChiakiErrorCode err = CHIAKI_ERR_UNINITIALIZED;
	if(g_session_active)
		err = chiaki_session_set_login_pin(&g_session, (const uint8_t *)pin, strlen(pin));
	chiaki_mutex_unlock(&g_api_mutex);
	return err;
}

#define WITH_SESSION(stmt) do { \
	chiaki_mutex_lock(&g_api_mutex); \
	if(g_session_active) { stmt; } \
	chiaki_mutex_unlock(&g_api_mutex); \
} while(0)

PB_API void pb_session_go_home(void) { WITH_SESSION(chiaki_session_go_home(&g_session)); }
PB_API void pb_session_sleep_console(void) { WITH_SESSION(chiaki_session_goto_bed(&g_session)); }
PB_API void pb_session_request_idr(void) { WITH_SESSION(chiaki_session_request_idr(&g_session)); }
PB_API void pb_session_keyboard_set_text(const char *text) { WITH_SESSION(chiaki_session_keyboard_set_text(&g_session, text ? text : "")); }
PB_API void pb_session_keyboard_accept(void) { WITH_SESSION(chiaki_session_keyboard_accept(&g_session)); }
PB_API void pb_session_keyboard_reject(void) { WITH_SESSION(chiaki_session_keyboard_reject(&g_session)); }

PB_API void pb_session_get_stats(PBStats *out)
{
	if(!out)
		return;
	memset(out, 0, sizeof(*out));
	if(!g_session_active && !g_cloud_active)
		return;
	out->running = (g_session_connected || g_cloud_push) ? 1 : 0;
	pb_video_get_size(&out->width, &out->height);

	chiaki_mutex_lock(&g_stats_mutex);
	uint64_t now = chiaki_time_now_monotonic_ms();
	uint64_t elapsed = now - g_stats.window_start_ms;
	uint64_t frames = pb_video_frames_presented();
	if(elapsed >= 500)
	{
		g_stats.bitrate_mbps = (double)g_stats.bytes * 8.0 / ((double)elapsed * 1000.0);
		g_stats.fps = (double)(frames - g_stats.frames_at_window_start) * 1000.0 / (double)elapsed;
		g_stats.bytes = 0;
		g_stats.frames_at_window_start = frames;
		g_stats.window_start_ms = now;
	}
	out->bitrate_mbps = g_stats.bitrate_mbps;
	out->fps = g_stats.fps;
	out->frames_lost = g_stats.frames_lost;
	chiaki_mutex_unlock(&g_stats_mutex);

	out->rtt_ms = (double)(g_session_active ? g_session.rtt_us : g_cloud_rtt_us) / 1000.0;
	out->audio_latency_ms = pb_audio_latency_ms();
}

/* ---- PS Cloud bridge (libpscloud) ---- */

static void cloud_emit(int32_t type, const char *json)
{
	if(json)
		pb_emit((PBEventType)type, strdup(json));
}

static void cloud_log(int32_t level, const char *msg)
{
	chiaki_log(&pb_log, (ChiakiLogLevel)level, "[cloud] %s", msg ? msg : "");
}

static int32_t cloud_av_start(int32_t codec, int32_t width, int32_t height, int32_t fps,
		int32_t hw_decode, int32_t audio_buffer_ms)
{
	static bool stats_mutex_init = false;
	if(!stats_mutex_init)
	{
		chiaki_mutex_init(&g_stats_mutex, false);
		stats_mutex_init = true;
	}
	input_init_once();
	chiaki_mutex_lock(&g_api_mutex);
	session_teardown_locked(); // never two streams at once
	PBVideoParams vp;
	vp.codec = codec == 1 ? CHIAKI_CODEC_H265 : CHIAKI_CODEC_H264;
	vp.width = width;
	vp.height = height;
	vp.fps = fps;
	vp.hw_decode = hw_decode != 0;
	ChiakiErrorCode err = pb_video_start(&vp);
	if(err == CHIAKI_ERR_SUCCESS)
	{
		if(pb_audio_start(audio_buffer_ms > 0 ? audio_buffer_ms : 60) != CHIAKI_ERR_SUCCESS)
			CHIAKI_LOGW(&pb_log, "Audio output unavailable, continuing without sound");
		g_haptic_l = g_haptic_r = 0;
		g_haptic_last_ms = 0;
		g_cloud_rtt_us = 0;
		g_cloud_active = true;
		stats_reset();
		pb_stream_activity(true);
	}
	else
		CHIAKI_LOGE(&pb_log, "Video decoder init failed: %s", chiaki_error_string(err));
	chiaki_mutex_unlock(&g_api_mutex);
	return (int32_t)err;
}

static void cloud_av_stop(void)
{
	chiaki_mutex_lock(&g_api_mutex);
	if(g_cloud_active)
	{
		g_cloud_active = false;
		pb_stream_activity(false);
		pb_video_stop();
		pb_audio_stop();
	}
	chiaki_mutex_unlock(&g_api_mutex);
}

static void cloud_audio_sink(void *sink)
{
	pb_audio_get_sink((ChiakiAudioSink *)sink);
}

static void cloud_haptics_sink(void *sink)
{
	ChiakiAudioSink *s = sink;
	memset(s, 0, sizeof(*s));
	s->frame_cb = haptics_frame_cb;
}

static void cloud_attach(void (*push)(const void *), void (*idr)(void))
{
	input_init_once();
	chiaki_mutex_lock(&g_input_mutex);
	g_cloud_idr = idr;
	g_cloud_push = push;
	input_push_locked(); // the server starts from our current state
	chiaki_mutex_unlock(&g_input_mutex);
}

static void cloud_detach(void)
{
	input_init_once();
	chiaki_mutex_lock(&g_input_mutex);
	g_cloud_push = NULL;
	g_cloud_idr = NULL;
	chiaki_mutex_unlock(&g_input_mutex);
	static const uint8_t off[10] = { 0 };
	pb_gamepad_trigger_effects(0x05, off, 0x05, off);
	pb_gamepad_rumble(0, 0);
}

static void cloud_rumble(uint8_t left, uint8_t right)
{
	if(!g_rumble_enabled)
		return;
	pb_gamepad_rumble(left, right);
	pb_emit_session("{\"type\":\"rumble\",\"left\":%d,\"right\":%d}", left, right);
}

static void cloud_triggers(uint8_t type_left, const uint8_t *left, uint8_t type_right, const uint8_t *right)
{
	if(!g_triggers_enabled)
		return;
	pb_gamepad_trigger_effects(type_left, left, type_right, right);
	PBJson j;
	pbj_init(&j);
	pbj_begin_obj(&j);
	pbj_str(&j, "type", "triggers");
	pbj_int(&j, "type_left", type_left);
	pbj_int(&j, "type_right", type_right);
	pbj_hex(&j, "left", left, 10);
	pbj_hex(&j, "right", right, 10);
	pbj_end_obj(&j);
	pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
}

static void cloud_set_rtt_us(uint64_t rtt_us) { g_cloud_rtt_us = rtt_us; }

static bool cloud_video_sample(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user)
{
	return session_video_cb(buf, buf_size, frames_lost, frame_recovered, user);
}

PB_API const PBCloudBridge *pb_cloud_bridge(void)
{
	static const PBCloudBridge bridge = {
		PB_CLOUD_BRIDGE_VERSION,
		cloud_emit,
		cloud_log,
		cloud_av_start,
		cloud_av_stop,
		cloud_video_sample,
		cloud_audio_sink,
		cloud_haptics_sink,
		cloud_attach,
		cloud_detach,
		cloud_rumble,
		cloud_triggers,
		cloud_set_rtt_us,
	};
	return &bridge;
}

PB_API int32_t pb_mic_set_enabled(int32_t enabled)
{
	chiaki_mutex_lock(&g_api_mutex);
	int32_t r = g_session_active ? pb_mic_enable(enabled != 0) : CHIAKI_ERR_UNINITIALIZED;
	chiaki_mutex_unlock(&g_api_mutex);
	return r;
}

PB_API void pb_set_ca_file(const char *path)
{
	if(!path || !*path)
		return;
#if defined(_WIN32)
	_putenv_s("SSL_CERT_FILE", path);
#else
	setenv("SSL_CERT_FILE", path, 1);
#endif
	CHIAKI_LOGI(&pb_log, "CA bundle: %s", path);
}
