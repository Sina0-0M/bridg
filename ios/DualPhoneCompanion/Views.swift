import SwiftUI
import UIKit
import Network

private let accent = Color(red: 0.18, green: 0.80, blue: 0.56)

struct RootView: View {
    var body: some View {
        TabView {
            NavigationStack { DashboardView() }.tabItem { Label("داشبورد", systemImage: "gauge") }
            NavigationStack { MessagesView() }.tabItem { Label("پیام‌ها", systemImage: "message") }
            NavigationStack { DialerView() }.tabItem { Label("شماره‌گیر", systemImage: "circle.grid.3x3.fill") }
            NavigationStack { CallHistoryView() }.tabItem { Label("تماس‌ها", systemImage: "clock") }
            NavigationStack { MoreView() }.tabItem { Label("بیشتر", systemImage: "ellipsis") }
        }
    }
}

private struct Row: View {
    let title: String
    let value: String
    var body: some View {
        LabeledContent(title) { Text(value).multilineTextAlignment(.trailing) }
    }
}

private struct CallControls: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let state = model.status?.callState, state != "IDLE", model.connected {
            Section(state == "RINGING" ? "سامسونگ زنگ می‌خورد" : "تماس روی سامسونگ در جریان است") {
                if let call = model.data.calls.last { Text(call.number.isEmpty ? "شماره نامشخص" : model.name(for: call.number)).font(.title2) }
                if state == "RINGING" { Button("پاسخ روی سامسونگ", systemImage: "phone.fill") { model.answer() } }
                Button(state == "RINGING" ? "رد تماس" : "قطع تماس", systemImage: "phone.down.fill", role: .destructive) { model.endCall() }
                Text("صدای مکالمه به آیفون منتقل نمی‌شود.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        List {
            Section {
                HStack {
                    Circle().fill(model.connected ? accent : .orange).frame(width: 10, height: 10)
                    Text(model.connectionText)
                }
                if !model.paired { NavigationLink("جفت‌سازی با سامسونگ") { ConnectionView() } }
            }
            CallControls()
            if let s = model.status {
                Section(model.connected ? "درگاه" : "درگاه (آخرین وضعیت دریافت‌شده)") {
                    Row(title: "دستگاه", value: s.device)
                    Row(title: "باتری", value: s.battery < 0 ? "نامشخص" : "\(s.battery)٪" + (s.charging ? " ⚡︎" : ""))
                    Row(title: "اپراتور", value: s.simReady ? s.carrier : "سیم‌کارت آماده نیست")
                    Row(title: "مخاطبین", value: model.contactsText)
                    Row(title: "اینترنت سامسونگ", value: s.internet.isEmpty ? "قطع" : s.internet)
                }
            }
            if !model.commandText.isEmpty { Section("آخرین فرمان") { Text(model.commandText) } }
        }
        .navigationTitle("DualPhone Bridge")
    }
}

struct MessagesView: View {
    @EnvironmentObject var model: AppModel
    @State private var composing = false
    @State private var query = ""
    @State private var deleting: String?

    private struct ChatRow: Identifiable { var id: String; var last: SmsMessage }

    private var threads: [ChatRow] {
        let grouped = Dictionary(grouping: model.data.messages, by: \.threadKey)
        let q = query.trimmingCharacters(in: .whitespaces)
        return grouped.compactMap { key, messages -> ChatRow? in
            guard let last = messages.max(by: { $0.time < $1.time }) else { return nil }
            if !q.isEmpty {
                let hit = model.name(for: last.peer).localizedStandardContains(q) || last.peer.contains(q)
                    || messages.contains { $0.body.localizedStandardContains(q) }
                if !hit { return nil }
            }
            return ChatRow(id: key, last: last)
        }.sorted { $0.last.time > $1.last.time }
    }

