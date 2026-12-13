package com.example.crowdhops

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps the app's process running while the app is not on screen, so the
 * mesh still receives messages (and can show a notification for them) and
 * the GPS keeps its one-second rate. It does no work of its own: Android
 * only needs a foreground service, with its permanent notification, to leave
 * the process alone. Started when the Bluetooth links start, stopped when
 * they stop or when the app is closed.
 */
class MeshKeepAliveService : Service() {
    companion object {
        private const val CHANNEL_ID = "crowdhops_mesh"
        private const val NOTIFICATION_ID = 4210

        fun start(ctx: Context) {
            try {
                // startService, not startForegroundService: the mesh starts
                // while the app is on screen, and a failed start must not
                // crash the app.
                ctx.startService(Intent(ctx, MeshKeepAliveService::class.java))
            } catch (_: Throwable) {}
        }

        fun stop(ctx: Context) {
            try {
                ctx.stopService(Intent(ctx, MeshKeepAliveService::class.java))
            } catch (_: Throwable) {}
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildNotification()
        // With location the GPS keeps running in the background; without the
        // permission Android refuses that type, so fall back to Bluetooth only.
        val attempts = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val bluetooth = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
                PackageManager.PERMISSION_GRANTED
            ) {
                listOf(bluetooth or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION, bluetooth)
            } else {
                listOf(bluetooth)
            }
        } else {
            listOf(0)
        }
        var started = false
        for (types in attempts) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(NOTIFICATION_ID, notification, types)
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                started = true
                break
            } catch (_: Throwable) {}
        }
        if (!started) stopSelf()
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    private fun buildNotification(): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "CrowdHops în fundal",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Arată că aplicația rămâne conectată la telefoanele din jur"
                setShowBadge(false)
            }
        )
        val open = packageManager.getLaunchIntentForPackage(packageName)
        val tap = if (open != null) {
            PendingIntent.getActivity(
                this, 0, open,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
        } else {
            null
        }
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("CrowdHops")
            .setContentText("Rămâne conectat la telefoanele din jur")
            .setOngoing(true)
            .setContentIntent(tap)
            .build()
    }
}
