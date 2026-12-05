package ir.dpb.core

import org.json.JSONObject

/** Turns Android PHONE_STATE broadcasts into DPB call events. */
class CallTracker(private val now: () -> Long = System::currentTimeMillis) {
    private var state = "IDLE"
    private var callId = ""
    private var number = ""
    private var direction = "unknown"
    private var answered = false
    private var dialled: Pair<String, Long>? = null

    @Synchronized fun noteDial(n: String) { dialled = n to now() }

    @Synchronized fun current(): String = state

    @Synchronized fun feed(newState: String, incomingNumber: String?): JSONObject? {
        val n = incomingNumber.orEmpty()
        if (newState == state) {
            // Android sends a second broadcast that carries the number.
            if (state != "IDLE" && n.isNotEmpty() && number.isEmpty()) { number = n; return event(phase()) }
            return null
        }
        val previous = state
        state = newState
        return when (newState) {
            "RINGING" -> {
                callId = "c${now()}"; number = n; direction = "incoming"; answered = false
                event("ringing")
            }
            "OFFHOOK" -> {
                if (previous == "IDLE") {
                    callId = "c${now()}"; direction = "outgoing"; answered = false
                    number = n.ifEmpty { dialled?.takeIf { now() - it.second < 30_000 }?.first.orEmpty() }
                    dialled = null
                } else answered = true
                event("offhook")
            }
            "IDLE" -> {
                if (number.isEmpty()) number = n
                event("ended")
            }
            else -> null
        }
    }

    private fun phase() = if (state == "RINGING") "ringing" else "offhook"

    // For outgoing calls Android does not tell ordinary apps whether the other side answered.
    private fun event(phase: String) = JSONObject()
        .put("callId", callId).put("state", phase).put("dir", direction)
        .put("number", number).put("answered", answered).put("time", now())
}
