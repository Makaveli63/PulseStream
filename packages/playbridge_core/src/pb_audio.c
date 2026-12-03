// SPDX-License-Identifier: AGPL-3.0-only
//
// Audio: Opus frames from the console -> libopus -> jitter buffer -> miniaudio
// (WASAPI on Windows, PulseAudio/ALSA on Linux, AAudio/OpenSL ES on Android).

#include "pb_internal.h"

#include <chiaki/config.h>
#include <chiaki/thread.h>

#include <opus.h>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#include <stdlib.h>
#include <string.h>

#define MA_NO_DECODING
#define MA_NO_ENCODING
#define MA_NO_GENERATION
#define MA_NO_RESOURCE_MANAGER
#define MA_NO_NODE_GRAPH
#define MA_NO_ENGINE
#define MINIAUDIO_IMPLEMENTATION
#include "third_party/miniaudio.h"

#define RING_SECONDS 1

/* Shared miniaudio context. iOS: play-and-record (needed for the microphone),
 * still audible with the silent switch on, routed to the loud speaker and
 * Bluetooth headphones. Elsewhere the default context is fine (NULL). */
static ma_context *audio_context(void)
{
#if defined(__APPLE__) && TARGET_OS_IPHONE
	static ma_context ctx;
	static int state = 0; // 0 = not tried, 1 = ok, -1 = failed
	if(state == 0)
	{
		ma_context_config cc = ma_context_config_init();
		cc.coreaudio.sessionCategory = ma_ios_session_category_play_and_record;
		cc.coreaudio.sessionCategoryOptions = ma_ios_session_category_option_default_to_speaker
			| ma_ios_session_category_option_allow_bluetooth
			| ma_ios_session_category_option_allow_bluetooth_a2dp;
		state = ma_context_init(NULL, 0, &cc, &ctx) == MA_SUCCESS ? 1 : -1;
	}
	return state == 1 ? &ctx : NULL;
#else
	return NULL;
#endif
}

typedef struct {
	bool started;
	bool device_ready;
	ma_device device;
	OpusDecoder *opus;
	uint32_t channels;
	uint32_t rate;
	uint32_t frame_size;
	int16_t *pcm;

	ChiakiMutex mutex;
	int16_t *ring;
	size_t ring_cap;   // in samples (frames * channels)
	size_t ring_read;
	size_t ring_fill;  // in samples
	bool primed;       // playback starts once target latency is buffered
	int32_t target_ms; // current target, adapted between floor_ms and max_ms
	int32_t max_ms;    // the "Tampon audio" setting: never more than this
	int32_t floor_ms;
	uint32_t steady;   // decoded frames since the last underrun
} PBAudio;

static PBAudio g_audio;
static bool g_audio_mutex_init = false;
static volatile float g_volume = 1.0f;
static volatile bool g_muted = false;

PB_API void pb_audio_set_volume(float volume)
{
	if(volume < 0.0f)
		volume = 0.0f;
	if(volume > 1.0f)
		volume = 1.0f;
	g_volume = volume;
}

PB_API void pb_audio_set_muted(int32_t muted) { g_muted = muted != 0; }

static size_t ms_to_samples(int32_t ms)
{
	return (size_t)g_audio.rate * g_audio.channels * (size_t)ms / 1000;
}

static void data_callback(ma_device *device, void *output, const void *input, ma_uint32 frame_count)
{
	(void)device;
	(void)input;
	int16_t *out = output;
	size_t wanted = (size_t)frame_count * g_audio.channels;
	size_t got = 0;

	chiaki_mutex_lock(&g_audio.mutex);
	if(!g_audio.primed && g_audio.ring_fill >= ms_to_samples(g_audio.target_ms))
		g_audio.primed = true;
	if(g_audio.primed)
	{
		while(got < wanted && g_audio.ring_fill > 0)
		{
			size_t chunk = g_audio.ring_cap - g_audio.ring_read;
			if(chunk > g_audio.ring_fill)
				chunk = g_audio.ring_fill;
			if(chunk > wanted - got)
				chunk = wanted - got;
			memcpy(out + got, g_audio.ring + g_audio.ring_read, chunk * sizeof(int16_t));
			got += chunk;
			g_audio.ring_read = (g_audio.ring_read + chunk) % g_audio.ring_cap;
			g_audio.ring_fill -= chunk;
		}
		if(g_audio.ring_fill == 0 && got < wanted)
		{
			g_audio.primed = false; // underrun: re-buffer, with a bit more margin
			g_audio.steady = 0;
			if(g_audio.target_ms < g_audio.max_ms)
				g_audio.target_ms = g_audio.target_ms + 10 > g_audio.max_ms ? g_audio.max_ms : g_audio.target_ms + 10;
		}
	}
	chiaki_mutex_unlock(&g_audio.mutex);

	if(got < wanted)
		memset(out + got, 0, (wanted - got) * sizeof(int16_t));

	float vol = g_muted ? 0.0f : g_volume;
	if(vol < 0.999f)
	{
		for(size_t i = 0; i < got; i++)
			out[i] = (int16_t)((float)out[i] * vol);
	}
}

