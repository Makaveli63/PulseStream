// SPDX-License-Identifier: AGPL-3.0-only
//
// Audio: Opus frames from the console -> libopus -> jitter buffer -> miniaudio
// (WASAPI on Windows, PulseAudio/ALSA on Linux, AAudio/OpenSL ES on Android).

#include "pb_internal.h"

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
	int32_t target_ms;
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
			g_audio.primed = false; // underrun: re-buffer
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
#if defined(__APPLE__) && TARGET_OS_IPHONE
	// iOS: play even with the silent switch on, mixed with nothing else.
	static ma_context ctx;
	static bool ctx_ready = false;
	if(!ctx_ready)
	{
		ma_context_config cc = ma_context_config_init();
		cc.coreaudio.sessionCategory = ma_ios_session_category_playback;
		cc.coreaudio.sessionCategoryOptions = 0;
		ctx_ready = ma_context_init(NULL, 0, &cc, &ctx) == MA_SUCCESS;
	}
	if(ma_device_init(ctx_ready ? &ctx : NULL, &cfg, &g_audio.device) != MA_SUCCESS)
#else
	if(ma_device_init(NULL, &cfg, &g_audio.device) != MA_SUCCESS)
#endif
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
	// Keep latency bounded: if we are far above target, drop the oldest audio.
	size_t max_fill = ms_to_samples(g_audio.target_ms * 3);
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
	g_audio.target_ms = buffer_ms < 20 ? 20 : (buffer_ms > 300 ? 300 : buffer_ms);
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