    var body: some View {
        List(threads) { thread in
            NavigationLink {
                ThreadView(key: thread.id, peer: thread.last.peer)
            } label: {
                let unread = model.unread(thread.id)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(model.name(for: thread.last.peer)).font(.headline)
                        Spacer()
                        if unread > 0 {
                            Text("\(unread)").font(.caption.bold()).foregroundStyle(.black)
                                .padding(.horizontal, 7).padding(.vertical, 2).background(accent, in: .capsule)
                        }
                        Text(thread.last.time, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(thread.last.body).lineLimit(2).foregroundStyle(unread > 0 ? .primary : .secondary)
                }
            }
            .swipeActions { Button("حذف", role: .destructive) { deleting = thread.id } }
        }
        .overlay { if threads.isEmpty { ContentUnavailableView(query.isEmpty ? "پیامکی نیست" : "نتیجه‌ای نیست", systemImage: "message") } }
        .searchable(text: $query, prompt: "جستجو در پیام‌ها")
        .navigationTitle("پیام‌ها")
        .toolbar { Button("پیام جدید", systemImage: "square.and.pencil") { composing = true } }
        .sheet(isPresented: $composing) { ComposeView() }
        .confirmationDialog("این گفتگو فقط از آیفون پاک شود؟ پیامک‌های سامسونگ دست‌نخورده می‌مانند.",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("حذف گفتگو", role: .destructive) { if let key = deleting { model.deleteThread(key) }; deleting = nil }
        }
    }
}

private func statusText(_ status: String) -> String {
    ["pending": "در انتظار درگاه", "queued": "در صف ارسال", "sent": "ارسال شد", "delivered": "تحویل شد",
     "failed": "ناموفق", "unknown": "نامشخص؛ قبل از ارسال دوباره بررسی کنید"][status] ?? status
}

struct ThreadView: View {
    @EnvironmentObject var model: AppModel
    let key: String
    let peer: String
    @State private var draft = ""

    private var messages: [SmsMessage] { model.data.messages.filter { $0.threadKey == key }.sorted { $0.time < $1.time } }
    private var replyPeer: String { messages.last(where: { $0.incoming })?.peer ?? peer }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(messages) { message in
                    HStack {
                        if !message.incoming { Spacer(minLength: 40) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(message.body).textSelection(.enabled)
                            if message.incoming, let code = extractCode(message.body) {
                                Button("کپی کد \(code)", systemImage: "doc.on.doc") { UIPasteboard.general.string = code }
                                    .font(.footnote).buttonStyle(.bordered)
                            }
                            HStack(spacing: 6) {
                                Text(message.time, format: .dateTime.month().day().hour().minute())
                                if !message.incoming { Text(statusText(message.status)) }
                            }.font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(message.incoming ? Color(white: 0.14) : accent.opacity(0.25), in: .rect(cornerRadius: 14))
                        if message.incoming { Spacer(minLength: 40) }
                    }
                }
            }.padding()
        }
        .defaultScrollAnchor(.bottom)
        .safeAreaInset(edge: .bottom) {
            HStack {
                TextField("متن پیامک", text: $draft, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...5)
                Button("ارسال", systemImage: "paperplane.fill") {
                    if model.sendSms(to: replyPeer, body: draft) { draft = "" }
                }
                .labelStyle(.iconOnly)
                .disabled(draft.isEmpty || !model.connected)
            }.padding().background(.bar)
        }
        .navigationTitle(model.name(for: peer))
        .onAppear { model.markRead(key) }
        .onChange(of: messages.count) { _, _ in model.markRead(key) }
    }
}