static void device_teardown(void)
{
	if(g_audio.device_ready)
	{
		ma_device_uninit(&g_audio.device);
		g_audio.device_ready = false;
	}
	if(g_audio.opus)
	{
		opus_decoder_destroy(g_audio.opus);
		g_audio.opus = NULL;
	}
	free(g_audio.pcm);
	g_audio.pcm = NULL;
	free(g_audio.ring);
	g_audio.ring = NULL;
	g_audio.ring_cap = g_audio.ring_fill = g_audio.ring_read = 0;
}

static void audio_header_cb(ChiakiAudioHeader *header, void *user)
{
	(void)user;
	if(!g_audio.started)
		return;
	CHIAKI_LOGI(&pb_log, "Audio stream: %u ch, %u Hz, frame size %u", header->channels, header->rate, header->frame_size);

	if(g_audio.device_ready) // uninit outside the lock (data callback takes it)
	{
		ma_device_uninit(&g_audio.device);
		g_audio.device_ready = false;
	}
	chiaki_mutex_lock(&g_audio.mutex);
	device_teardown();
	g_audio.channels = header->channels;
	g_audio.rate = header->rate;
	g_audio.frame_size = header->frame_size;
	g_audio.ring_cap = (size_t)header->rate * header->channels * RING_SECONDS;
	g_audio.ring = calloc(g_audio.ring_cap, sizeof(int16_t));
	g_audio.pcm = calloc((size_t)header->frame_size * header->channels * 2, sizeof(int16_t));
	g_audio.primed = false;
	int opus_err = 0;
	g_audio.opus = opus_decoder_create((opus_int32)header->rate, (int)header->channels, &opus_err);
	chiaki_mutex_unlock(&g_audio.mutex);

	if(!g_audio.opus || !g_audio.ring || !g_audio.pcm)
	{
		CHIAKI_LOGE(&pb_log, "Failed to create Opus decoder (%d)", opus_err);
		return;
	}

	ma_device_config cfg = ma_device_config_init(ma_device_type_playback);
	cfg.playback.format = ma_format_s16;
	cfg.playback.channels = header->channels;
	cfg.sampleRate = header->rate;
	cfg.dataCallback = data_callback;
	cfg.performanceProfile = ma_performance_profile_low_latency;
	cfg.periodSizeInMilliseconds = 10;
	if(ma_device_init(audio_context(), &cfg, &g_audio.device) != MA_SUCCESS)
	{
		CHIAKI_LOGE(&pb_log, "Failed to open audio output device");
		return;
	}
	g_audio.device_ready = true;
	if(ma_device_start(&g_audio.device) != MA_SUCCESS)
		CHIAKI_LOGE(&pb_log, "Failed to start audio output device");
}

