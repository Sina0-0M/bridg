package ir.dpb.gateway

import android.Manifest.permission
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Uri
import android.provider.ContactsContract
import android.os.BatteryManager
import android.os.Bundle
import android.telecom.TelecomManager
import android.telephony.SmsManager
import android.telephony.TelephonyManager
import ir.dpb.core.*
import org.json.JSONArray
import org.json.JSONObject
import java.net.Inet4Address
import java.net.NetworkInterface
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Process-wide state shared by the service, the receivers and the screen. */
class Hub private constructor(val context: Context) : CommandHandler {
    companion object {
        @Volatile private var instance: Hub? = null
        fun get(c: Context): Hub = instance ?: synchronized(this) {
            instance ?: Hub(c.applicationContext).also { instance = it }
        }
    }

    val prefs = context.getSharedPreferences("dpb", Context.MODE_PRIVATE)
    val store = SqlStore(context)
    val calls = CallTracker()
    private val logLines = ArrayList<String>()
    val server = DpbServer(store, this, { pairingCode }, ::log)
    val ble = BlePoke(context, ::log)
    @Volatile var serviceRunning = false

    val pairingCode: String
        @Synchronized get() = prefs.getString("code", null) ?: DpbCrypto.newPairingCode().also {
            prefs.edit().putString("code", it).commit()
        }

    @Synchronized fun resetPairingCode() {
        prefs.edit().putString("code", DpbCrypto.newPairingCode()).commit()
        server.dropClients()
        log("pairing code replaced")
    }

    /** Never pass message text or phone numbers here. */
    fun log(line: String) = synchronized(logLines) {
        logLines.add(SimpleDateFormat("HH:mm:ss", Locale.US).format(Date()) + "  " + line)
        if (logLines.size > 200) logLines.removeAt(0)
    }

    fun logText(): String = synchronized(logLines) { logLines.reversed().joinToString("\n") }

    /** Runs network and disk work off the main thread. */
    private val worker = java.util.concurrent.Executors.newSingleThreadExecutor()
    fun background(block: () -> Unit) {
        worker.execute { try { block() } catch (e: Exception) { log("error: ${e.javaClass.simpleName}") } }
    }

    fun publish(kind: String, data: JSONObject, dedupKey: String? = null) {
        val event = server.publish(kind, data, dedupKey) ?: return
        val incoming = data.optString("dir") == "in" || data.optString("dir") == "incoming"
        if (incoming && prefs.getBoolean("ble", true)) {
            // Only a short alert goes over BLE. Message text stays on Wi-Fi.
            val alert = JSONObject()
                .put("k", if (kind == "sms") "sms" else data.optString("state"))
                .put("n", data.optString(if (kind == "sms") "peer" else "number").take(24))
                .put("q", event.seq).put("t", System.currentTimeMillis())
            ble.poke(DpbCrypto.sealPacket(DpbCrypto.bleKey(pairingCode), alert.toString().toByteArray()))
        }
    }

