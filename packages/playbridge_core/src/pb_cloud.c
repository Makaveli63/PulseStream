// SPDX-License-Identifier: AGPL-3.0-only
//
// libpscloud: PS Cloud (PS Plus Premium cloud streaming) for PulseStream.
//
// Built against Pylux's fork of chiaki (third_party/pylux-lib), which adds
// the PS Now / PS5 cloud catalog, the Kamaji + Gaikai allocation and the
// cloud variant of the Takion stream. Decoding, audio, controllers and the
// event bus stay in libplaybridge_core and are reached through the
// PBCloudBridge function table (pb_cloud_bridge.h), so the two chiakis are
// never linked together.

#include "pb_cloud_bridge.h"

#include <chiaki/cloudcatalog.h>
#include <chiaki/cloudsession.h>
#include <chiaki/controller.h>
#include <chiaki/log.h>
#include <chiaki/session.h>
#include <chiaki/takion.h>
#include <chiaki/time.h>
#include <chiaki/thread.h>

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <takion.pb.h>
#include <pb_encode.h>

#if defined(_WIN32)
#define PSC_API __declspec(dllexport)
#else
#define PSC_API __attribute__((visibility("default"))) __attribute__((used))
#endif

#define PSC_EVENT_SESSION 3 // PBEventType
#define PSC_EVENT_CLOUD 5

typedef struct
{
	const char *service_type;         // "psnow" | "pscloud"
	const char *game_identifier;      // streamIdentifier from the catalog
	const char *game_name;
	const char *npsso;
	const char *store_country;
	const char *store_lang;
	const char *owned_entitlement_id;
	const char *owned_platform;
	const char *forced_datacenter;    // "" = automatic
	const char *game_language;        // e.g. "fr-FR"
	int32_t catalog_is_foreign;
	int32_t resolution;               // 720 | 1080 | 1440 | 2160
	int32_t bitrate_kbps;
	int32_t hw_decode;
	int32_t audio_buffer_ms;
} PSCStartConfig;

static const PBCloudBridge *B = NULL;
static ChiakiLog g_log;

static void log_cb(ChiakiLogLevel level, const char *msg, void *user)
{
	(void)user;
	if(B)
		B->log((int32_t)level, msg);
}

/* ---- small JSON helpers ---- */

static char *json_escape(const char *s)
{
	if(!s)
		s = "";
	size_t n = strlen(s);
	char *out = malloc(n * 6 + 3);
	if(!out)
		return NULL;
	char *o = out;
	*o++ = '"';
	for(const unsigned char *p = (const unsigned char *)s; *p; p++)
	{
		switch(*p)
		{
			case '"': *o++ = '\\'; *o++ = '"'; break;
			case '\\': *o++ = '\\'; *o++ = '\\'; break;
			case '\n': *o++ = '\\'; *o++ = 'n'; break;
			case '\r': *o++ = '\\'; *o++ = 'r'; break;
			case '\t': *o++ = '\\'; *o++ = 't'; break;
			default:
				if(*p < 0x20)
					o += sprintf(o, "\\u%04x", *p);
				else
					*o++ = (char)*p;
		}
	}
	*o++ = '"';
	*o = '\0';
	return out;
}

static void emit_fmt(int32_t type, const char *fmt, ...)
{
	if(!B)
		return;
	char tmp[2048];
	va_list args;
	va_start(args, fmt);
	vsnprintf(tmp, sizeof(tmp), fmt, args);
	va_end(args);
	B->emit(type, tmp);
}

static void emit_quit(const char *message)
{
	char *m = json_escape(message);
	emit_fmt(PSC_EVENT_SESSION, "{\"type\":\"quit\",\"reason\":-1,\"reason_str\":%s,\"remote_str\":null,\"error\":true,\"cloud\":true}",
			m ? m : "\"\"");
	free(m);
}

static char *dup_str(const char *s) { return strdup(s ? s : ""); }

PSC_API int32_t psc_init(const PBCloudBridge *bridge, uint32_t log_mask)
{
	if(!bridge || bridge->version != PB_CLOUD_BRIDGE_VERSION)
		return -1;
	B = bridge;
	chiaki_log_init(&g_log, log_mask, log_cb, NULL);
	return 0;
}

PSC_API void psc_free(void *p) { free(p); }

