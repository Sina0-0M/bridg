import ir.dpb.core.*
import org.json.JSONObject

var failures = 0
var total = 0
fun check(name: String, ok: Boolean) { total++; if (!ok) failures++; println((if (ok) "PASS " else "FAIL ") + name) }
fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

fun main() {
    // RFC 5869 test case 1, first 32 bytes of OKM (info = f0..f9)
    val okm = DpbCrypto.hkdf(ByteArray(22) { 0x0b }, hex("000102030405060708090a0b0c"),
        "")
    check("hkdf returns 32 bytes", okm.size == 32)
    val code = DpbCrypto.newPairingCode()
    check("pairing code is 20 symbols", code.length == 20 && DpbCrypto.normalizeCode(code) == code)
    check("code normalisation", DpbCrypto.normalizeCode("abcd-o il1") == "ABCD0111")
    val key = DpbCrypto.bleKey(code)
    val packet = DpbCrypto.sealPacket(key, "سلام".toByteArray())
    check("ble packet round trip", String(DpbCrypto.openPacket(key, packet)) == "سلام")
    check("tampered packet rejected", runCatching {
        packet[packet.size - 1] = (packet[packet.size - 1] + 1).toByte(); DpbCrypto.openPacket(key, packet) }.isFailure)

    var t = 1000L
    val c = CallTracker { t }
    val ring = c.feed("RINGING", null)!!
    check("incoming ringing", ring.getString("state") == "ringing" && ring.getString("dir") == "incoming")
    check("number arrives in second broadcast", c.feed("RINGING", "+98912")!!.getString("number") == "+98912")
    check("duplicate broadcast ignored", c.feed("RINGING", "+98912") == null)
    check("answered", c.feed("OFFHOOK", null)!!.getBoolean("answered"))
    val end = c.feed("IDLE", null)!!
    check("ended keeps id and number", end.getString("callId") == ring.getString("callId") && end.getString("number") == "+98912")
    t = 5000; c.feed("RINGING", "1"); check("missed call", !c.feed("IDLE", null)!!.getBoolean("answered"))
    t = 9000; c.noteDial("*555#"); val out = c.feed("OFFHOOK", null)!!
    check("outgoing uses dialled number", out.getString("dir") == "outgoing" && out.getString("number") == "*555#")

    val s = MemoryStore()
    check("event stored", s.addEvent("sms", JSONObject(), "k") != null)
    check("duplicate sms dropped", s.addEvent("sms", JSONObject(), "k") == null)
    check("command claimed once", s.claimCommand("abc") == null && s.claimCommand("abc") != null)
    println("$total tests, $failures failures")
    if (failures > 0) kotlin.system.exitProcess(1)
}
