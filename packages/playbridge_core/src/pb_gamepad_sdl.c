// SPDX-License-Identifier: AGPL-3.0-only
//
// Desktop game controllers through SDL2: DualSense / DualShock 4 / Xbox /
// Switch Pro / generic pads, with rumble, gyro and DualSense touchpad.

#include "pb_internal.h"

#include <chiaki/controller.h>
#include <chiaki/thread.h>

#include <stdlib.h>
#include <string.h>

#ifdef PB_HAVE_SDL

#include <SDL.h>

#define MAX_PADS 8
#define MAX_FINGERS 2

typedef struct {
	SDL_GameController *pad;
	SDL_JoystickID id;
	int32_t touch_ids[MAX_FINGERS];
} PBPad;

static ChiakiThread g_thread;
static volatile bool g_running = false;
static PBPad g_pads[MAX_PADS];
static volatile uint32_t g_rumble = 0; // left << 8 | right
static volatile bool g_rumble_dirty = false;
// DualSense adaptive triggers: [0] = effect type, [1..10] = parameters,
// right trigger first (same order as the DualSense output report).
static ChiakiMutex g_trig_mutex;
static bool g_trig_mutex_ok = false;
static uint8_t g_trig_right[11], g_trig_left[11];
static volatile bool g_trig_dirty = false;

static void send_trigger_effects(void)
{
#if SDL_VERSION_ATLEAST(2, 0, 16)
	// Layout of SDL's DS5EffectsState_t (SDL_hidapi_ps5.c)
	uint8_t fx[47];
	memset(fx, 0, sizeof(fx));
	fx[0] = 0x04 | 0x08; // enable right + left trigger effects
	chiaki_mutex_lock(&g_trig_mutex);
	g_trig_dirty = false;
	memcpy(fx + 10, g_trig_right, 11);
	memcpy(fx + 21, g_trig_left, 11);
	chiaki_mutex_unlock(&g_trig_mutex);
	for(int i = 0; i < MAX_PADS; i++)
		if(g_pads[i].pad && SDL_GameControllerGetType(g_pads[i].pad) == SDL_CONTROLLER_TYPE_PS5)
			SDL_GameControllerSendEffect(g_pads[i].pad, fx, sizeof(fx));
#else
	g_trig_dirty = false;
#endif
}

static void emit_gamepad(bool connected, SDL_JoystickID id, const char *name)
{
	PBJson j;
	pbj_init(&j);
	pbj_begin_obj(&j);
	pbj_str(&j, "type", "gamepad");
	pbj_bool(&j, "connected", connected);
	pbj_int(&j, "id", id);
	pbj_str(&j, "name", name ? name : "Manette");
	pbj_end_obj(&j);
	pb_emit(PB_EVENT_SESSION, pbj_finish(&j));
}

static void pad_open(int device_index)
{
	if(!SDL_IsGameController(device_index))
		return;
	for(int i = 0; i < MAX_PADS; i++)
	{
		if(g_pads[i].pad)
			continue;
		SDL_GameController *pad = SDL_GameControllerOpen(device_index);
		if(!pad)
			return;
		g_pads[i].pad = pad;
		g_pads[i].id = SDL_JoystickInstanceID(SDL_GameControllerGetJoystick(pad));
		for(int f = 0; f < MAX_FINGERS; f++)
			g_pads[i].touch_ids[f] = -1;
#if SDL_VERSION_ATLEAST(2, 0, 14)
		if(SDL_GameControllerHasSensor(pad, SDL_SENSOR_GYRO))
			SDL_GameControllerSetSensorEnabled(pad, SDL_SENSOR_GYRO, SDL_TRUE);
		if(SDL_GameControllerHasSensor(pad, SDL_SENSOR_ACCEL))
			SDL_GameControllerSetSensorEnabled(pad, SDL_SENSOR_ACCEL, SDL_TRUE);
#endif
		CHIAKI_LOGI(&pb_log, "Controller connected: %s", SDL_GameControllerName(pad));
		emit_gamepad(true, g_pads[i].id, SDL_GameControllerName(pad));
		return;
	}
}

