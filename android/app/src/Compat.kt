package ir.dpb.gateway

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.telecom.TelecomManager

/**
 * The app is compiled against the API 23 stubs available in the build environment,
 * so the few newer platform calls are made through reflection. minSdk is 28.
 */
object Compat {
    const val FLAG_IMMUTABLE = 0x04000000
    const val FLAG_MUTABLE = 0x02000000
    private const val CHANNEL = "gateway"

    fun granted(c: Context, permission: String) =
        c.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    fun notification(c: Context, text: String): Notification {
        val channelClass = Class.forName("android.app.NotificationChannel")
        val channel = channelClass.getConstructor(String::class.java, CharSequence::class.java, Int::class.javaPrimitiveType)
            .newInstance(CHANNEL, "سرویس درگاه", 2 /* IMPORTANCE_LOW */)
        val manager = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        NotificationManager::class.java.getMethod("createNotificationChannel", channelClass).invoke(manager, channel)
        val builder = Notification.Builder(c)
        Notification.Builder::class.java.getMethod("setChannelId", String::class.java).invoke(builder, CHANNEL)
        val open = PendingIntent.getActivity(c, 0, Intent(c, MainActivity::class.java), FLAG_IMMUTABLE)
        return builder.setSmallIcon(R.drawable.ic_stat).setContentTitle("DualPhone Bridge")
            .setContentText(text).setContentIntent(open).setOngoing(true).build()
    }

    fun startForegroundService(c: Context, intent: Intent) {
        Context::class.java.getMethod("startForegroundService", Intent::class.java).invoke(c, intent)
    }

    fun stopForeground(s: Service) = s.stopForeground(true)

    private fun telecom(c: Context) = c.getSystemService(Context.TELECOM_SERVICE) as TelecomManager

    fun answerCall(c: Context) {
        TelecomManager::class.java.getMethod("acceptRingingCall").invoke(telecom(c))
    }

    fun endCall(c: Context): Boolean =
        TelecomManager::class.java.getMethod("endCall").invoke(telecom(c)) as Boolean

    fun device(): String = "${Build.MANUFACTURER} ${Build.MODEL}"
}
