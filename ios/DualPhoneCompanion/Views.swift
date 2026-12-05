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
                if let call = model.data.calls.last { Text(call.number.isEmpty ? "شماره نامشخص" : call.number).font(.title2) }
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

    private var threads: [SmsMessage] {
        Dictionary(grouping: model.data.messages, by: \.peer)
            .compactMap { $0.value.max { $0.time < $1.time } }
            .sorted { $0.time > $1.time }
    }

    var body: some View {
        List(threads) { last in
            NavigationLink {
                ThreadView(peer: last.peer)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(last.peer).font(.headline)
                        Spacer()
                        Text(last.time, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(last.body).lineLimit(2).foregroundStyle(.secondary)
                }
            }
        }
        .overlay { if threads.isEmpty { ContentUnavailableView("پیامکی نیست", systemImage: "message") } }
        .navigationTitle("پیام‌ها")
        .toolbar { Button("پیام جدید", systemImage: "square.and.pencil") { composing = true } }
        .sheet(isPresented: $composing) { ComposeView() }
    }
}

private func statusText(_ status: String) -> String {
    ["pending": "در انتظار درگاه", "queued": "در صف ارسال", "sent": "ارسال شد", "delivered": "تحویل شد",
     "failed": "ناموفق", "unknown": "نامشخص؛ قبل از ارسال دوباره بررسی کنید"][status] ?? status
}

struct ThreadView: View {
    @EnvironmentObject var model: AppModel
    let peer: String
    @State private var draft = ""

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(model.data.messages.filter { $0.peer == peer }.sorted { $0.time < $1.time }) { message in
                    HStack {
                        if !message.incoming { Spacer(minLength: 40) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(message.body).textSelection(.enabled)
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
                    if model.sendSms(to: peer, body: draft) { draft = "" }
                }
                .labelStyle(.iconOnly)
                .disabled(draft.isEmpty || !model.connected)
            }.padding().background(.bar)
        }
        .navigationTitle(peer)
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
                TextField("شماره گیرنده", text: $to).keyboardType(.phonePad)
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
                        Text(call.number.isEmpty ? "شماره نامشخص" : call.number)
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
                }
            }
            Section("گزارش") { ForEach(Array(model.logLines.enumerated()), id: \.offset) { Text($0.element).font(.caption) } }
        }.navigationTitle("عیب‌یابی")
    }
}