/* ---------------------------------------------------------------------- */
/* Catalog                                                                 */
/* ---------------------------------------------------------------------- */

typedef struct
{
	char *npsso, *locale, *cache_dir;
	bool force;
} CatalogJob;

static ChiakiThread g_catalog_thread;
static bool g_catalog_running = false;
static ChiakiMutex g_catalog_mutex;
static bool g_catalog_mutex_init = false;

static void *catalog_thread(void *user)
{
	CatalogJob *job = user;
	ChiakiCloudCatalogConfig cfg;
	memset(&cfg, 0, sizeof(cfg));
	cfg.npsso = job->npsso;
	cfg.locale = job->locale;
	cfg.cache_dir = job->cache_dir;
	cfg.force_refresh = job->force;
	ChiakiCloudCatalogResult res;
	memset(&res, 0, sizeof(res));
	ChiakiErrorCode err = chiaki_cloudcatalog_fetch_unified(&cfg, &res, &g_log);
	if(res.json)
	{
		size_t n = strlen(res.json);
		char *msg = malloc(n + 32);
		if(msg)
		{
			sprintf(msg, "{\"type\":\"catalog\",\"data\":%s}", res.json);
			if(B)
				B->emit(PSC_EVENT_CLOUD, msg);
			free(msg);
		}
	}
	else
	{
		char *e = json_escape(res.error_message ? res.error_message : chiaki_error_string(err));
		emit_fmt(PSC_EVENT_CLOUD, "{\"type\":\"catalog_error\",\"error\":%s}", e ? e : "\"\"");
		free(e);
	}
	chiaki_cloudcatalog_result_fini(&res);
	free(job->npsso);
	free(job->locale);
	free(job->cache_dir);
	free(job);
	chiaki_mutex_lock(&g_catalog_mutex);
	g_catalog_running = false;
	chiaki_mutex_unlock(&g_catalog_mutex);
	return NULL;
}

/** Fetches the cloud catalog on a worker thread. The result arrives as a
 *  PSC_EVENT_CLOUD event: {"type":"catalog","data":{...}} or
 *  {"type":"catalog_error","error":str}. */
PSC_API int32_t psc_catalog_fetch(const char *npsso, const char *locale, const char *cache_dir, int32_t force)
{
	if(!B || !npsso || !*npsso)
		return -1;
	if(!g_catalog_mutex_init)
	{
		chiaki_mutex_init(&g_catalog_mutex, false);
		g_catalog_mutex_init = true;
	}
	chiaki_mutex_lock(&g_catalog_mutex);
	if(g_catalog_running)
	{
		chiaki_mutex_unlock(&g_catalog_mutex);
		return 1; // already loading, its result will come
	}
	// the previous run has finished: release its thread
	static bool joinable = false;
	if(joinable)
		chiaki_thread_join(&g_catalog_thread, NULL);
	CatalogJob *job = calloc(1, sizeof(CatalogJob));
	if(!job)
	{
		chiaki_mutex_unlock(&g_catalog_mutex);
		return -1;
	}
	job->npsso = dup_str(npsso);
	job->locale = dup_str(locale && *locale ? locale : "en-US");
	job->cache_dir = dup_str(cache_dir);
	job->force = force != 0;
	g_catalog_running = true;
	if(chiaki_thread_create(&g_catalog_thread, catalog_thread, job) != CHIAKI_ERR_SUCCESS)
	{
		g_catalog_running = false;
		joinable = false;
		chiaki_mutex_unlock(&g_catalog_mutex);
		free(job->npsso); free(job->locale); free(job->cache_dir); free(job);
		return -1;
	}
	joinable = true;
	chiaki_mutex_unlock(&g_catalog_mutex);
	return 0;
}

PSC_API void psc_catalog_invalidate(const char *cache_dir)
{
	if(cache_dir && *cache_dir)
		chiaki_cloudcatalog_invalidate_cache(cache_dir);
}

/* ---------------------------------------------------------------------- */
/* Streaming                                                               */
/* ---------------------------------------------------------------------- */

typedef struct
{
	char *service_type, *game_identifier, *game_name, *npsso, *store_country, *store_lang;
	char *owned_entitlement_id, *owned_platform, *forced_datacenter, *game_language;
	bool catalog_is_foreign;
	int resolution, bitrate_kbps, hw_decode, audio_buffer_ms;
} StartJob;