struct ComposeView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var to = ""
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("شماره یا نام مخاطب", text: $to)
                ForEach(Array(model.contacts.search(to).prefix(5).enumerated()), id: \.offset) { _, hit in
                    Button { to = hit.number } label: { VStack(alignment: .leading) { Text(hit.name); Text(hit.number).font(.caption).foregroundStyle(.secondary) } }
                }
                TextField("متن پیامک", text: $text, axis: .vertical).lineLimit(4...10)
                Text("پیامک از سیم‌کارت سامسونگ ارسال می‌شود و هزینه آن با همان خط است.").font(.footnote).foregroundStyle(.secondary)
                if !model.connected { Text("اتصال Wi-Fi برقرار نیست.").foregroundStyle(.orange) }
            }
            .navigationTitle("پیام جدید")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("انصراف") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("ارسال") { if model.sendSms(to: to, body: text) { dismiss() } }
                        .disabled(to.isEmpty || text.isEmpty || !model.connected)
                }
            }
        }
    }
}

struct DialerView: View {
    @EnvironmentObject var model: AppModel
    @State private var number = ""
    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]

    var body: some View {
        List {
            CallControls()
            Section {
                VStack(spacing: 14) {
                    Text(number.isEmpty ? " " : number).font(.system(size: 32, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                    Text(model.contacts.name(for: number) ?? " ").foregroundStyle(accent)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                        ForEach(keys, id: \.self) { key in
                            Button { number += key } label: {
                                Text(key).font(.title).frame(width: 72, height: 72).background(Color(white: 0.16), in: .circle)
                            }.buttonStyle(.plain)
                        }
                    }.environment(\.layoutDirection, .leftToRight)
                    HStack(spacing: 36) {
                        Button("+") { number += "+" }.font(.title)
                        Button { model.dial(number) } label: {
                            Image(systemName: "phone.fill").font(.title).frame(width: 72, height: 72)
                                .background(accent, in: .circle).foregroundStyle(.black)
                        }.disabled(number.isEmpty || !model.connected)
                        Button { if !number.isEmpty { number.removeLast() } } label: { Image(systemName: "delete.left").font(.title2) }
                    }.buttonStyle(.borderless)
                }.frame(maxWidth: .infinity)
            } footer: {
                Text("تماس با سیم‌کارت سامسونگ برقرار می‌شود و صدا روی خود سامسونگ (یا هدست متصل به آن) است.")
            }
            if !model.commandText.isEmpty { Text(model.commandText).font(.footnote) }
        }
        .navigationTitle("شماره‌گیر")
    }
}