    fun addresses(): List<String> = try {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback && !it.name.startsWith("rmnet") && !it.name.startsWith("tun") }
            .flatMap { nic -> nic.inetAddresses.toList().filterIsInstance<Inet4Address>().map { "${it.hostAddress}  (${nic.name})" } }
    } catch (e: Exception) { emptyList() }

    override fun status(): JSONObject {
        val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val telephony = context.getSystemService(Context.TELEPHONY_SERVICE) as TelephonyManager
        val network = (context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).activeNetworkInfo
        return JSONObject()
            .put("device", Compat.device())
            .put("battery", if (level >= 0) level * 100 / scale else -1)
            .put("charging", (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0)
            .put("carrier", telephony.networkOperatorName.orEmpty())
            .put("simReady", telephony.simState == TelephonyManager.SIM_STATE_READY)
            .put("roaming", telephony.isNetworkRoaming)
            .put("internet", if (network?.isConnected == true) network.typeName.orEmpty() else "")
            .put("callState", calls.current())
            .put("canSendSms", Compat.granted(context, permission.SEND_SMS))
            .put("canReceiveSms", Compat.granted(context, permission.RECEIVE_SMS))
            .put("canSeeCalls", Compat.granted(context, permission.READ_PHONE_STATE))
            .put("canSeeNumbers", Compat.granted(context, permission.READ_CALL_LOG))
            .put("canDial", Compat.granted(context, permission.CALL_PHONE))
            .put("canReadContacts", Compat.granted(context, permission.READ_CONTACTS))
            .put("canAnswer", Compat.granted(context, "android.permission.ANSWER_PHONE_CALLS"))
    }

    override fun contacts(): List<JSONObject>? {
        if (!Compat.granted(context, permission.READ_CONTACTS)) return null
        val byId = LinkedHashMap<Long, Pair<String, LinkedHashSet<String>>>()
        val phone = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        context.contentResolver.query(phone, arrayOf(ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME, ContactsContract.CommonDataKinds.Phone.NUMBER),
            null, null, null)?.use { c ->
            while (c.moveToNext() && byId.size < 4000) {
                val number = c.getString(2)?.filterNot { it in " -()" }.orEmpty()
                if (number.isEmpty()) continue
                byId.getOrPut(c.getLong(0)) { (c.getString(1) ?: "") to LinkedHashSet() }.second.add(number)
            }
        }
        return byId.values.filter { it.first.isNotBlank() }
            .map { JSONObject().put("n", it.first).put("p", JSONArray(it.second.toList())) }
    }

    private fun cleanNumber(raw: String): String? =
        raw.filterNot { it in " -()" }.takeIf { Regex("\\+?[0-9*#]{2,20}").matches(it) }

    override fun execute(id: String, type: String, message: JSONObject): JSONObject = when (type) {
        "sms.send" -> sendSms(id, message.optString("to"), message.optString("body"))
        "call.dial" -> dial(message.optString("number"))
        "call.answer" -> when {
            !Compat.granted(context, "android.permission.ANSWER_PHONE_CALLS") -> result(false, "no_permission")
            calls.current() != "RINGING" -> result(false, "not_ringing")
            else -> { Compat.answerCall(context); result(true, "answer_requested") }
        }
        "call.end" -> when {
            !Compat.granted(context, "android.permission.ANSWER_PHONE_CALLS") -> result(false, "no_permission")
            Compat.endCall(context) -> result(true, "end_requested")
            else -> result(false, "no_call")
        }
        "ussd.send" -> ussd(id, message.optString("code"))
        else -> result(false, "unknown_command")
    }

    private fun sendSms(id: String, to: String, body: String): JSONObject {
        if (!Compat.granted(context, permission.SEND_SMS)) return result(false, "no_permission")
        // Sender names made of letters cannot be replied to.
        val number = cleanNumber(to) ?: return result(false, "bad_number")
        if (body.isEmpty() || body.length > 1000) return result(false, "bad_body")
        val sms = SmsManager.getDefault()
        val parts = sms.divideMessage(body)
        fun report(kind: String, part: Int): PendingIntent {
            val intent = Intent(context, SmsStatusReceiver::class.java)
                .setData(Uri.parse("dpb://sms/$id/$part/$kind"))
                .putExtra("cmd", id).putExtra("kind", kind).putExtra("part", part).putExtra("total", parts.size)
            // Mutable so the system can attach the delivery report PDU. The target is explicit.
            return PendingIntent.getBroadcast(context, 0, intent, Compat.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        publish("sms", JSONObject().put("dir", "out").put("peer", number).put("body", body)
            .put("time", System.currentTimeMillis()).put("cmdId", id), "out-$id")
        try {
            sms.sendMultipartTextMessage(number, null, parts,
                ArrayList(parts.indices.map { report("sent", it) }),
                ArrayList(parts.indices.map { report("delivered", it) }))
        } catch (e: Exception) {
            publish("sms.status", JSONObject().put("cmdId", id).put("status", "failed"), "st-$id-failed")
            throw e
        }
        log("sms handed to modem, ${parts.size} part(s)")
        return result(true, "queued")
    }

    private fun ussd(id: String, raw: String): JSONObject {
        if (!Compat.granted(context, permission.CALL_PHONE)) return result(false, "no_permission")
        val code = raw.trim()
        if (!Regex("[*#][0-9*#]{1,30}#").matches(code)) return result(false, "bad_number")
        if (calls.current() != "IDLE") return result(false, "busy")
        UssdBridge.send(context, code, UssdBridge.Sink { ok, text ->
            publish("ussd", JSONObject().put("cmdId", id).put("code", code).put("ok", ok)
                .put("text", text).put("time", System.currentTimeMillis()), "ussd-$id")
        })
        log("ussd request passed to Android")
        return result(true, "ussd_requested")
    }

    private fun dial(raw: String): JSONObject {
        if (!Compat.granted(context, permission.CALL_PHONE)) return result(false, "no_permission")
        val number = cleanNumber(raw) ?: return result(false, "bad_number")
        if (calls.current() != "IDLE") return result(false, "busy")
        calls.noteDial(number)
        (context.getSystemService(Context.TELECOM_SERVICE) as TelecomManager)
            .placeCall(Uri.fromParts("tel", number, null), Bundle())
        log("dial request passed to Android")
        // Only the request is confirmed here. The call itself is reported by call events.
        return result(true, "dial_requested")
    }
}
