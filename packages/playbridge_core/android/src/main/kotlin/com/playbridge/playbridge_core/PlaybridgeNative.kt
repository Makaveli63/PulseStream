// SPDX-License-Identifier: AGPL-3.0-only
package com.playbridge.playbridge_core

import android.view.Surface

/** JNI bridge into libplaybridge_core.so (see src/pb_jni.c). */
object PlaybridgeNative {
    init {
        System.loadLibrary("playbridge_core")
    }

    @JvmStatic external fun setSurface(surface: Surface?)

    @JvmStatic external fun setGamepadState(
        buttons: Int, l2: Int, r2: Int, lx: Int, ly: Int, rx: Int, ry: Int,
    )

    /** Phone sensors in screen axes (rad/s, g), for gyro aiming / motion. */
    @JvmStatic external fun setPhoneMotion(gx: Float, gy: Float, gz: Float, ax: Float, ay: Float, az: Float)

    @JvmStatic external fun setMotion(gx: Float, gy: Float, gz: Float, ax: Float, ay: Float, az: Float)
}
