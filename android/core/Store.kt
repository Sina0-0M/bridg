package ir.dpb.core

import org.json.JSONObject

data class Event(val seq: Long, val kind: String, val data: JSONObject) {
    fun toMessage(): JSONObject = JSONObject().put("type", "event").put("seq", seq).put("kind", kind).put("data", data)
}

interface Store {
    /** Returns null when dedupKey was already stored. */
    fun addEvent(kind: String, data: JSONObject, dedupKey: String?): Event?
    fun eventsAfter(seq: Long, limit: Int): List<Event>
    fun lastSeq(): Long
    /** Atomically reserves a command id. Returns null if new, otherwise the stored result. */
    fun claimCommand(id: String): JSONObject?
    fun finishCommand(id: String, result: JSONObject)
}

class MemoryStore : Store {
    private val events = ArrayList<Event>()
    private val keys = HashSet<String>()
    private val commands = HashMap<String, JSONObject>()
    @Synchronized override fun addEvent(kind: String, data: JSONObject, dedupKey: String?): Event? {
        if (dedupKey != null && !keys.add(dedupKey)) return null
        return Event(events.size + 1L, kind, data).also { events.add(it) }
    }
    @Synchronized override fun eventsAfter(seq: Long, limit: Int) = events.filter { it.seq > seq }.take(limit)
    @Synchronized override fun lastSeq() = events.size.toLong()
    @Synchronized override fun claimCommand(id: String): JSONObject? {
        commands[id]?.let { return it }
        commands[id] = pendingResult()
        return null
    }
    @Synchronized override fun finishCommand(id: String, result: JSONObject) { commands[id] = result }
}

fun result(ok: Boolean, code: String): JSONObject = JSONObject().put("ok", ok).put("code", code)
fun pendingResult(): JSONObject = result(false, "unknown_outcome")
