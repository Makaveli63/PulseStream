// SPDX-License-Identifier: AGPL-3.0-only
package com.playbridge.playbridge_core

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.PixelCopy
import android.view.Surface
import java.io.File
import java.io.FileOutputStream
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
class PlaybridgeCorePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware,
    io.flutter.plugin.common.PluginRegistry.RequestPermissionsResultListener {
    private lateinit var channel: MethodChannel
    private lateinit var textures: TextureRegistry
    private lateinit var context: Context
    private var activity: Activity? = null
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var micResult: MethodChannel.Result? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        textures = binding.textureRegistry
        channel = MethodChannel(binding.binaryMessenger, "playbridge_core")
        channel.setMethodCallHandler(this)
        PlaybridgeNative // loads libplaybridge_core.so early
        PlaybridgeKeepAlive.onQuit = {
            Handler(Looper.getMainLooper()).post { channel.invokeMethod("keepAliveQuit", null) }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        setGyro(false)
        disposeVideo()
        PlaybridgeKeepAlive.onQuit = null
        PlaybridgeKeepAlive.stop(context)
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
            "setGyroSensor" -> {
                setGyro(call.arguments as? Boolean ?: false)
                result.success(null)
            }
            "screenshot" -> screenshot(result)
            "setSwapConfirm" -> {
                PlaybridgeGamepad.swapConfirm = call.arguments as? Boolean ?: false
                result.success(null)
            }
            "requestMicrophone" -> {
                val act = activity
                if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                    result.success(true)
                } else if (act == null) {
                    result.success(false)
                } else {
                    micResult?.success(false)
                    micResult = result
                    act.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), MIC_REQUEST)
                }
            }
            "connectedGamepads" -> result.success(PlaybridgeGamepad.connectedGamepads())
            "setAppIcon" -> {
                // One launcher alias per icon (IconLight / IconDark; IconSunset is kept
                // with the light icon so phones that had it enabled keep a launcher entry):
                // enable the chosen one, disable the others.
                val variant = (call.arguments as? String) ?: "light"
                val wanted = "Icon" + variant.replaceFirstChar { it.uppercase() }
                try {
                    val pm = context.packageManager
                    val flags = PackageManager.GET_ACTIVITIES or PackageManager.MATCH_DISABLED_COMPONENTS
                    val info = pm.getPackageInfo(context.packageName, flags)
                    val aliases = info.activities?.map { it.name }?.filter { it.substringAfterLast('.').startsWith("Icon") } ?: emptyList()
                    if (aliases.none { it.endsWith(".$wanted") }) {
                        result.success(false)
                    } else {
                        for (name in aliases) {
                            val on = name.endsWith(".$wanted")
                            pm.setComponentEnabledSetting(
                                android.content.ComponentName(context.packageName, name),
                                if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                PackageManager.DONT_KILL_APP,
                            )
                        }
                        result.success(true)
                    }
                } catch (e: Exception) {
                    result.error("icon", e.message, null)
                }
            }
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
                val phone = call.argument<Boolean>("phone") ?: false
                PlaybridgeGamepad.rumble(context, left, right, phone)
                result.success(null)
            }
            "keepAlive" -> {
                // {on, title, until}: until = 0 on screen, > 0 countdown end (ms)
                val on = call.argument<Boolean>("on") ?: false
                if (on) {
                    PlaybridgeKeepAlive.show(context, call.argument<String>("title") ?: "PulseStream",
                        (call.argument<Number>("until") ?: 0).toLong())
                } else {
                    PlaybridgeKeepAlive.stop(context)
                }
                result.success(null)
            }
            "requestNotifications" -> {
                val act = activity
                if (Build.VERSION.SDK_INT >= 33 && act != null &&
                    context.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
                    act.requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), NOTIF_REQUEST)
                }
                result.success(null)
            }
            "installApk" -> {
                val path = call.arguments as? String ?: ""
                result.success(PlaybridgeUpdater.install(context, activity, path) { status ->
                    Handler(Looper.getMainLooper()).post { channel.invokeMethod("installStatus", status) }
                })
            }
            "setFullscreen" -> result.success(null) // handled by SystemChrome in Dart
            else -> result.notImplemented()
        }
    }

    /** Stick moves delivered at once instead of batched with the display
     *  frame (Android 11+, idea from chiaki-jv): lower controller latency. */
    private fun unbufferedSticks(act: Activity) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                act.window.decorView.requestUnbufferedDispatch(android.view.InputDevice.SOURCE_CLASS_JOYSTICK)
            } catch (_: Exception) {}
        }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        unbufferedSticks(binding.activity)
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        unbufferedSticks(binding.activity)
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivity() {
        activity = null
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != MIC_REQUEST) return false
        micResult?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        micResult = null
        return true
    }

    // ------------------------------------------------------- gyroscope aiming

    private var gyroListener: SensorEventListener? = null
    private val accel = floatArrayOf(0f, 9.81f, 0f)

    /** Device axes -> screen axes for the current display rotation. */
    private fun toScreen(v: FloatArray, rotation: Int): Triple<Float, Float, Float> = when (rotation) {
        Surface.ROTATION_90 -> Triple(-v[1], v[0], v[2])
        Surface.ROTATION_270 -> Triple(v[1], -v[0], v[2])
        Surface.ROTATION_180 -> Triple(-v[0], -v[1], v[2])
        else -> Triple(v[0], v[1], v[2])
    }

    private fun setGyro(on: Boolean) {
        val sm = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        gyroListener?.let { sm.unregisterListener(it) }
        gyroListener = null
        if (!on) return
        val gyro = sm.getDefaultSensor(Sensor.TYPE_GYROSCOPE) ?: return
        val l = object : SensorEventListener {
            override fun onSensorChanged(e: SensorEvent) {
                if (e.sensor.type == Sensor.TYPE_ACCELEROMETER) {
                    accel[0] = e.values[0]; accel[1] = e.values[1]; accel[2] = e.values[2]
                    return
                }
                @Suppress("DEPRECATION")
                val rotation = activity?.windowManager?.defaultDisplay?.rotation ?: Surface.ROTATION_90
                val g = toScreen(e.values, rotation)
                val a = toScreen(accel, rotation)
                val k = 1f / SensorManager.GRAVITY_EARTH
                PlaybridgeNative.setPhoneMotion(g.first, g.second, g.third, a.first * k, a.second * k, a.third * k)
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }
        sm.registerListener(l, gyro, SensorManager.SENSOR_DELAY_GAME)
        sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.let { sm.registerListener(l, it, SensorManager.SENSOR_DELAY_GAME) }
        gyroListener = l
    }

    // ------------------------------------------------------------ screenshot

    private fun screenshot(result: MethodChannel.Result) {
        val act = activity
        if (act == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success(null)
            return
        }
        val view = act.window.decorView
        if (view.width <= 0 || view.height <= 0) {
            result.success(null)
            return
        }
        val bmp = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        PixelCopy.request(act.window, bmp, { code ->
            if (code != PixelCopy.SUCCESS) {
                result.success(null)
                return@request
            }
            Thread {
                val name = "PulseStream_${System.currentTimeMillis()}.jpg"
                val saved = try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        val values = ContentValues().apply {
                            put(MediaStore.Images.Media.DISPLAY_NAME, name)
                            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/PulseStream")
                        }
                        val uri = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                        uri?.let { u ->
                            context.contentResolver.openOutputStream(u)?.use { bmp.compress(Bitmap.CompressFormat.JPEG, 95, it) }
                            "Galerie › Pictures/PulseStream"
                        }
                    } else {
                        val dir = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "PulseStream")
                        dir.mkdirs()
                        val f = File(dir, name)
                        FileOutputStream(f).use { bmp.compress(Bitmap.CompressFormat.JPEG, 95, it) }
                        f.absolutePath
                    }
                } catch (e: Exception) {
                    null
                }
                Handler(Looper.getMainLooper()).post { result.success(saved) }
            }.start()
        }, Handler(Looper.getMainLooper()))
    }

    private companion object {
        const val MIC_REQUEST = 0x5053
        const val NOTIF_REQUEST = 0x5054
    }
}
