// SPDX-License-Identifier: AGPL-3.0-only
package com.playbridge.playbridge_core

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Physical game controllers on Android (DualSense, DualShock 4, Xbox,
 * Backbone, Razer Kishi, ...). The host Activity forwards its key and motion
 * events here; while a stream is running they are translated into the
 * PlayStation controller state and sent straight to the native core (JNI),
 * without going through Dart.
 */
object PlaybridgeGamepad {
    // Same bit values as ChiakiControllerButton
    private const val CROSS = 1 shl 0
    private const val MOON = 1 shl 1
    private const val BOX = 1 shl 2
    private const val PYRAMID = 1 shl 3
    private const val DPAD_LEFT = 1 shl 4
    private const val DPAD_RIGHT = 1 shl 5
    private const val DPAD_UP = 1 shl 6
    private const val DPAD_DOWN = 1 shl 7
    private const val L1 = 1 shl 8
    private const val R1 = 1 shl 9
    private const val L3 = 1 shl 10
    private const val R3 = 1 shl 11
    private const val OPTIONS = 1 shl 12
    private const val SHARE = 1 shl 13
    private const val TOUCHPAD = 1 shl 14
    private const val PS = 1 shl 15
    private const val ANALOG_L2 = 1 shl 16
    private const val ANALOG_R2 = 1 shl 17

    @Volatile var captureEnabled = false

    /** Swap Cross/Circle (Japanese layout or Nintendo style pads). */
    @Volatile var swapConfirm = false

    private var keyButtons = 0
    private var hatButtons = 0
    private var digitalL2 = false
    private var digitalR2 = false
    private var l2 = 0
    private var r2 = 0
    private var lx = 0
    private var ly = 0
    private var rx = 0
    private var ry = 0

