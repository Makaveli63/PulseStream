// SPDX-License-Identifier: AGPL-3.0-only
//
// JNI entry points used by the Kotlin side of the plugin
// (com.playbridge.playbridge_core.PlaybridgeNative).
// Gamepad input goes straight from Android's input pipeline to the
// native core without a round trip through Dart, to keep latency minimal.

#include "pb_internal.h"
#include "pb_android.h"

#include <jni.h>
#include <android/native_window_jni.h>

#define JNI_FN(name) Java_com_playbridge_playbridge_1core_PlaybridgeNative_##name

JNIEXPORT void JNICALL JNI_FN(setSurface)(JNIEnv *env, jclass clazz, jobject surface)
{
	(void)clazz;
	ANativeWindow *window = surface ? ANativeWindow_fromSurface(env, surface) : NULL;
	pb_android_set_window(window);
}

JNIEXPORT void JNICALL JNI_FN(setGamepadState)(JNIEnv *env, jclass clazz, jint buttons, jint l2, jint r2,
		jint lx, jint ly, jint rx, jint ry)
{
	(void)env;
	(void)clazz;
	pb_input_set_state(PB_INPUT_SOURCE_PLATFORM, (uint32_t)buttons, (uint8_t)l2, (uint8_t)r2,
			(int16_t)lx, (int16_t)ly, (int16_t)rx, (int16_t)ry);
}

JNIEXPORT void JNICALL JNI_FN(setMotion)(JNIEnv *env, jclass clazz, jfloat gx, jfloat gy, jfloat gz,
		jfloat ax, jfloat ay, jfloat az)
{
	(void)env;
	(void)clazz;
	pb_input_motion(gx, gy, gz, ax, ay, az);
}

JNIEXPORT void JNICALL JNI_FN(setPhoneMotion)(JNIEnv *env, jclass clazz, jfloat gx, jfloat gy, jfloat gz,
		jfloat ax, jfloat ay, jfloat az)
{
	(void)env;
	(void)clazz;
	pb_input_phone_motion(gx, gy, gz, ax, ay, az);
}

/* No SDL on Android: rumble is forwarded to Dart (session event) and
 * played with the Vibrator / InputDevice vibrator from Kotlin. */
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
