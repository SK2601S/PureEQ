package com.pureeq.pure_eq

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps SK EQ's process (and so the equalizer) alive after the app is
 * closed, with a quiet notification that can turn it off.
 */
class EqService : Service() {
    companion object {
        const val ACTION_STOP = "com.pureeq.skeq.STOP"
        private const val CHANNEL = "skeq_eq"
        private const val ID = 1
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            EqEngine.stop()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            EqEngine.notifyState()
            return START_NOT_STICKY
        }
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ID, notification)
        }
        // Restarted by Android after the process was killed: start again
        // with the saved curve.
        if (!EqEngine.isRunning && !EqEngine.start(this)) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
        EqEngine.notifyState()
        return START_STICKY
    }

    override fun onDestroy() {
        EqEngine.stop()
        EqEngine.notifyState()
        super.onDestroy()
    }

    private fun buildNotification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Equalizer", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Shown while SK EQ is changing the sound"
                setShowBadge(false)
            },
        )
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1,
            Intent(this, EqService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_eq)
            .setContentTitle("SK EQ is on")
            .setContentText("Shaping the sound of all apps")
            .setContentIntent(open)
            .setOngoing(true)
            .setShowWhen(false)
            .addAction(Notification.Action.Builder(null, "Turn off", stop).build())
            .build()
    }
}
