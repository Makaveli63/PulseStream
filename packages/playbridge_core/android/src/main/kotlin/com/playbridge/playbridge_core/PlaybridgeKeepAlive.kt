// SPDX-License-Identifier: AGPL-3.0-only
package com.playbridge.playbridge_core

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps the Remote Play session alive while PulseStream is in the
 * background (like PXPlay): a foreground service started with the stream
 * (while the app is visible, as Android 12+ requires), whose notification
 * turns into a countdown when the app leaves the screen. Wi-Fi and CPU
 * locks are held only during that time.
 */
class PlaybridgeKeepAlive : Service() {
    private var cpu: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_QUIT) {
            onQuit?.invoke()
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra("title") ?: "PulseStream"
        val until = intent?.getLongExtra("until", 0L) ?: 0L
        val n = build(title, until)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(ID, n)
        }
        locks(until > 0)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        locks(false)
        super.onDestroy()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // app swiped away: end the session with it
        onQuit?.invoke()
        stopSelf()
    }

    private fun locks(on: Boolean) {
        if (on) {
            if (cpu == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                cpu = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "PulseStream:background").apply {
                    setReferenceCounted(false)
                    acquire(60 * 60 * 1000L)
                }
            }
            if (wifi == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                @Suppress("DEPRECATION")
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                           else WifiManager.WIFI_MODE_FULL_HIGH_PERF
                wifi = wm.createWifiLock(mode, "PulseStream:background").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
        } else {
            cpu?.let { if (it.isHeld) it.release() }
            cpu = null
            wifi?.let { if (it.isHeld) it.release() }
            wifi = null
        }
    }

    private fun build(title: String, until: Long): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Partie en cours", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Session Remote Play gardée en arrière-plan"
                    setShowBadge(false)
                },
            )
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val open = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
        }
        val openPi = open?.let { PendingIntent.getActivity(this, 0, it, flags) }
        val quitPi = PendingIntent.getService(this, 1, Intent(this, PlaybridgeKeepAlive::class.java).setAction(ACTION_QUIT), flags)

        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL)
                else Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        b.setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setContentIntent(openPi)
        @Suppress("DEPRECATION")
        b.addAction(Notification.Action.Builder(0, "Déconnecter", quitPi).build())
        if (until > 0) {
            b.setContentText("En arrière-plan · fermeture automatique à la fin du compte à rebours")
            b.setWhen(until).setShowWhen(true).setUsesChronometer(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) b.setChronometerCountDown(true)
        } else {
            b.setContentText("Partie en cours")
            b.setShowWhen(false)
        }
        return b.build()
    }

    companion object {
        private const val CHANNEL = "session"
        private const val ID = 0x5053
        private const val ACTION_QUIT = "com.playbridge.playbridge_core.QUIT"

        /** Set by the plugin: the notification's "Déconnecter" button. */
        var onQuit: (() -> Unit)? = null

        /** until = 0: session running on screen; > 0: countdown end (epoch ms). */
        fun show(context: Context, title: String, until: Long) {
            val i = Intent(context, PlaybridgeKeepAlive::class.java)
                .putExtra("title", title)
                .putExtra("until", until)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(i)
                else context.startService(i)
            } catch (_: Exception) {
                // not allowed right now (app already in the background)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, PlaybridgeKeepAlive::class.java))
        }
    }
}