static ChiakiMutex g_mutex;
static bool g_mutex_init = false;
static ChiakiThread g_thread;
static bool g_thread_active = false;
static volatile bool g_cancel = false;
static ChiakiSession g_session;
static bool g_session_inited = false;
static bool g_session_started = false;
static volatile bool g_connected = false;
static StartJob *g_job = NULL;
static ChiakiCloudProvisionResult g_prov;
static bool g_prov_valid = false;

static void job_free(StartJob *j)
{
	if(!j)
		return;
	free(j->service_type); free(j->game_identifier); free(j->game_name); free(j->npsso);
	free(j->store_country); free(j->store_lang); free(j->owned_entitlement_id);
	free(j->owned_platform); free(j->forced_datacenter); free(j->game_language);
	free(j);
}

static void push_controller(const void *state)
{
	if(g_connected)
		chiaki_session_set_controller_state(&g_session, (ChiakiControllerState *)state);
}

/** Asks the cloud server for a key frame (same Takion message as Remote Play):
 *  after a lost frame the picture is otherwise rebuilt from missing references
 *  (smeared, purple blocks) until the next key frame. */
static void request_idr(void)
{
	static uint64_t last_ms = 0;
	static int logged = 0;
	uint64_t now = chiaki_time_now_monotonic_ms();
	if(!g_connected || now - last_ms < 300)
		return;
	last_ms = now;
	tkproto_TakionMessage msg = { 0 };
	msg.type = tkproto_TakionMessage_PayloadType_IDRREQUEST;
	uint8_t buf[0x10];
	pb_ostream_t stream = pb_ostream_from_buffer(buf, sizeof(buf));
	if(!pb_encode(&stream, tkproto_TakionMessage_fields, &msg))
		return;
	ChiakiErrorCode err = chiaki_takion_send_message_data(&g_session.stream_connection.takion, 1, 2, buf, stream.bytes_written, NULL);
	if(logged < 5)
	{
		logged++;
		char line[96];
		snprintf(line, sizeof(line), "PS Cloud : image complète demandée au serveur (%s)", err == CHIAKI_ERR_SUCCESS ? "envoyé" : "échec");
		B->log(CHIAKI_LOG_INFO, line);
	}
}

static bool video_sample(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user)
{
	if(frames_lost > 0)
		request_idr();
	static uint64_t last_rtt = 0;
	if(g_session.rtt_us != last_rtt)
	{
		last_rtt = g_session.rtt_us;
		B->set_rtt_us(last_rtt);
	}
	return B->video_sample(buf, buf_size, frames_lost, frame_recovered, user);
}

static void event_cb(ChiakiEvent *event, void *user)
{
	(void)user;
	switch(event->type)
	{
		case CHIAKI_EVENT_CONNECTED:
			g_connected = true;
			B->attach(push_controller, request_idr);
			emit_fmt(PSC_EVENT_SESSION, "{\"type\":\"connected\",\"cloud\":true}");
			break;
		case CHIAKI_EVENT_QUIT:
		{
			g_connected = false;
			B->detach();
			char *r = json_escape(chiaki_quit_reason_string(event->quit.reason));
			char *rs = event->quit.reason_str ? json_escape(event->quit.reason_str) : NULL;
			emit_fmt(PSC_EVENT_SESSION, "{\"type\":\"quit\",\"reason\":%d,\"reason_str\":%s,\"remote_str\":%s,\"error\":%s,\"cloud\":true}",
					(int)event->quit.reason, r ? r : "\"\"", rs ? rs : "null",
					chiaki_quit_reason_is_error(event->quit.reason) ? "true" : "false");
			free(r);
			free(rs);
			break;
		}
		case CHIAKI_EVENT_RUMBLE:
			B->rumble(event->rumble.left, event->rumble.right);
			break;
		case CHIAKI_EVENT_TRIGGER_EFFECTS:
			B->triggers(event->trigger_effects.type_left, event->trigger_effects.left,
					event->trigger_effects.type_right, event->trigger_effects.right);
			break;
		case CHIAKI_EVENT_LED_COLOR:
			emit_fmt(PSC_EVENT_SESSION, "{\"type\":\"led\",\"r\":%d,\"g\":%d,\"b\":%d}",
					event->led_state[0], event->led_state[1], event->led_state[2]);
			break;
		default:
			break;
	}
}

