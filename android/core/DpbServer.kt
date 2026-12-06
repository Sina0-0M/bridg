package ir.dpb.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.LinkedBlockingQueue

interface CommandHandler {
    fun status(): JSONObject
    /** Contacts as {n: name, p: [numbers]}, or null when the permission is missing. */
    fun contacts(): List<JSONObject>?
    /** Must return {ok, code}. Called at most once per command id. */
    fun execute(id: String, type: String, message: JSONObject): JSONObject
}

class DpbServer(
    private val store: Store,
    private val handler: CommandHandler,
    private val pairingCode: () -> String,
    private val log: (String) -> Unit = {},
) {
    companion object {
        const val PORT = 47800
        private const val MAX_FRAME = 256 * 1024
        private const val MAX_FIRST_FRAME = 4096
        private const val MAX_SESSIONS = 6
    }

    private var server: ServerSocket? = null
    private val sessions = CopyOnWriteArrayList<Session>()
    private val publishLock = Any()
    val port: Int get() = server?.localPort ?: -1
    val clientCount: Int get() = sessions.count { it.authenticated }

    fun start(port: Int = PORT) {
        if (server != null) return
        val s = ServerSocket()
        s.reuseAddress = true
        s.bind(InetSocketAddress(port))
        server = s
        Thread({
            while (!s.isClosed) {
                val socket = try { s.accept() } catch (e: Exception) { break }
                if (sessions.size >= MAX_SESSIONS) { socket.close(); continue }
                Session(socket).also { sessions.add(it) }.start()
            }
        }, "dpb-accept").start()
        log("server listening on ${s.localPort}")
    }

    fun stop() {
        server?.close(); server = null
        dropClients()
    }

    fun dropClients() = sessions.forEach { it.close() }

    /** Persists an event and pushes it to subscribed clients. Safe to call when stopped. */
    fun publish(kind: String, data: JSONObject, dedupKey: String? = null): Event? = synchronized(publishLock) {
        val event = store.addEvent(kind, data, dedupKey) ?: return null
        sessions.filter { it.subscribed }.forEach { it.send(event.toMessage()) }
        event
    }

    fun broadcast(message: JSONObject) {
        sessions.filter { it.authenticated }.forEach { it.send(message) }
    }

    fun broadcastStatus() {
        if (clientCount == 0) return
        val s = handler.status().put("type", "status")
        sessions.filter { it.authenticated }.forEach { it.send(s) }
    }

    private inner class Session(private val socket: Socket) {
        private val outbox = LinkedBlockingQueue<ByteArray>()
        @Volatile var authenticated = false
        @Volatile var subscribed = false
        private var sendKey = ByteArray(0)
        private var receiveKey = ByteArray(0)
        private var writer: Thread? = null

        fun start() = Thread({ run() }, "dpb-session").start()

        fun send(message: JSONObject) { outbox.offer(message.toString().toByteArray()) }

        fun close() {
            sessions.remove(this)
            writer?.interrupt()
            try { socket.close() } catch (_: Exception) {}
        }

        private fun run() {
            try {
                socket.soTimeout = 10_000
                socket.tcpNoDelay = true
                val input = DataInputStream(socket.getInputStream())
                val output = DataOutputStream(socket.getOutputStream())
                val serverNonce = DpbCrypto.randomBytes(16)
                output.write("DPB1".toByteArray() + serverNonce); output.flush()
                val clientNonce = ByteArray(16).also { input.readFully(it) }
                val code = pairingCode()
                sendKey = DpbCrypto.sessionKey(code, serverNonce, clientNonce, "s2c")
                receiveKey = DpbCrypto.sessionKey(code, serverNonce, clientNonce, "c2s")
                var counter = 0L
                while (true) {
                    val length = input.readInt()
                    val limit = if (authenticated) MAX_FRAME else MAX_FIRST_FRAME
                    require(length in 16..limit) { "bad frame length" }
                    val sealed = ByteArray(length).also { input.readFully(it) }
                    // Throws on wrong pairing code, tampering or replay.
                    val message = JSONObject(String(DpbCrypto.open(receiveKey, counter++, sealed)))
                    if (!authenticated) {
                        require(message.optString("type") == "hello") { "expected hello" }
                        authenticated = true
                        socket.soTimeout = 90_000
                        startWriter(output)
                        log("client authenticated")
                        send(JSONObject().put("type", "welcome").put("lastSeq", store.lastSeq()))
                        send(handler.status().put("type", "status"))
                    } else handle(message)
                }
            } catch (e: Exception) {
                log(if (authenticated) "client disconnected" else "client rejected: ${e.javaClass.simpleName}")
            } finally { close() }
        }

        private fun startWriter(output: DataOutputStream) {
            writer = Thread({
                var counter = 0L
                try {
                    while (true) {
                        val sealed = DpbCrypto.seal(sendKey, counter++, outbox.take())
                        output.writeInt(sealed.size); output.write(sealed); output.flush()
                    }
                } catch (_: Exception) { close() }
            }, "dpb-writer").also { it.start() }
        }

        private fun handle(message: JSONObject) {
            val type = message.optString("type")
            val id = message.optString("id")
            when (type) {
                "ping" -> send(JSONObject().put("type", "pong"))
                "status.get" -> send(handler.status().put("type", "status"))
                "sync" -> synchronized(publishLock) {
                    var after = message.optLong("since", 0)
                    // A client ahead of us means the gateway was reinstalled.
                    if (after > store.lastSeq()) after = 0
                    while (true) {
                        val page = store.eventsAfter(after, 500)
                        if (page.isEmpty()) break
                        page.forEach { send(it.toMessage()) }
                        after = page.last().seq
                    }
                    subscribed = true
                    send(JSONObject().put("type", "sync.done").put("lastSeq", after))
                }
                "contacts.get" -> {
                    val list = handler.contacts()
                    if (list == null) { send(JSONObject().put("type", "contacts.denied")); return }
                    val sorted = list.sortedBy { it.toString() }
                    val hash = DpbCrypto.sha256Hex(sorted.joinToString("\n"))
                    if (message.optString("hash") == hash) {
                        send(JSONObject().put("type", "contacts.same").put("hash", hash))
                    } else {
                        val chunks = sorted.chunked(100).ifEmpty { listOf(emptyList()) }
                        chunks.forEachIndexed { i, chunk ->
                            send(JSONObject().put("type", "contacts").put("hash", hash).put("part", i)
                                .put("parts", chunks.size).put("items", JSONArray(chunk)))
                        }
                    }
                }
                "sms.send", "call.dial", "call.answer", "call.end", "ussd.send" -> {
                    if (id.length !in 8..64) {
                        send(result(false, "bad_id").put("type", "result").put("ref", id)); return
                    }
                    val previous = store.claimCommand(id)
                    val outcome = if (previous != null) JSONObject(previous.toString()).put("duplicate", true) else {
                        // A command that was queued long ago must not fire now.
                        val age = Math.abs(System.currentTimeMillis() - message.optLong("ts"))
                        val r = if (age > 5 * 60_000) result(false, "expired") else try {
                            handler.execute(id, type, message)
                        } catch (e: Exception) { result(false, "error_${e.javaClass.simpleName}") }
                        store.finishCommand(id, r)
                        r
                    }
                    send(JSONObject(outcome.toString()).put("type", "result").put("ref", id).put("cmd", type))
                }
                else -> send(JSONObject().put("type", "error").put("code", "unknown_type"))
            }
        }
    }
}
