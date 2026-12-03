// SPDX-License-Identifier: AGPL-3.0-only
package com.playbridge.playbridge_core

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File

/**
 * In-app update of the APK (like PXPlay): the downloaded file is handed to
 * Android's PackageInstaller, which asks the user to confirm. Android
 * itself checks that the new APK has the same signature and a higher
 * version before installing it.
 */
object PlaybridgeUpdater {
    private const val ACTION = "com.playbridge.playbridge_core.INSTALL_STATUS"

    /** "ok" (confirmation shown), "permission" (settings opened), or an error. */
    fun install(context: Context, activity: Activity?, path: String, onStatus: (String) -> Unit): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !context.packageManager.canRequestPackageInstalls()) {
            val i = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            (activity ?: context).startActivity(i)
            return "permission"
        }
        val file = File(path)
        if (!file.isFile) return "fichier introuvable"
        return try {
            val installer = context.packageManager.packageInstaller
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(context.packageName)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
            }
            val id = installer.createSession(params)
            installer.openSession(id).use { session ->
                session.openWrite("PulseStream.apk", 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out) }
                    session.fsync(out)
                }
                val receiver = object : BroadcastReceiver() {
                    override fun onReceive(c: Context, intent: Intent) {
                        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                                @Suppress("DEPRECATION")
                                val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                                confirm?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                if (confirm != null) (activity ?: c).startActivity(confirm)
                            }
                            PackageInstaller.STATUS_SUCCESS -> onStatus("ok")
                            else -> {
                                try { c.unregisterReceiver(this) } catch (_: Exception) {}
                                onStatus(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "échec")
                            }
                        }
                    }
                }
                val filter = IntentFilter(ACTION)
                if (Build.VERSION.SDK_INT >= 33) {
                    context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
                } else {
                    @Suppress("UnspecifiedRegisterReceiverFlag")
                    context.registerReceiver(receiver, filter)
                }
                var flags = PendingIntent.FLAG_UPDATE_CURRENT
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
                val pi = PendingIntent.getBroadcast(context, id, Intent(ACTION).setPackage(context.packageName), flags)
                session.commit(pi.intentSender)
            }
            "ok"
        } catch (e: Exception) {
            e.message ?: "échec"
        }
    }
}