struct CallHistoryView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        List(model.data.calls.reversed()) { call in
            Button { model.dial(call.number) } label: {
                HStack {
                    Image(systemName: call.direction == "incoming" ? "phone.arrow.down.left" : "phone.arrow.up.right")
                        .foregroundStyle(call.direction == "incoming" && !call.answered && call.state == "ended" ? .red : accent)
                    VStack(alignment: .leading) {
                        Text(call.number.isEmpty ? "شماره نامشخص" : model.name(for: call.number))
                        Text(describe(call)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(call.time, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(call.number.isEmpty || !model.connected)
        }
        .overlay { if model.data.calls.isEmpty { ContentUnavailableView("تماسی ثبت نشده", systemImage: "phone") } }
        .navigationTitle("تاریخچه تماس")
    }

    private func describe(_ call: CallRecord) -> String {
        if call.state == "ringing" { return "در حال زنگ" }
        if call.state == "offhook" { return "در جریان" }
        if call.direction == "incoming" { return call.answered ? "ورودی، پاسخ داده شد" : "ورودی، بی‌پاسخ یا رد شده" }
        return "خروجی (پاسخ طرف مقابل قابل تشخیص نیست)"
    }
}

struct MoreView: View {
    var body: some View {
        List {
            NavigationLink { ContactsView() } label: { Label("مخاطبین", systemImage: "person.crop.circle") }
            NavigationLink { UssdView() } label: { Label("کد اپراتور (USSD)", systemImage: "number") }
            NavigationLink { ConnectionView() } label: { Label("اتصال دستگاه", systemImage: "link") }
            NavigationLink { NetworkView() } label: { Label("شبکه و هات‌اسپات", systemImage: "personalhotspot") }
            NavigationLink { SettingsView() } label: { Label("تنظیمات", systemImage: "gearshape") }
            NavigationLink { DiagnosticsView() } label: { Label("عیب‌یابی", systemImage: "stethoscope") }
        }.navigationTitle("بیشتر")
    }
}

struct ConnectionView: View {
    @EnvironmentObject var model: AppModel
    @State private var code = ""
    @State private var invalid = false

    var body: some View {
        Form {
            Section("وضعیت") {
                Row(title: "Wi-Fi", value: model.connectionText)
                Row(title: "بلوتوث", value: model.bleText)
            }
            Section {
                TextField("کد ۲۰ حرفی روی سامسونگ", text: $code)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled().environment(\.layoutDirection, .leftToRight)
                Button("جفت‌سازی") { invalid = !model.pair(code: code); if !invalid { code = "" } }.disabled(code.isEmpty)
                if invalid { Text("کد باید ۲۰ حرف باشد.").foregroundStyle(.red) }
                if model.paired { Button("حذف جفت‌سازی و داده‌ها", role: .destructive) { model.unpair() } }
            } header: {
                Text(model.paired ? "جفت شده" : "جفت‌سازی")
            }
            Section {
                TextField("خالی = کشف خودکار", text: $model.host)
                    .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().environment(\.layoutDirection, .leftToRight)
                Button("اتصال دوباره") { model.reconnect() }
                Row(title: "درگاه‌های پیدا شده", value: "\(model.found.count)")
            } header: {
                Text("نشانی IP سامسونگ")
            } footer: {
                Text("اگر کشف خودکار کار نکرد، عدد IP نمایش‌داده‌شده در بخش «اتصال» اپ سامسونگ را اینجا وارد کنید.")
            }
        }.navigationTitle("اتصال دستگاه")
    }
}

final class PathWatcher: ObservableObject {
    @Published var text = "نامشخص"
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            var value = path.status == .satisfied ? "متصل" : "قطع"
            if path.usesInterfaceType(.wifi) { value += "، Wi-Fi" }
            if path.usesInterfaceType(.cellular) { value += "، دیتای موبایل" }
            if path.isExpensive { value += "، شبکه محدود/هات‌اسپات" }
            DispatchQueue.main.async { self?.text = value }
        }
        monitor.start(queue: .global())
    }
    deinit { monitor.cancel() }
}

struct NetworkView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var path = PathWatcher()
    var body: some View {
        Form {
            Section("این آیفون") { Row(title: "شبکه", value: path.text) }
            Section("سامسونگ") {
                Row(title: "اینترنت", value: model.status?.internet.isEmpty == false ? model.status!.internet : "نامشخص یا قطع")
                Row(title: "رومینگ", value: model.status.map { $0.roaming ? "بله" : "خیر" } ?? "نامشخص")
            }
            Section("روشن کردن هات‌اسپات") {
                Text("۱. روی سامسونگ: Settings ← Connections ← Mobile Hotspot and Tethering ← Mobile Hotspot را روشن کنید.")
                Text("۲. روی آیفون: Settings ← Wi-Fi ← نام هات‌اسپات سامسونگ را انتخاب و رمز را وارد کنید.")
                Text("هیچ‌کدام از دو سیستم‌عامل اجازه روشن کردن خودکار هات‌اسپات از این برنامه را نمی‌دهد.").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("شبکه و هات‌اسپات")
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Toggle("هشدار بلوتوث در پس‌زمینه", isOn: Binding(get: { model.bleEnabled }, set: { model.setBle($0) }))
            Toggle("نمایش متن و شماره در اعلان", isOn: $model.previews)
            Button("حذف مخاطبین ذخیره‌شده روی آیفون", role: .destructive) { model.clearContacts() }
            Button("باز کردن مجوزهای برنامه") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Text("برای دریافت هشدار، برنامه را از فهرست برنامه‌های باز با کشیدن به بالا نبندید.").font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("تنظیمات")
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        List {
            Section("وضعیت") {
                Row(title: "آخرین شماره رویداد", value: "\(model.data.gatewaySeq)")
                Row(title: "بلوتوث", value: model.bleText)
                if let s = model.status {
                    Row(title: "دریافت پیامک", value: s.canReceiveSms ? "مجاز" : "غیرمجاز")
                    Row(title: "ارسال پیامک", value: s.canSendSms ? "مجاز" : "غیرمجاز")
                    Row(title: "تشخیص تماس", value: s.canSeeCalls ? "مجاز" : "غیرمجاز")
                    Row(title: "شماره تماس‌گیرنده", value: s.canSeeNumbers ? "مجاز" : "غیرمجاز")
                    Row(title: "شماره‌گیری", value: s.canDial ? "مجاز" : "غیرمجاز")
                    Row(title: "پاسخ و قطع", value: s.canAnswer ? "مجاز" : "غیرمجاز")
                    Row(title: "مخاطبین", value: s.canReadContacts == true ? "مجاز" : "غیرمجاز یا نسخه قدیمی")
                }
            }
            Section("گزارش") { ForEach(Array(model.logLines.enumerated()), id: \.offset) { Text($0.element).font(.caption) } }
        }.navigationTitle("عیب‌یابی")
    }
}

struct ContactsView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""

    private var items: [Contact] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.contacts.items }
        let digits = asciiDigits(q)
        return model.contacts.items.filter {
            $0.name.localizedStandardContains(q) || (!digits.isEmpty && $0.numbers.contains { asciiDigits($0).contains(digits) })
        }
    }

    var body: some View {
        List(items) { contact in
            NavigationLink {
                ContactDetail(contact: contact)
            } label: {
                VStack(alignment: .leading) {
                    Text(contact.name)
                    Text(contact.numbers.first ?? "").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if model.contacts.items.isEmpty {
                ContentUnavailableView("مخاطبی نیست", systemImage: "person.crop.circle",
                                       description: Text("وضعیت: \(model.contactsText). مجوز «مخاطبین» را در اپ سامسونگ بدهید."))
            }
        }
        .searchable(text: $query, prompt: "جستجوی نام یا شماره")
        .navigationTitle("مخاطبین")
    }
}

struct ContactDetail: View {
    @EnvironmentObject var model: AppModel
    let contact: Contact

    var body: some View {
        List(contact.numbers, id: \.self) { number in
            HStack {
                Text(number).environment(\.layoutDirection, .leftToRight)
                Spacer()
                NavigationLink { ThreadView(key: conversationKey(for: number), peer: number) } label: { Image(systemName: "message") }
                    .fixedSize()
                Button { model.dial(number) } label: { Image(systemName: "phone.fill") }
                    .buttonStyle(.borderless).disabled(!model.connected)
            }
        }
        .navigationTitle(contact.name)
    }
}

struct UssdView: View {
    @EnvironmentObject var model: AppModel
    @State private var code = ""

    var body: some View {
        Form {
            Section {
                TextField("مثلاً *140#", text: $code).keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled().environment(\.layoutDirection, .leftToRight)
                Button("ارسال از سامسونگ") { model.sendUssd(code) }.disabled(!model.connected || code.count < 3)
                if !model.commandText.isEmpty { Text(model.commandText).font(.footnote) }
            } footer: {
                Text("کد روی سیم‌کارت سامسونگ اجرا می‌شود و پاسخ اپراتور اینجا می‌آید. کدها به اپراتور بستگی دارد؛ از اپراتور خود بپرسید. روی همه گوشی‌ها پشتیبانی تضمین‌شده نیست.")
            }
            Section("پاسخ‌ها") {
                ForEach(model.data.ussd.reversed()) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(record.code).font(.caption).foregroundStyle(.secondary)
                            Spacer(); Text(record.time, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary) }
                        Text(record.ok ? record.text : "ناموفق: \(record.text)").foregroundStyle(record.ok ? .primary : Color.orange)
                    }
                }
            }
        }.navigationTitle("کد اپراتور")
    }
}
