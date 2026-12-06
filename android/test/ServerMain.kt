import ir.dpb.core.*
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicInteger

// Runs the real gateway core with a fake telephony handler, for protocol tests on the JVM.
fun main() {
    val executed = AtomicInteger()
    lateinit var server: DpbServer
    server = DpbServer(MemoryStore(), object : CommandHandler {
        override fun status() = JSONObject().put("executed", executed.get())
        override fun contacts() = (1..250).map {
            JSONObject().put("n", "مخاطب $it").put("p", org.json.JSONArray(listOf("0912000%04d".format(it), "+98912000%04d".format(it))))
        }
        override fun execute(id: String, type: String, message: JSONObject): JSONObject {
            executed.incrementAndGet()
            return result(true, "queued")
        }
    }, { "ABCDE-FGHJK-MNPQR-STVWX" })
    server.start(0)
    println("PORT ${server.port}")
    while (true) {
        val line = readLine() ?: break
        val p = line.split(" ", limit = 2)
        if (p[0] == "publish") server.publish("sms", JSONObject().put("body", p[1]), p[1])
        println("OK")
    }
    server.stop()
}