static void progress_cb(const char *stage, void *user)
{
	(void)user;
	char *s = json_escape(stage);
	emit_fmt(PSC_EVENT_SESSION, "{\"type\":\"cloud_progress\",\"text\":%s}", s ? s : "\"\"");
	free(s);
}

static bool cancelled_cb(void *user)
{
	(void)user;
	return g_cancel;
}

static void *start_thread(void *user)
{
	StartJob *job = user;
	ChiakiCloudProvisionConfig cfg;
	memset(&cfg, 0, sizeof(cfg));
	cfg.service_type = job->service_type;
	cfg.game_identifier = job->game_identifier;
	cfg.game_name = job->game_name;
	cfg.npsso = job->npsso;
	cfg.store_country = job->store_country;
	cfg.store_lang = job->store_lang;
	cfg.owned_entitlement_id = job->owned_entitlement_id;
	cfg.owned_platform = job->owned_platform;
	cfg.catalog_is_foreign = job->catalog_is_foreign;
	cfg.skip_account_attr_check = false;
	cfg.forced_datacenter = job->forced_datacenter;
	cfg.prior_datacenters_json = "";
	cfg.game_language = job->game_language;
	cfg.resolution = job->resolution;
	cfg.bitrate_kbps = job->bitrate_kbps;
	cfg.progress = progress_cb;
	cfg.is_cancelled = cancelled_cb;

	memset(&g_prov, 0, sizeof(g_prov));
	ChiakiErrorCode err = chiaki_cloud_provision_session(&cfg, &g_prov, &g_log);
	g_prov_valid = true;
	if(g_cancel)
		return NULL;
	if(err != CHIAKI_ERR_SUCCESS || g_prov.err != CHIAKI_ERR_SUCCESS)
	{
		const char *msg = g_prov.error_message ? g_prov.error_message : chiaki_error_string(err);
		CHIAKI_LOGE(&g_log, "Cloud allocation failed: %s", msg);
		emit_quit(msg);
		return NULL;
	}
	CHIAKI_LOGI(&g_log, "Cloud server %s:%d (%s, %s)", g_prov.server_ip, g_prov.server_port,
			job->service_type, g_prov.platform);

	bool pscloud = strcmp(job->service_type, "pscloud") == 0;
	ChiakiConnectInfo info;
	memset(&info, 0, sizeof(info));
	info.ps5 = strcmp(g_prov.platform, "ps5") == 0 || pscloud;
	info.host = g_prov.server_ip;
	chiaki_connect_video_profile_preset(&info.video_profile,
			job->resolution >= 1080 ? CHIAKI_VIDEO_RESOLUTION_PRESET_1080p : CHIAKI_VIDEO_RESOLUTION_PRESET_720p,
			CHIAKI_VIDEO_FPS_PRESET_60);
	if(job->resolution >= 2160) { info.video_profile.width = 3840; info.video_profile.height = 2160; }
	else if(job->resolution >= 1440) { info.video_profile.width = 2560; info.video_profile.height = 1440; }
	if(job->bitrate_kbps > 0)
		info.video_profile.bitrate = (unsigned int)job->bitrate_kbps;
	info.video_profile.codec = pscloud ? CHIAKI_CODEC_H265 : CHIAKI_CODEC_H264;
	info.video_profile_auto_downgrade = true;
	info.enable_keyboard = false;
	info.enable_dualsense = true;
	info.audio_video_disabled = CHIAKI_NONE_DISABLED;
	info.auto_regist = false;
	info.packet_loss_max = 0.05;
	info.service_type = pscloud ? CHIAKI_SERVICE_TYPE_PSCLOUD : CHIAKI_SERVICE_TYPE_PSNOW;
	info.cloud_launch_spec = g_prov.launch_spec;
	info.cloud_handshake_key = g_prov.handshake_key;
	info.cloud_session_id = g_prov.session_id;
	info.cloud_port = (uint16_t)g_prov.server_port;
	info.cloud_psn_wrapper_type = g_prov.psn_wrapper_type;
	info.cloud_mtu_in = g_prov.mtu_in;
	info.cloud_mtu_out = g_prov.mtu_out;
	info.cloud_rtt_us = g_prov.rtt_us;

	progress_cb("Démarrage du flux…", NULL);
	int32_t av = B->av_start(pscloud ? 1 : 0, (int32_t)info.video_profile.width, (int32_t)info.video_profile.height,
			(int32_t)info.video_profile.max_fps, job->hw_decode, job->audio_buffer_ms);
	if(av != 0)
	{
		emit_quit("Video decoder init failed");
		return NULL;
	}
	err = chiaki_session_init(&g_session, &info, &g_log);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		B->av_stop();
		emit_quit(chiaki_error_string(err));
		return NULL;
	}
	g_session_inited = true;
	chiaki_session_set_event_cb(&g_session, event_cb, NULL);
	chiaki_session_set_video_sample_cb(&g_session, video_sample, NULL);
	ChiakiAudioSink sink;
	memset(&sink, 0, sizeof(sink));
	B->audio_sink(&sink);
	chiaki_session_set_audio_sink(&g_session, &sink);
	ChiakiAudioSink haptics;
	memset(&haptics, 0, sizeof(haptics));
	B->haptics_sink(&haptics);
	chiaki_session_set_haptics_sink(&g_session, &haptics);
	if(g_cancel)
		return NULL;
	err = chiaki_session_start(&g_session);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		emit_quit(chiaki_error_string(err));
		return NULL;
	}
	g_session_started = true;
	return NULL;
}