    private fun isGamepad(source: Int): Boolean =
        (source and InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD ||
            (source and InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK ||
            (source and InputDevice.SOURCE_DPAD) == InputDevice.SOURCE_DPAD

    private fun buttonForKey(keyCode: Int): Int = when (keyCode) {
        KeyEvent.KEYCODE_BUTTON_A -> if (swapConfirm) MOON else CROSS
        KeyEvent.KEYCODE_BUTTON_B -> if (swapConfirm) CROSS else MOON
        KeyEvent.KEYCODE_BUTTON_X -> BOX
        KeyEvent.KEYCODE_BUTTON_Y -> PYRAMID
        KeyEvent.KEYCODE_DPAD_LEFT -> DPAD_LEFT
        KeyEvent.KEYCODE_DPAD_RIGHT -> DPAD_RIGHT
        KeyEvent.KEYCODE_DPAD_UP -> DPAD_UP
        KeyEvent.KEYCODE_DPAD_DOWN -> DPAD_DOWN
        KeyEvent.KEYCODE_BUTTON_L1 -> L1
        KeyEvent.KEYCODE_BUTTON_R1 -> R1
        KeyEvent.KEYCODE_BUTTON_THUMBL -> L3
        KeyEvent.KEYCODE_BUTTON_THUMBR -> R3
        KeyEvent.KEYCODE_BUTTON_START, KeyEvent.KEYCODE_MENU -> OPTIONS
        KeyEvent.KEYCODE_BUTTON_SELECT -> SHARE
        KeyEvent.KEYCODE_BUTTON_MODE -> PS
        KeyEvent.KEYCODE_BUTTON_1 -> TOUCHPAD
        else -> 0
    }

    /** @return true if the event was consumed. */
    fun handleKeyEvent(event: KeyEvent): Boolean {
        if (!captureEnabled || !isGamepad(event.source)) return false
        val down = event.action == KeyEvent.ACTION_DOWN
        if (event.action != KeyEvent.ACTION_DOWN && event.action != KeyEvent.ACTION_UP) return false
        when (event.keyCode) {
            KeyEvent.KEYCODE_BUTTON_L2 -> digitalL2 = down
            KeyEvent.KEYCODE_BUTTON_R2 -> digitalR2 = down
            KeyEvent.KEYCODE_BACK -> { // some pads report Circle/B as BACK
                keyButtons = if (down) keyButtons or MOON else keyButtons and MOON.inv()
            }
            else -> {
                val b = buttonForKey(event.keyCode)
                if (b == 0) return false
                keyButtons = if (down) keyButtons or b else keyButtons and b.inv()
            }
        }
        push()
        return true
    }

    private fun axis(event: MotionEvent, axis: Int): Float {
        val device = event.device ?: return event.getAxisValue(axis)
        val range = device.getMotionRange(axis, event.source) ?: return event.getAxisValue(axis)
        val v = event.getAxisValue(axis)
        return if (abs(v) <= range.flat) 0f else v
    }

    private fun stick(v: Float): Int = (v.coerceIn(-1f, 1f) * 32767f).roundToInt()
    private fun trigger(v: Float): Int = (v.coerceIn(0f, 1f) * 255f).roundToInt()

    fun handleMotionEvent(event: MotionEvent): Boolean {
        if (!captureEnabled) return false
        if ((event.source and InputDevice.SOURCE_JOYSTICK) != InputDevice.SOURCE_JOYSTICK) return false
        if (event.action != MotionEvent.ACTION_MOVE) return false

        lx = stick(axis(event, MotionEvent.AXIS_X))
        ly = stick(axis(event, MotionEvent.AXIS_Y))
        rx = stick(axis(event, MotionEvent.AXIS_Z))
        ry = stick(axis(event, MotionEvent.AXIS_RZ))
        val lt = maxOf(axis(event, MotionEvent.AXIS_LTRIGGER), axis(event, MotionEvent.AXIS_BRAKE))
        val rt = maxOf(axis(event, MotionEvent.AXIS_RTRIGGER), axis(event, MotionEvent.AXIS_GAS))
        l2 = trigger(lt)
        r2 = trigger(rt)

        val hatX = event.getAxisValue(MotionEvent.AXIS_HAT_X)
        val hatY = event.getAxisValue(MotionEvent.AXIS_HAT_Y)
        hatButtons = 0
        if (hatX < -0.5f) hatButtons = hatButtons or DPAD_LEFT
        if (hatX > 0.5f) hatButtons = hatButtons or DPAD_RIGHT
        if (hatY < -0.5f) hatButtons = hatButtons or DPAD_UP
        if (hatY > 0.5f) hatButtons = hatButtons or DPAD_DOWN
        push()
        return true
    }

    private fun push() {
        val l2v = if (digitalL2) 255 else l2
        val r2v = if (digitalR2) 255 else r2
        var buttons = keyButtons or hatButtons
        if (l2v > 0) buttons = buttons or ANALOG_L2
        if (r2v > 0) buttons = buttons or ANALOG_R2
        PlaybridgeNative.setGamepadState(buttons, l2v, r2v, lx, ly, rx, ry)
    }

    fun reset() {
        keyButtons = 0; hatButtons = 0; digitalL2 = false; digitalR2 = false
        l2 = 0; r2 = 0; lx = 0; ly = 0; rx = 0; ry = 0
        PlaybridgeNative.setGamepadState(0, 0, 0, 0, 0, 0, 0)
    }

    fun connectedGamepads(): List<String> =
        InputDevice.getDeviceIds().toList().mapNotNull { id ->
            val d = InputDevice.getDevice(id) ?: return@mapNotNull null
            // TV remotes also report DPAD: only list real game controllers
            val pad = (d.sources and InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD ||
                (d.sources and InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK
            if (!d.isVirtual && pad) d.name else null
        }

    private var phoneBuzzing = false

    /**
     * Forwards console rumble (and DualSense haptics converted to rumble) to
     * the controllers' vibration motors. With [phone] and no controller
     * motor available, the phone itself vibrates (touch controls).
     */
    @Suppress("DEPRECATION")
    fun rumble(context: Context, left: Int, right: Int, phone: Boolean = false) {
        val amplitude = maxOf(left, right).coerceIn(0, 255)
        var padVibrated = false
        for (id in InputDevice.getDeviceIds()) {
            val device = InputDevice.getDevice(id) ?: continue
            if (device.isVirtual || !isGamepad(device.sources)) continue
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val manager = device.vibratorManager
                val ids = manager.vibratorIds
                if (ids.isEmpty()) continue
                padVibrated = true
                ids.forEachIndexed { index, vid ->
                    val vib = manager.getVibrator(vid)
                    val amp = if (ids.size >= 2) (if (index == 0) left else right) else amplitude
                    if (amp <= 0) vib.cancel()
                    else vib.vibrate(VibrationEffect.createOneShot(5000, amp.coerceIn(1, 255)))
                }
            } else {
                val vib = device.vibrator
                if (!vib.hasVibrator()) continue
                padVibrated = true
                when {
                    amplitude <= 0 -> vib.cancel()
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.O ->
                        vib.vibrate(VibrationEffect.createOneShot(5000, amplitude.coerceIn(1, 255)))
                    else -> vib.vibrate(5000)
                }
            }
        }
        if (padVibrated || (!phone && !phoneBuzzing)) return
        val vib = phoneVibrator(context) ?: return
        if (amplitude <= 0 || !phone) {
            if (phoneBuzzing) vib.cancel()
            phoneBuzzing = false
            return
        }
        phoneBuzzing = true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // phones feel strong quickly: a softer curve than the gamepad one
            val amp = (amplitude * 0.75).roundToInt().coerceIn(1, 255)
            vib.vibrate(VibrationEffect.createOneShot(5000, amp))
        } else {
            vib.vibrate(5000)
        }
    }

    @Suppress("DEPRECATION")
    private fun phoneVibrator(context: Context): Vibrator? {
        val v = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
        return if (v?.hasVibrator() == true) v else null
    }
}
