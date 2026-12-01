// SPDX-License-Identifier: AGPL-3.0-only
package com.playbridge.playbridge_core

import android.app.Activity
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/**
 * Android side of PulseStream: video surface (Flutter SurfaceProducer fed by
 * MediaCodec in native code), screen wake lock, controller rumble.
 * Protocol / session control goes through dart:ffi.
 */
class PlaybridgeCorePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {
    private lateinit var channel: MethodChannel
    private lateinit var textures: TextureRegistry
    private lateinit var context: Context
    private var activity: Activity? = null
    private var producer: TextureRegistry.SurfaceProducer? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        textures = binding.textureRegistry
        channel = MethodChannel(binding.binaryMessenger, "playbridge_core")
        channel.setMethodCallHandler(this)
        PlaybridgeNative // loads libplaybridge_core.so early
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        disposeVideo()
        channel.setMethodCallHandler(null)
    }

    private fun disposeVideo() {
        PlaybridgeNative.setSurface(null)
        producer?.release()
        producer = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "createVideoTexture" -> {
                disposeVideo()
                val width = call.argument<Int>("width") ?: 1920
                val height = call.argument<Int>("height") ?: 1080
                val p = textures.createSurfaceProducer()
                p.setSize(width, height)
                p.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                    override fun onSurfaceAvailable() {
                        PlaybridgeNative.setSurface(p.surface)
                    }

                    override fun onSurfaceCleanup() {
                        PlaybridgeNative.setSurface(null)
                    }
                })
                producer = p
                PlaybridgeNative.setSurface(p.surface)
                result.success(p.id())
            }
            "disposeVideoTexture" -> {
                disposeVideo()
                result.success(null)
            }
            "setKeepScreenOn" -> {
                val on = call.arguments as? Boolean ?: false
                activity?.window?.let {
                    if (on) it.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else it.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            }
            "setGamepadCapture" -> {
                val on = call.arguments as? Boolean ?: false
                PlaybridgeGamepad.captureEnabled = on
                if (!on) PlaybridgeGamepad.reset()
                result.success(null)
            }
            "setSwapConfirm" -> {
                PlaybridgeGamepad.swapConfirm = call.arguments as? Boolean ?: false
                result.success(null)
            }
            "connectedGamepads" -> result.success(PlaybridgeGamepad.connectedGamepads())
            "networkInfo" -> {
                val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                val caps = cm.getNetworkCapabilities(cm.activeNetwork)
                result.success(
                    mapOf(
                        "metered" to cm.isActiveNetworkMetered,
                        "cellular" to (caps?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true),
                        "wifi" to (caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ||
                            caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true),
                    ),
                )
            }
            "rumble" -> {
                val left = call.argument<Int>("left") ?: 0
                val right = call.argument<Int>("right") ?: 0
                PlaybridgeGamepad.rumble(context, left, right)
                result.success(null)
            }
            "setFullscreen" -> result.success(null) // handled by SystemChrome in Dart
            else -> result.notImplemented()
        }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }
}