static void audio_frame_cb(uint8_t *buf, size_t buf_size, void *user)
{
	(void)user;
	if(!g_audio.started || !g_audio.opus)
		return;
	int samples = opus_decode(g_audio.opus, buf, (opus_int32)buf_size, g_audio.pcm, (int)g_audio.frame_size * 2, 0);
	if(samples <= 0)
	{
		CHIAKI_LOGW(&pb_log, "Opus decode error %d", samples);
		return;
	}
	size_t count = (size_t)samples * g_audio.channels;

	chiaki_mutex_lock(&g_audio.mutex);
	// Adaptive latency (like PXPlay/Asobi): start low, grow on an underrun,
	// shrink again after ~20 s without one.
	if(++g_audio.steady >= 2000 && g_audio.target_ms > g_audio.floor_ms)
	{
		g_audio.steady = 0;
		g_audio.target_ms = g_audio.target_ms - 5 < g_audio.floor_ms ? g_audio.floor_ms : g_audio.target_ms - 5;
	}
	// Keep latency bounded (sound in sync with the picture): above target +
	// half of it (at least 30 ms), drop the oldest audio back to the target.
	// It used to wait until 3x the target, so the sound could lag ~200 ms.
	int slack = g_audio.target_ms / 2 < 30 ? 30 : g_audio.target_ms / 2;
	size_t max_fill = ms_to_samples(g_audio.target_ms + slack);
	if(g_audio.ring_fill + count > max_fill || g_audio.ring_fill + count > g_audio.ring_cap)
	{
		size_t keep = ms_to_samples(g_audio.target_ms);
		if(keep > g_audio.ring_fill)
			keep = g_audio.ring_fill;
		size_t drop = g_audio.ring_fill - keep;
		drop -= drop % g_audio.channels;
		g_audio.ring_read = (g_audio.ring_read + drop) % g_audio.ring_cap;
		g_audio.ring_fill -= drop;
	}
	size_t write = (g_audio.ring_read + g_audio.ring_fill) % g_audio.ring_cap;
	for(size_t i = 0; i < count && g_audio.ring_fill < g_audio.ring_cap; i++)
	{
		g_audio.ring[write] = g_audio.pcm[i];
		write = (write + 1) % g_audio.ring_cap;
		g_audio.ring_fill++;
	}
	chiaki_mutex_unlock(&g_audio.mutex);
}

ChiakiErrorCode pb_audio_start(int32_t buffer_ms)
{
	if(!g_audio_mutex_init)
	{
		chiaki_mutex_init(&g_audio.mutex, false);
		g_audio_mutex_init = true;
	}
	pb_audio_stop();
	g_audio.max_ms = buffer_ms < 20 ? 20 : (buffer_ms > 300 ? 300 : buffer_ms);
	g_audio.floor_ms = g_audio.max_ms < 30 ? g_audio.max_ms : 30;
	// start halfway between the floor and the setting
	g_audio.target_ms = (g_audio.floor_ms + g_audio.max_ms) / 2;
	g_audio.steady = 0;
	g_audio.started = true;
	return CHIAKI_ERR_SUCCESS;
}

void pb_audio_stop(void)
{
	if(!g_audio_mutex_init)
		return;
	g_audio.started = false;
	// The device must be uninitialised without holding the mutex the
	// data callback uses, otherwise ma_device_uninit could dead-lock.
	if(g_audio.device_ready)
	{
		ma_device_uninit(&g_audio.device);
		g_audio.device_ready = false;
	}
	chiaki_mutex_lock(&g_audio.mutex);
	device_teardown();
	chiaki_mutex_unlock(&g_audio.mutex);
}

void pb_audio_get_sink(ChiakiAudioSink *sink)
{
	memset(sink, 0, sizeof(*sink));
	sink->user = NULL;
	sink->header_cb = audio_header_cb;
	sink->frame_cb = audio_frame_cb;
}

double pb_audio_latency_ms(void)
{
	if(!g_audio_mutex_init || !g_audio.rate || !g_audio.channels)
		return 0.0;
	chiaki_mutex_lock(&g_audio.mutex);
	double ms = (double)g_audio.ring_fill * 1000.0 / ((double)g_audio.rate * g_audio.channels);
	chiaki_mutex_unlock(&g_audio.mutex);
	return ms;
}

/* ---------------------------------------------------------------------- */
/* Microphone (voice chat): miniaudio capture -> Opus -> console           */
/* ---------------------------------------------------------------------- */

#if CHIAKI_LIB_ENABLE_OPUS
#include <chiaki/opusencoder.h>

#define MIC_RATE 48000
#define MIC_CHANNELS 2
#define MIC_FRAME 480 // 10 ms, what the console expects

