import Foundation

struct SmsMessage: Codable, Identifiable, Equatable {
    var id: String
    var peer: String
    var body: String
    var time: Date
    var incoming: Bool
    /// pending, queued, sent, delivered, failed, unknown
    var status: String
    var threadKey: String { conversationKey(for: peer) }
}

/// Last 10 digits, so 0912..., +98912... and 0098912... are the same number.
func asciiDigits(_ text: String) -> String {
    var out = ""
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x30...0x39: out.unicodeScalars.append(scalar)
        case 0x06F0...0x06F9: out.append(Character(UnicodeScalar(0x30 + scalar.value - 0x06F0)!))
        case 0x0660...0x0669: out.append(Character(UnicodeScalar(0x30 + scalar.value - 0x0660)!))
        default: break
        }
    }
    return out
}

func numberKey(_ text: String) -> String {
    var digits = asciiDigits(text)
    if digits.hasPrefix("00") { digits.removeFirst(2) }
    return digits.count >= 10 ? String(digits.suffix(10)) : digits
}

/// Conversation id: numbers are merged by value, named senders (letters) stay as they are.
func conversationKey(for peer: String) -> String {
    let key = numberKey(peer)
    return peer.contains(where: { $0.isLetter }) || key.isEmpty ? peer : key
}

/// First 4-8 digit group, e.g. a verification code. Nil for phone numbers and long digit runs.
func extractCode(_ body: String) -> String? {
    guard body.count < 400,
          let regex = try? NSRegularExpression(pattern: "(?<![0-9۰-۹+])[0-9۰-۹]{4,8}(?![0-9۰-۹])"),
          let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
          let range = Range(match.range, in: body) else { return nil }
    return asciiDigits(String(body[range]))
}

struct Contact: Codable, Identifiable, Equatable {
    var name: String
    var numbers: [String]
    var id: String { name + "|" + (numbers.first ?? "") }
}

struct ContactBook: Codable, Equatable {
    var hash = ""
    var items: [Contact] = []
    private var lookup: [String: String] = [:]
    enum CodingKeys: String, CodingKey { case hash, items }

    init() {}
    init(hash: String, items: [Contact]) { self.hash = hash; self.items = items; rebuild() }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hash = try c.decodeIfPresent(String.self, forKey: .hash) ?? ""
        items = try c.decodeIfPresent([Contact].self, forKey: .items) ?? []
        rebuild()
    }

    private mutating func rebuild() {
        lookup = [:]
        for contact in items {
            for number in contact.numbers where lookup[numberKey(number)] == nil { lookup[numberKey(number)] = contact.name }
        }
    }

    func name(for peer: String) -> String? {
        peer.contains(where: { $0.isLetter }) ? nil : lookup[numberKey(peer)]
    }

    func search(_ query: String) -> [(name: String, number: String)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let digits = asciiDigits(q)
        return items.flatMap { contact in
            contact.numbers.compactMap { number -> (name: String, number: String)? in
                let byName = contact.name.localizedStandardContains(q)
                let byNumber = !digits.isEmpty && asciiDigits(number).contains(digits)
                return byName || byNumber ? (contact.name, number) : nil
            }
        }
    }
}

struct UssdRecord: Codable, Identifiable, Equatable {
    var id: String
    var code: String
    var text: String
    var time: Date
    var ok: Bool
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
    var canReadContacts: Bool?
}

struct AppData: Codable {
    var gatewaySeq: Int = 0
    var messages: [SmsMessage] = []
    var calls: [CallRecord] = []
    var ussd: [UssdRecord] = []
    /// Messages older than this are read. Per-conversation marks are in lastRead.
    var baseline: Double = Date().timeIntervalSince1970
    var lastRead: [String: Double] = [:]

    init() {}
    // Older saved files lack the newer keys.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gatewaySeq = try c.decodeIfPresent(Int.self, forKey: .gatewaySeq) ?? 0
        messages = try c.decodeIfPresent([SmsMessage].self, forKey: .messages) ?? []
        calls = try c.decodeIfPresent([CallRecord].self, forKey: .calls) ?? []
        ussd = try c.decodeIfPresent([UssdRecord].self, forKey: .ussd) ?? []
        baseline = try c.decodeIfPresent(Double.self, forKey: .baseline) ?? Date().timeIntervalSince1970
        lastRead = try c.decodeIfPresent([String: Double].self, forKey: .lastRead) ?? [:]
    }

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
        case "ussd":
            let id = string("cmdId")
            if !ussd.contains(where: { $0.id == id }) {
                ussd.append(UssdRecord(id: id, code: string("code"), text: string("text"), time: time, ok: data["ok"] as? Bool ?? false))
            }
        default:
            break
        }
        if ussd.count > 100 { ussd.removeFirst(ussd.count - 100) }
        if messages.count > 3000 { messages.removeFirst(messages.count - 3000) }
        if calls.count > 500 { calls.removeFirst(calls.count - 500) }
        return true
    }
}
