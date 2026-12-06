package ir.dpb.gateway

import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.database.ContentObserver
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.ContactsContract
import org.json.JSONObject
import ir.dpb.core.DpbServer

class GatewayService : Service() {
    companion object {
        fun start(c: Context) {
            try { Compat.startForegroundService(c, Intent(c, GatewayService::class.java)) }
            catch (e: Exception) { Hub.get(c).log("service start refused: ${e.javaClass.simpleName}") }
        }
        fun stop(c: Context) { c.stopService(Intent(c, GatewayService::class.java)) }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var registration: NsdManager.RegistrationListener? = null
    private var wakeLock: PowerManager.WakeLock? = null

    private val notifyContacts = Runnable {
        val hub = Hub.get(this)
        hub.background { hub.server.broadcast(JSONObject().put("type", "contacts.changed")) }
    }
    private val contactObserver = object : ContentObserver(handler) {
        override fun onChange(selfChange: Boolean) {
            handler.removeCallbacks(notifyContacts); handler.postDelayed(notifyContacts, 3000)
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            val hub = Hub.get(this@GatewayService)
            if (hub.prefs.getBoolean("ble", true)) hub.ble.ensure() else hub.ble.stop()
            // Keep the CPU awake only while the iPhone is connected over Wi-Fi.
            wakeLock?.let {
                if (hub.server.clientCount > 0) { if (!it.isHeld) it.acquire(10 * 60_000L) }
                else if (it.isHeld) it.release()
            }
            hub.background { hub.server.broadcastStatus() }
            handler.postDelayed(this, 15_000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val hub = Hub.get(this)
        startForeground(1, Compat.notification(this, "درگاه روشن است"))
        try { hub.server.start() } catch (e: Exception) {
            hub.log("port ${DpbServer.PORT} unavailable"); stopSelf(); return
        }
        hub.serviceRunning = true
        wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "dpb:link").apply { setReferenceCounted(false) }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) = hub.log("discovery registered")
            override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) = hub.log("discovery failed $code")
            override fun onServiceUnregistered(info: NsdServiceInfo) {}
            override fun onUnregistrationFailed(info: NsdServiceInfo, code: Int) {}
        }
        val info = NsdServiceInfo().apply {
            serviceName = "DualPhone Gateway"; serviceType = "_dpb._tcp."; port = DpbServer.PORT
        }
        (getSystemService(Context.NSD_SERVICE) as NsdManager).registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        registration = listener
        contentResolver.registerContentObserver(ContactsContract.Contacts.CONTENT_URI, true, contactObserver)
        handler.post(tick)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int) = START_STICKY

    override fun onDestroy() {
        val hub = Hub.get(this)
        handler.removeCallbacks(tick)
        handler.removeCallbacks(notifyContacts)
        contentResolver.unregisterContentObserver(contactObserver)
        registration?.let { try { (getSystemService(Context.NSD_SERVICE) as NsdManager).unregisterService(it) } catch (_: Exception) {} }
        wakeLock?.let { if (it.isHeld) it.release() }
        hub.ble.stop()
        hub.server.stop()
        hub.serviceRunning = false
        Compat.stopForeground(this)
        super.onDestroy()
    }
}
