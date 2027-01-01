package dev.solsynth.pet.personad

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import java.io.File

/**
 * Foreground service that owns the Go personad runtime so closing the Flutter
 * UI leaves the daemon attached to Persona.
 *
 * The service also starts the native Health Connect provider and registers it
 * with the daemon once the loopback UI listener is ready.
 */
class PersonadService : Service() {
    private var healthProvider: HealthConnectProvider? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        startForeground(NOTIFICATION_ID, buildNotification())

        val configDir = File(filesDir, "personad").apply { mkdirs() }
        val configPath = File(configDir, "config.json").absolutePath
        PersonadNative.start(configPath)

        // Native provider: loopback HTTP server that exposes Health Connect
        // tools to personad.
        val provider = HealthConnectProvider(applicationContext)
        try {
            provider.start()
            healthProvider = provider
        } catch (error: Exception) {
            android.util.Log.w("PersonadService", "health provider failed to start", error)
        }

        // Wait for the daemon's loopback listener (runtime.json) and register
        // the provider. gomobile's registerProvider call fetches /manifest.
        Thread {
            var runtime = PersonadNative.runtimeJson()
            var attempts = 0
            while (runtime == null && attempts < 50 && healthProvider != null) {
                Thread.sleep(200)
                runtime = PersonadNative.runtimeJson()
                attempts++
            }
            val active = healthProvider ?: return@Thread
            if (PersonadNative.registerProvider("health_connect", active.baseUrl, active.token)) {
                android.util.Log.i("PersonadService", "health provider registered")
            }
        }.start()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onDestroy() {
        healthProvider?.stop()
        healthProvider = null
        PersonadNative.unregisterProvider("health_connect")
        PersonadNative.stop()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Persona daemon",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Keeps Snya's local agent daemon connected"
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pending = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("Snya daemon")
            .setContentText("Personal agent is running on this device")
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentIntent(pending)
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "personad"
        private const val NOTIFICATION_ID = 4301
        private const val ACTION_STOP = "dev.solsynth.pet.personad.STOP"

        fun start(context: Context) {
            val intent = Intent(context, PersonadService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, PersonadService::class.java).apply {
                action = ACTION_STOP
            }
            context.startService(intent)
        }
    }
}
