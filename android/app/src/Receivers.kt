package ir.dpb.gateway

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony
import android.telephony.SmsMessage
import android.telephony.TelephonyManager
import org.json.JSONObject

/** Runs [block] off the main thread and keeps the process alive until it finishes. */
private fun BroadcastReceiver.work(context: Context, block: (Hub) -> Unit) {
    val pending = goAsync()
    val hub = Hub.get(context)
    hub.background { try { block(hub) } finally { pending.finish() } }
}

class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        // All parts of a long message arrive in one broadcast.
        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return
        if (parts.isEmpty()) return
        val sender = parts[0].originatingAddress.orEmpty()
        val sent = parts[0].timestampMillis
        val body = parts.joinToString("") { it.messageBody.orEmpty() }
        work(context) { hub ->
            hub.publish("sms", JSONObject().put("dir", "in").put("peer", sender).put("body", body).put("time", sent),
                "in-$sender-$sent-${body.hashCode()}")
            hub.log("incoming sms stored, ${parts.size} part(s)")
        }
    }
}

class CallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return
        val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
        @Suppress("DEPRECATION")
        val number = intent.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)
        // Tracked on the main thread so that broadcasts keep their order.
        val event = Hub.get(context).calls.feed(state, number) ?: return
        work(context) { hub ->
            hub.publish("call", event)
            hub.server.broadcastStatus()
            hub.log("call state ${event.optString("state")}")
        }
    }
}

class SmsStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra("cmd") ?: return
        val kind = intent.getStringExtra("kind") ?: return
        val part = intent.getIntExtra("part", 0)
        val total = intent.getIntExtra("total", 1)
        val code = resultCode
        val ok = if (kind == "sent") code == Activity.RESULT_OK else {
            val pdu = intent.getByteArrayExtra("pdu") ?: return
            @Suppress("DEPRECATION")
            val report = SmsMessage.createFromPdu(pdu) ?: return
            // Status 0 means received by the handset. Anything else is not reported as delivered.
            if (report.status != 0) return
            true
        }
        work(context) { hub ->
            val status = if (!ok) "failed" else {
                val key = "$kind-$id"
                synchronized(hub) {
                    val done = HashSet(hub.prefs.getStringSet(key, emptySet())!!).apply { add(part.toString()) }
                    if (done.size < total) { hub.prefs.edit().putStringSet(key, done).commit(); return@work }
                    hub.prefs.edit().remove(key).commit()
                }
                kind
            }
            hub.publish("sms.status", JSONObject().put("cmdId", id).put("status", status)
                .put("code", code), "st-$id-$status")
            hub.log("sms $status" + if (ok) "" else " (code $code)")
        }
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prefs = Hub.get(context).prefs
        val relevant = intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        if (relevant && prefs.getBoolean("autostart", true) && prefs.getBoolean("enabled", false))
            GatewayService.start(context)
    }
}