static void pad_close(SDL_JoystickID id)
{
	for(int i = 0; i < MAX_PADS; i++)
	{
		if(g_pads[i].pad && g_pads[i].id == id)
		{
			CHIAKI_LOGI(&pb_log, "Controller disconnected: %s", SDL_GameControllerName(g_pads[i].pad));
			emit_gamepad(false, id, SDL_GameControllerName(g_pads[i].pad));
			SDL_GameControllerClose(g_pads[i].pad);
			memset(&g_pads[i], 0, sizeof(g_pads[i]));
		}
	}
}

static PBPad *pad_by_id(SDL_JoystickID id)
{
	for(int i = 0; i < MAX_PADS; i++)
		if(g_pads[i].pad && g_pads[i].id == id)
			return &g_pads[i];
	return NULL;
}

static void push_state(void)
{
	static const struct { SDL_GameControllerButton sdl; uint32_t chiaki; } map[] = {
		{ SDL_CONTROLLER_BUTTON_A, CHIAKI_CONTROLLER_BUTTON_CROSS },
		{ SDL_CONTROLLER_BUTTON_B, CHIAKI_CONTROLLER_BUTTON_MOON },
		{ SDL_CONTROLLER_BUTTON_X, CHIAKI_CONTROLLER_BUTTON_BOX },
		{ SDL_CONTROLLER_BUTTON_Y, CHIAKI_CONTROLLER_BUTTON_PYRAMID },
		{ SDL_CONTROLLER_BUTTON_DPAD_LEFT, CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT },
		{ SDL_CONTROLLER_BUTTON_DPAD_RIGHT, CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT },
		{ SDL_CONTROLLER_BUTTON_DPAD_UP, CHIAKI_CONTROLLER_BUTTON_DPAD_UP },
		{ SDL_CONTROLLER_BUTTON_DPAD_DOWN, CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN },
		{ SDL_CONTROLLER_BUTTON_LEFTSHOULDER, CHIAKI_CONTROLLER_BUTTON_L1 },
		{ SDL_CONTROLLER_BUTTON_RIGHTSHOULDER, CHIAKI_CONTROLLER_BUTTON_R1 },
		{ SDL_CONTROLLER_BUTTON_LEFTSTICK, CHIAKI_CONTROLLER_BUTTON_L3 },
		{ SDL_CONTROLLER_BUTTON_RIGHTSTICK, CHIAKI_CONTROLLER_BUTTON_R3 },
		{ SDL_CONTROLLER_BUTTON_START, CHIAKI_CONTROLLER_BUTTON_OPTIONS },
		{ SDL_CONTROLLER_BUTTON_BACK, CHIAKI_CONTROLLER_BUTTON_SHARE },
		{ SDL_CONTROLLER_BUTTON_GUIDE, CHIAKI_CONTROLLER_BUTTON_PS },
#if SDL_VERSION_ATLEAST(2, 0, 14)
		{ SDL_CONTROLLER_BUTTON_TOUCHPAD, CHIAKI_CONTROLLER_BUTTON_TOUCHPAD },
		{ SDL_CONTROLLER_BUTTON_MISC1, CHIAKI_CONTROLLER_BUTTON_SHARE },
#endif
	};
	uint32_t buttons = 0;
	int l2 = 0, r2 = 0;
	int lx = 0, ly = 0, rx = 0, ry = 0;
#define MAXABS(a, b) (abs(a) > abs(b) ? (a) : (b))
	for(int i = 0; i < MAX_PADS; i++)
	{
		SDL_GameController *p = g_pads[i].pad;
		if(!p)
			continue;
		for(size_t b = 0; b < sizeof(map) / sizeof(map[0]); b++)
			if(SDL_GameControllerGetButton(p, map[b].sdl))
				buttons |= map[b].chiaki;
		int tl = SDL_GameControllerGetAxis(p, SDL_CONTROLLER_AXIS_TRIGGERLEFT) >> 7;
		int tr = SDL_GameControllerGetAxis(p, SDL_CONTROLLER_AXIS_TRIGGERRIGHT) >> 7;
		l2 = tl > l2 ? tl : l2;
		r2 = tr > r2 ? tr : r2;
		lx = MAXABS(lx, SDL_GameControllerGetAxis(p, SDL_CONTROLLER_AXIS_LEFTX));
		ly = MAXABS(ly, SDL_GameControllerGetAxis(p, SDL_CONTROLLER_AXIS_LEFTY));
		rx = MAXABS(rx, SDL_GameControllerGetAxis(p, SDL_CONTROLLER_AXIS_RIGHTX));
		ry = MAXABS(ry, SDL_GameControllerGetAxis(p, SDL_CONTROLLER_AXIS_RIGHTY));
	}
#undef MAXABS
	if(l2)
		buttons |= CHIAKI_CONTROLLER_ANALOG_BUTTON_L2;
	if(r2)
		buttons |= CHIAKI_CONTROLLER_ANALOG_BUTTON_R2;
	pb_input_set_state(PB_INPUT_SOURCE_SDL, buttons, (uint8_t)(l2 > 255 ? 255 : l2), (uint8_t)(r2 > 255 ? 255 : r2),
			(int16_t)lx, (int16_t)ly, (int16_t)rx, (int16_t)ry);
}

