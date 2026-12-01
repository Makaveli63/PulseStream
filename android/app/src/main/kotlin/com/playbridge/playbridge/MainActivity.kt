// SPDX-License-Identifier: AGPL-3.0-only
package com.playbridge.playbridge

import android.view.KeyEvent
import android.view.MotionEvent
import com.playbridge.playbridge_core.PlaybridgeGamepad
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    // While a stream is running, physical controller events go straight to
    // the native core (lowest latency). Otherwise Flutter receives them so the
    // UI can be navigated with the controller (D-pad + ✕).
    override fun dispatchKeyEvent(event: KeyEvent): Boolean =
        PlaybridgeGamepad.handleKeyEvent(event) || super.dispatchKeyEvent(event)

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean =
        PlaybridgeGamepad.handleMotionEvent(event) || super.dispatchGenericMotionEvent(event)
}
