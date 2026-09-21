package ai.usefulapps.smartvoicechat

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager

class VoiceService : Service() {
    private val owner get() = application as VoiceApplication
    private val handler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var running = false
    private val renew = object : Runnable {
        override fun run() {
            if (!running) return
            wakeLock?.acquire(10 * 60 * 1000L)
            handler.postDelayed(this, 5 * 60 * 1000L)
        }
    }

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Voice conversations", NotificationManager.IMPORTANCE_LOW)
                    .apply { description = "Controls for a user-started background conversation" },
            )
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            owner.host?.emit("stop")
            // A broken Dart runtime must not leave capture alive after Stop.
            handler.postDelayed({
                if (owner.host?.active == true) owner.emergencyStop()
                stopSelf()
            }, 15000)
            return START_NOT_STICKY
        }
        if (owner.host == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == REFRESH) {
            if (running) getSystemService(NotificationManager::class.java)
                .notify(NOTIFICATION, notification())
            return START_NOT_STICKY
        }
        if (intent?.action != START || owner.host?.canStartService != true) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                startForeground(
                    NOTIFICATION,
                    notification(),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                )
            } else {
                startForeground(NOTIFICATION, notification())
            }
            running = true
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = power.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK, "SmartVoiceChat:Conversation",
            ).apply { setReferenceCounted(false) }
            renew.run()
            owner.host?.serviceStarted()
        } catch (error: SecurityException) {
            owner.host?.startFailed()
            stopSelf()
        } catch (error: IllegalStateException) {
            owner.host?.startFailed()
            stopSelf()
        }
        return START_NOT_STICKY
    }

    @Suppress("DEPRECATION")
    private fun notification(): Notification {
        val host = owner.host
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, VoiceService::class.java).setAction(STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL)
        } else {
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_voice_status)
            .setContentTitle("SmartVoiceChat")
            .setContentText(
                when {
                    host?.muted == true -> "Microphone muted; conversation still active"
                    host?.connected == true -> "Voice conversation active"
                    else -> "Connecting voice conversation"
                },
            )
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .addAction(Notification.Action.Builder(
                android.R.drawable.ic_menu_close_clear_cancel, "Stop", stop,
            ).build())
            .build()
    }

    override fun onDestroy() {
        running = false
        handler.removeCallbacksAndMessages(null)
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        owner.host?.serviceStopped()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    companion object {
        const val START = "ai.usefulapps.smartvoicechat.START"
        private const val CHANNEL = "active_voice"
        private const val NOTIFICATION = 5371
        private const val STOP = "ai.usefulapps.smartvoicechat.STOP"
        private const val REFRESH = "ai.usefulapps.smartvoicechat.REFRESH"

        fun notificationsAvailable(context: Context): Boolean {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (!manager.areNotificationsEnabled()) return false
            return Build.VERSION.SDK_INT < 26 ||
                manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
        }

        fun refresh(context: Context) {
            val owner = context.applicationContext as VoiceApplication
            if (owner.host?.active == true) {
                context.startService(Intent(context, VoiceService::class.java).setAction(REFRESH))
            }
        }
    }
}