static void *thread_func(void *user)
{
	(void)user;
	SDL_SetHint(SDL_HINT_JOYSTICK_THREAD, "1");
	SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1");
#ifdef SDL_HINT_JOYSTICK_HIDAPI_PS4_RUMBLE
	SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_PS4_RUMBLE, "1");
#endif
#ifdef SDL_HINT_JOYSTICK_HIDAPI_PS5_RUMBLE
	SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_PS5_RUMBLE, "1");
#endif
	if(SDL_Init(SDL_INIT_GAMECONTROLLER | SDL_INIT_HAPTIC | SDL_INIT_EVENTS) < 0)
	{
		CHIAKI_LOGE(&pb_log, "SDL_Init failed: %s", SDL_GetError());
		return NULL;
	}
	SDL_GameControllerEventState(SDL_ENABLE);
	for(int i = 0; i < SDL_NumJoysticks(); i++)
		pad_open(i);

	float gyro[3] = { 0 }, accel[3] = { 0, 1.0f, 0 };
	while(g_running)
	{
		SDL_Event e;
		bool changed = false;
		if(SDL_WaitEventTimeout(&e, 8))
		{
			do
			{
				switch(e.type)
				{
					case SDL_CONTROLLERDEVICEADDED:
						pad_open(e.cdevice.which);
						changed = true;
						break;
					case SDL_CONTROLLERDEVICEREMOVED:
						pad_close(e.cdevice.which);
						changed = true;
						break;
					case SDL_CONTROLLERAXISMOTION:
					case SDL_CONTROLLERBUTTONDOWN:
					case SDL_CONTROLLERBUTTONUP:
						changed = true;
						break;
#if SDL_VERSION_ATLEAST(2, 0, 14)
					case SDL_CONTROLLERSENSORUPDATE:
						if(e.csensor.sensor == SDL_SENSOR_GYRO)
							memcpy(gyro, e.csensor.data, sizeof(gyro));
						else if(e.csensor.sensor == SDL_SENSOR_ACCEL)
						{
							for(int k = 0; k < 3; k++)
								accel[k] = e.csensor.data[k] / SDL_STANDARD_GRAVITY;
						}
						pb_input_motion(gyro[0], gyro[1], gyro[2], accel[0], accel[1], accel[2]);
						break;
					case SDL_CONTROLLERTOUCHPADDOWN:
					case SDL_CONTROLLERTOUCHPADMOTION:
					case SDL_CONTROLLERTOUCHPADUP:
					{
						PBPad *pad = pad_by_id(e.ctouchpad.which);
						int f = e.ctouchpad.finger;
						if(!pad || f < 0 || f >= MAX_FINGERS)
							break;
						uint16_t x = (uint16_t)(e.ctouchpad.x * 1919.0f);
						uint16_t y = (uint16_t)(e.ctouchpad.y * 1079.0f);
						if(e.type == SDL_CONTROLLERTOUCHPADDOWN)
							pad->touch_ids[f] = pb_input_touch(0, -1, x, y);
						else if(e.type == SDL_CONTROLLERTOUCHPADMOTION)
							pb_input_touch(1, pad->touch_ids[f], x, y);
						else
							pad->touch_ids[f] = pb_input_touch(2, pad->touch_ids[f], x, y);
						break;
					}
#endif
					default:
						break;
				}
			} while(SDL_PollEvent(&e));
		}
		if(changed)
			push_state();
		if(g_trig_dirty && g_trig_mutex_ok)
			send_trigger_effects();
		if(g_rumble_dirty)
		{
			g_rumble_dirty = false;
			uint32_t r = g_rumble;
			uint16_t low = (uint16_t)(((r >> 8) & 0xff) * 257);
			uint16_t high = (uint16_t)((r & 0xff) * 257);
			for(int i = 0; i < MAX_PADS; i++)
				if(g_pads[i].pad)
					SDL_GameControllerRumble(g_pads[i].pad, low, high, 5000);
		}
	}

	for(int i = 0; i < MAX_PADS; i++)
	{
		if(g_pads[i].pad)
			SDL_GameControllerClose(g_pads[i].pad);
		memset(&g_pads[i], 0, sizeof(g_pads[i]));
	}
	SDL_QuitSubSystem(SDL_INIT_GAMECONTROLLER | SDL_INIT_HAPTIC | SDL_INIT_EVENTS);
	return NULL;
}