static struct {
	ChiakiOpusEncoder enc;
	bool enc_ready;
	ChiakiSession *session;
	ma_device device;
	bool device_ready;
	bool connected; // chiaki_session_connect_microphone done
	volatile bool enabled;
	int16_t buf[MIC_FRAME * MIC_CHANNELS];
	size_t fill; // frames
} g_mic;

static void mic_callback(ma_device *device, void *output, const void *input, ma_uint32 frame_count)
{
	(void)device; (void)output;
	if(!g_mic.enabled || !input)
		return;
	const int16_t *in = input;
	while(frame_count)
	{
		size_t n = MIC_FRAME - g_mic.fill;
		if(n > frame_count)
			n = frame_count;
		memcpy(g_mic.buf + g_mic.fill * MIC_CHANNELS, in, n * MIC_CHANNELS * sizeof(int16_t));
		g_mic.fill += n;
		in += n * MIC_CHANNELS;
		frame_count -= (ma_uint32)n;
		if(g_mic.fill == MIC_FRAME)
		{
			chiaki_opus_encoder_frame(g_mic.buf, &g_mic.enc);
			g_mic.fill = 0;
		}
	}
}

void pb_mic_attach(ChiakiSession *session)
{
	memset(&g_mic, 0, sizeof(g_mic));
	g_mic.session = session;
	chiaki_opus_encoder_init(&g_mic.enc, &pb_log);
	g_mic.enc_ready = true;
	ChiakiAudioHeader h;
	chiaki_audio_header_set(&h, MIC_CHANNELS, 16, MIC_RATE, MIC_FRAME);
	chiaki_opus_encoder_header(&h, &g_mic.enc, session);
}

void pb_mic_detach(void)
{
	g_mic.enabled = false;
	if(g_mic.device_ready)
		ma_device_uninit(&g_mic.device);
	if(g_mic.enc_ready)
		chiaki_opus_encoder_fini(&g_mic.enc);
	memset(&g_mic, 0, sizeof(g_mic));
}

int32_t pb_mic_enable(bool on)
{
	if(!g_mic.session)
		return CHIAKI_ERR_UNINITIALIZED;
	if(on && !g_mic.device_ready)
	{
		ma_device_config cfg = ma_device_config_init(ma_device_type_capture);
		cfg.capture.format = ma_format_s16;
		cfg.capture.channels = MIC_CHANNELS;
		cfg.sampleRate = MIC_RATE;
		cfg.dataCallback = mic_callback;
		cfg.performanceProfile = ma_performance_profile_low_latency;
		cfg.periodSizeInMilliseconds = 10;
#ifdef __ANDROID__
		cfg.aaudio.inputPreset = ma_aaudio_input_preset_voice_communication;
#endif
		if(ma_device_init(audio_context(), &cfg, &g_mic.device) != MA_SUCCESS)
		{
			CHIAKI_LOGE(&pb_log, "Failed to open the microphone");
			return CHIAKI_ERR_UNKNOWN;
		}
		g_mic.device_ready = true;
		if(ma_device_start(&g_mic.device) != MA_SUCCESS)
		{
			CHIAKI_LOGE(&pb_log, "Failed to start the microphone");
			ma_device_uninit(&g_mic.device);
			g_mic.device_ready = false;
			return CHIAKI_ERR_UNKNOWN;
		}
	}
	if(on && !g_mic.connected)
	{
		ChiakiErrorCode err = chiaki_session_connect_microphone(g_mic.session);
		if(err != CHIAKI_ERR_SUCCESS)
			return err;
		g_mic.connected = true;
	}
	g_mic.fill = 0;
	g_mic.enabled = on;
	if(g_mic.connected)
		chiaki_session_toggle_microphone(g_mic.session, !on);
	if(!on && g_mic.device_ready)
		ma_device_stop(&g_mic.device);
	else if(on && g_mic.device_ready)
		ma_device_start(&g_mic.device);
	CHIAKI_LOGI(&pb_log, "Microphone %s", on ? "on" : "off");
	return CHIAKI_ERR_SUCCESS;
}
#else
void pb_mic_attach(ChiakiSession *session) { (void)session; }
void pb_mic_detach(void) {}
int32_t pb_mic_enable(bool on) { (void)on; return CHIAKI_ERR_UNKNOWN; }
#endif
