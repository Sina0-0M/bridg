import Foundation

struct SmsMessage: Codable, Identifiable, Equatable {
    var id: String
    var peer: String
    var body: String
    var time: Date
    var incoming: Bool
    /// pending, queued, sent, delivered, failed, unknown
    var status: String
}

struct CallRecord: Codable, Identifiable, Equatable {
    var id: String
    var number: String
    var time: Date
    var direction: String
    var state: String
    var answered: Bool
}

struct GatewayStatus: Codable, Equatable {
    var device = ""
    var battery = -1
    var charging = false
    var carrier = ""
    var simReady = false
    var roaming = false
    var internet = ""
    var callState = "IDLE"
    var canSendSms = false
    var canReceiveSms = false
    var canSeeCalls = false
    var canSeeNumbers = false
    var canDial = false
    var canAnswer = false
}

struct AppData: Codable {
    var gatewaySeq: Int = 0
    var messages: [SmsMessage] = []
    var calls: [CallRecord] = []

    /// Applies one gateway event. Returns false for duplicates.
    @discardableResult
    mutating func apply(seq: Int, kind: String, data: [String: Any]) -> Bool {
        guard seq > gatewaySeq else { return false }
        gatewaySeq = seq
        let string = { (k: String) in data[k] as? String ?? "" }
        let time = Date(timeIntervalSince1970: ((data["time"] as? NSNumber)?.doubleValue ?? 0) / 1000)
        switch kind {
        case "sms":
            let incoming = string("dir") == "in"
            let id = incoming ? "in-\(seq)" : string("cmdId")
            if let i = messages.firstIndex(where: { $0.id == id }) {
                if messages[i].status == "pending" || messages[i].status == "unknown" { messages[i].status = "queued" }
            } else {
                messages.append(SmsMessage(id: id, peer: string("peer"), body: string("body"), time: time,
                                           incoming: incoming, status: incoming ? "" : "queued"))
            }
        case "sms.status":
            if let i = messages.firstIndex(where: { $0.id == string("cmdId") }), messages[i].status != "delivered" {
                messages[i].status = string("status")
            }
        case "call":
            let answered = data["answered"] as? Bool ?? false
            if let i = calls.firstIndex(where: { $0.id == string("callId") }) {
                calls[i].state = string("state")
                calls[i].answered = answered
                if !string("number").isEmpty { calls[i].number = string("number") }
            } else {
                calls.append(CallRecord(id: string("callId"), number: string("number"), time: time,
                                        direction: string("dir"), state: string("state"), answered: answered))
            }
        default:
            break
        }
        if messages.count > 3000 { messages.removeFirst(messages.count - 3000) }
        if calls.count > 500 { calls.removeFirst(calls.count - 500) }
        return true
    }
}