void pb_gamepad_init(void)
{
	if(g_running)
		return;
	if(!g_trig_mutex_ok)
		g_trig_mutex_ok = chiaki_mutex_init(&g_trig_mutex, false) == CHIAKI_ERR_SUCCESS;
	g_running = true;
	if(chiaki_thread_create(&g_thread, thread_func, NULL) != CHIAKI_ERR_SUCCESS)
	{
		g_running = false;
		return;
	}
	chiaki_thread_set_name(&g_thread, "PB Gamepads");
}

void pb_gamepad_shutdown(void)
{
	if(!g_running)
		return;
	g_running = false;
	chiaki_thread_join(&g_thread, NULL);
}

void pb_gamepad_rumble(uint8_t left, uint8_t right)
{
	g_rumble = ((uint32_t)left << 8) | right;
	g_rumble_dirty = true;
}

void pb_gamepad_trigger_effects(uint8_t type_left, const uint8_t left[10], uint8_t type_right, const uint8_t right[10])
{
	if(!g_trig_mutex_ok)
		return;
	chiaki_mutex_lock(&g_trig_mutex);
	g_trig_left[0] = type_left;
	memcpy(g_trig_left + 1, left, 10);
	g_trig_right[0] = type_right;
	memcpy(g_trig_right + 1, right, 10);
	g_trig_dirty = true;
	chiaki_mutex_unlock(&g_trig_mutex);
}

#elif !defined(__ANDROID__)

void pb_gamepad_init(void) {}
void pb_gamepad_shutdown(void) {}
void pb_gamepad_rumble(uint8_t left, uint8_t right)
{
	(void)left;
	(void)right;
}
void pb_gamepad_trigger_effects(uint8_t type_left, const uint8_t left[10], uint8_t type_right, const uint8_t right[10])
{
	(void)type_left; (void)left; (void)type_right; (void)right;
}

#endif