static void teardown_locked(void)
{
	if(g_thread_active)
	{
		g_cancel = true;
		chiaki_thread_join(&g_thread, NULL);
		g_thread_active = false;
	}
	if(g_connected || B)
	{
		g_connected = false;
		if(B)
			B->detach();
	}
	if(g_session_started)
	{
		chiaki_session_stop(&g_session);
		chiaki_session_join(&g_session);
		g_session_started = false;
	}
	if(g_session_inited)
	{
		chiaki_session_fini(&g_session);
		g_session_inited = false;
	}
	if(B)
		B->av_stop();
	if(g_prov_valid)
	{
		chiaki_cloud_provision_result_fini(&g_prov);
		g_prov_valid = false;
	}
	job_free(g_job);
	g_job = NULL;
}

/** Allocates a cloud machine for the game and streams it. Returns at once;
 *  progress ({"type":"cloud_progress"}), connection and quit arrive as
 *  session events like Remote Play. */
PSC_API int32_t psc_start(const PSCStartConfig *c)
{
	if(!B || !c || !c->service_type || !c->game_identifier || !c->npsso)
		return -1;
	if(!g_mutex_init)
	{
		chiaki_mutex_init(&g_mutex, false);
		g_mutex_init = true;
	}
	chiaki_mutex_lock(&g_mutex);
	teardown_locked();
	StartJob *job = calloc(1, sizeof(StartJob));
	if(!job)
	{
		chiaki_mutex_unlock(&g_mutex);
		return -1;
	}
	job->service_type = dup_str(c->service_type);
	job->game_identifier = dup_str(c->game_identifier);
	job->game_name = dup_str(c->game_name);
	job->npsso = dup_str(c->npsso);
	job->store_country = dup_str(c->store_country);
	job->store_lang = dup_str(c->store_lang);
	job->owned_entitlement_id = dup_str(c->owned_entitlement_id);
	job->owned_platform = dup_str(c->owned_platform);
	job->forced_datacenter = dup_str(c->forced_datacenter);
	job->game_language = dup_str(c->game_language);
	job->catalog_is_foreign = c->catalog_is_foreign != 0;
	job->resolution = c->resolution > 0 ? c->resolution : 1080;
	job->bitrate_kbps = c->bitrate_kbps;
	job->hw_decode = c->hw_decode;
	job->audio_buffer_ms = c->audio_buffer_ms;
	g_job = job;
	g_cancel = false;
	if(chiaki_thread_create(&g_thread, start_thread, job) != CHIAKI_ERR_SUCCESS)
	{
		job_free(job);
		g_job = NULL;
		chiaki_mutex_unlock(&g_mutex);
		return -1;
	}
	g_thread_active = true;
	chiaki_mutex_unlock(&g_mutex);
	return 0;
}

PSC_API void psc_stop(void)
{
	if(!g_mutex_init)
		return;
	chiaki_mutex_lock(&g_mutex);
	teardown_locked();
	chiaki_mutex_unlock(&g_mutex);
}

PSC_API void psc_go_home(void)
{
	if(g_connected)
		chiaki_session_go_home(&g_session);
}
