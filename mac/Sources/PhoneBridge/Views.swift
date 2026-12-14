import AppKit
import ServiceManagement
import SwiftUI

/// View state kept in one shared object instead of SwiftUI view state, so the app builds with
/// Apple's Command Line Tools alone (their SwiftUI macro plugin ships only with Xcode).
final class UIState: ObservableObject {
    static let shared = UIState()

    @Published var section: Pane = .home
    @Published var selected: Int?
    @Published var composingNew = false
    @Published var newTo = ""
    @Published var draft = ""
    @Published var search = ""
    @Published var missedOnly = false
    @Published var keypadNumber = ""
    @Published var menuNumber = ""
    @Published var devices: [HandsFree.Device] = []
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var addresses: [String] = []
    @Published var pulse = false
}

// MARK: - Theme

enum Theme {
    static let accent = Color(red: 0.49, green: 0.36, blue: 1.0)
    static let sidebarTop = Color(red: 0.10, green: 0.07, blue: 0.20)
    static let sidebarBottom = Color(red: 0.055, green: 0.04, blue: 0.12)
    static let sidebarCard = Color(red: 0.16, green: 0.12, blue: 0.30)
    static let pill = LinearGradient(colors: [Color(red: 0.56, green: 0.43, blue: 1.0), Color(red: 0.42, green: 0.29, blue: 0.95)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static let panel = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
}

/// A rounded card, the building block of the dashboard.
struct Card<Content: View>: View {
    var title: String? = nil
    var trailing: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = title {
                HStack {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if let trailing = trailing, let action = action {
                        Button(trailing, action: action)
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }
}

struct PaneHeader: View {
    let title: String
    var subtitle: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 22, weight: .bold))
            if !subtitle.isEmpty { Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 10)
    }
}

// MARK: - Shell

enum Pane: String, CaseIterable, Identifiable {
    case home = "Home"
    case messages = "Messages"
    case calls = "Calls"
    case keypad = "Keypad"
    case notifications = "Notifications"
    case settings = "Settings"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: return "square.grid.2x2.fill"
        case .messages: return "message.fill"
        case .calls: return "phone.fill"
        case .keypad: return "circle.grid.3x3.fill"
        case .notifications: return "bell.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var ui = UIState.shared

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(section: $ui.section)
                .frame(width: 228)
            Group {
                switch ui.section {
                case .home: HomeView(section: $ui.section)
                case .messages: MessagesView()
                case .calls: CallsView()
                case .keypad: KeypadView()
                case .notifications: NotificationsView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.vertical, 10)
            .padding(.trailing, 10)
        }
        .background(LinearGradient(colors: [Theme.sidebarTop, Theme.sidebarBottom], startPoint: .top, endPoint: .bottom))
        .ignoresSafeArea()
        .tint(Theme.accent)
        .alert("PhoneBridge", isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.lastError ?? "")
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @Binding var section: Pane

    private func badge(_ p: Pane) -> Int {
        switch p {
        case .notifications: return model.notifs.count
        case .calls: return model.callLog.filter { $0.type == 3 && $0.date > Date().addingTimeInterval(-86400) }.count
        default: return 0
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Theme.pill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text("PhoneBridge").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            }
            .padding(.leading, 6)
            .padding(.top, 44)
            .padding(.bottom, 18)

            ForEach(Pane.allCases) { p in
                row(p)
            }

            Spacer()
            phoneCard
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
    }

    private func row(_ p: Pane) -> some View {
        let selected = p == section
        let count = badge(p)
        return Button {
            section = p
        } label: {
            HStack(spacing: 10) {
                Image(systemName: p.icon).font(.system(size: 13, weight: .semibold)).frame(width: 20)
                Text(p.rawValue).font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.white.opacity(selected ? 0.25 : 0.12), in: Capsule())
                }
            }
            .foregroundStyle(Color.white.opacity(selected ? 1 : 0.68))
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? AnyShapeStyle(Theme.pill) : AnyShapeStyle(Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var batteryFill: AnyShapeStyle {
        model.battery <= 20 && !model.charging ? AnyShapeStyle(Color.red) : AnyShapeStyle(Theme.pill)
    }

    private var phoneCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(model.connected ? Color.green : Color.orange).frame(width: 8, height: 8)
                Text(model.connected ? (model.phoneName.isEmpty ? "Phone" : model.phoneName) : "Phone not connected")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            }
            if model.connected {
                if model.battery >= 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(model.charging ? "Charging" : "Battery")
                            Spacer()
                            Text("\(model.battery)%")
                        }
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.14))
                                Capsule().fill(batteryFill)
                                    .frame(width: geo.size.width * CGFloat(max(4, min(100, model.battery))) / 100)
                            }
                        }
                        .frame(height: 5)
                    }
                }
                Label(ringerText, systemImage: ringerIcon)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                Button { model.findPhone() } label: {
                    Text("Find my phone")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(PressScale())
            } else {
                Text("Open Home and scan the QR code with the phone app.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sidebarCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }

    private var ringerText: String {
        switch model.ringer {
        case "silent": return "Phone is on silent"
        case "vibrate": return "Phone is on vibrate"
        default: return "Ringer is on"
        }
    }

    private var ringerIcon: String {
        switch model.ringer {
        case "silent": return "bell.slash.fill"
        case "vibrate": return "iphone.radiowaves.left.and.right"
        default: return "bell.fill"
        }
    }
}

/// QR code and code text for pairing the phone.
struct PairingCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Card {
            HStack(alignment: .center, spacing: 22) {
                QRView(text: model.pairingLink, side: 170)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Connect your Android phone").font(.system(size: 18, weight: .bold))
                    step(1, "Open PhoneBridge on the phone.")
                    step(2, "Tap Scan QR code and point it here.")
                    step(3, "Both must be on the same Wi-Fi.")
                    HStack(spacing: 8) {
                        Text("Or type the code:").font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(model.code)
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 8) {
            Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(Theme.accent, in: Circle())
            Text(text).font(.system(size: 13))
        }
    }
}

struct QRView: View {
    let text: String
    let side: CGFloat

    var body: some View {
        ZStack {
            if let image = qrImage(text, side: side) {
                Image(nsImage: image).interpolation(.none).resizable()
            } else {
                Color.gray.opacity(0.2)
            }
        }
        .frame(width: side, height: side)
        .padding(10)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @Binding var section: Pane

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : (h < 17 ? "Good afternoon" : "Good evening")
    }

    private var statusLine: String {
        model.connected ? "\(model.phoneName) is connected. Calls and texts will show up here."
                        : "Your phone is not connected yet."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(greeting).font(.system(size: 26, weight: .bold))
                    Text(statusLine).font(.system(size: 13)).foregroundStyle(.secondary)
                }

                if !model.connected { PairingCard() }

                HStack(spacing: 14) {
                    StatCard(title: "Battery", value: model.battery >= 0 && model.connected ? "\(model.battery)%" : "–",
                             icon: model.charging ? "battery.100.bolt" : "battery.75", note: model.charging ? "Charging" : "On battery")
                    StatCard(title: "Sound", value: model.connected ? soundTitle : "–", icon: soundIcon, note: "Phone ringer")
                    StatCard(title: "Missed calls", value: "\(missedToday)", icon: "phone.arrow.down.left", note: "Last 24 hours")
                    StatCard(title: "Notifications", value: "\(model.notifs.count)", icon: "bell.fill", note: "On the phone now")
                }

                HStack(alignment: .top, spacing: 14) {
                    recentCalls
                    recentMessages
                }
            }
            .padding(22)
        }
    }

    private var recentCalls: some View {
        Card(title: "Recent calls", trailing: "See all", action: { section = .calls }) {
            if model.callLog.isEmpty {
                Text("No calls yet").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(model.callLog.prefix(5))) { c in
                HStack(spacing: 10) {
                    Avatar(name: c.name, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.name.isEmpty ? (c.number.isEmpty ? "Unknown" : c.number) : c.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(c.type == 3 ? Color.red : Color.primary).lineLimit(1)
                        Text(c.date.formatted(.relative(presentation: .named)))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { model.dial(c.number) } label: {
                        Image(systemName: "phone.fill").font(.system(size: 12)).foregroundStyle(.white)
                            .frame(width: 28, height: 28).background(Color.green, in: Circle())
                    }
                    .buttonStyle(PressScale())
                    .disabled(c.number.isEmpty)
                }
            }
        }
    }

    private var recentMessages: some View {
        Card(title: "Recent messages", trailing: "See all", action: { section = .messages }) {
            if model.conversations.isEmpty {
                Text("No messages yet").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(model.conversations.prefix(5))) { c in
                HStack(spacing: 10) {
                    Avatar(name: c.title, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(c.last?.body ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                }
            }
        }
    }

    private var missedToday: Int {
        model.callLog.filter { $0.type == 3 && $0.date > Date().addingTimeInterval(-86400) }.count
    }

    private var soundTitle: String {
        switch model.ringer {
        case "silent": return "Silent"
        case "vibrate": return "Vibrate"
        default: return "Ring"
        }
    }

    private var soundIcon: String {
        switch model.ringer {
        case "silent": return "bell.slash.fill"
        case "vibrate": return "iphone.radiowaves.left.and.right"
        default: return "bell.fill"
        }
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    let note: String

    var body: some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(value).font(.system(size: 22, weight: .bold))
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }
}

struct Avatar: View {
    let name: String
    var size: CGFloat = 36

    private var initials: String {
        let words = name.split(separator: " ").filter { $0.first?.isLetter == true }
        let letters = words.prefix(2).compactMap { $0.first }.map { String($0).uppercased() }
        return letters.joined()
    }

    private var colors: [Color] {
        let palette: [[Color]] = [
            [Color(red: 0.56, green: 0.43, blue: 1.0), Color(red: 0.40, green: 0.27, blue: 0.93)],
            [Color(red: 0.30, green: 0.62, blue: 1.0), Color(red: 0.18, green: 0.42, blue: 0.90)],
            [Color(red: 1.0, green: 0.56, blue: 0.40), Color(red: 0.93, green: 0.36, blue: 0.36)],
            [Color(red: 0.24, green: 0.78, blue: 0.62), Color(red: 0.12, green: 0.58, blue: 0.52)],
            [Color(red: 0.96, green: 0.45, blue: 0.72), Color(red: 0.78, green: 0.30, blue: 0.70)],
        ]
        if initials.isEmpty { return [Color.gray.opacity(0.55), Color.gray.opacity(0.85)] }
        var sum = 0
        for scalar in name.unicodeScalars { sum += Int(scalar.value) }
        return palette[sum % palette.count]
    }

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            if initials.isEmpty {
                Image(systemName: "person.fill").font(.system(size: size * 0.46)).foregroundStyle(.white)
            } else {
                Text(initials).font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 38)).foregroundStyle(.secondary)
            Text(title).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Messages

struct MessagesView: View {
    @ObservedObject private var ui = UIState.shared
    @EnvironmentObject var model: AppModel

    private var filtered: [Conversation] {
        guard !ui.search.isEmpty else { return model.conversations }
        return model.conversations.filter {
            $0.title.localizedCaseInsensitiveContains(ui.search) || $0.address.contains(ui.search)
                || ($0.last?.body.localizedCaseInsensitiveContains(ui.search) ?? false)
        }
    }

    private var current: Conversation? {
        model.conversations.first { $0.id == ui.selected }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    TextField("Search", text: $ui.search).textFieldStyle(.roundedBorder)
                    Button {
                        ui.composingNew = true
                        ui.selected = nil
                        ui.newTo = ""
                    } label: { Image(systemName: "square.and.pencil") }
                        .help("New message")
                }
                .padding(10)
                List(selection: $ui.selected) {
                    ForEach(filtered) { c in
                        HStack(spacing: 10) {
                            Avatar(name: c.title)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(c.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Spacer()
                                    if let d = c.last?.date {
                                        Text(d.formatted(.relative(presentation: .named)))
                                            .font(.system(size: 11)).foregroundStyle(.secondary)
                                    }
                                }
                                Text(c.last?.body ?? "").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .padding(.vertical, 4)
                        .tag(Optional(c.id))
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
            .frame(width: 290)

            Divider()

            VStack(spacing: 0) {
                if ui.composingNew {
                    HStack {
                        Text("To:").foregroundStyle(.secondary)
                        TextField("Phone number", text: $ui.newTo).textFieldStyle(.plain)
                    }
                    .padding(12)
                    Divider()
                    suggestions
                    Spacer()
                    composer(to: ui.newTo)
                } else if let c = current {
                    HStack {
                        Avatar(name: c.title, size: 30)
                        VStack(alignment: .leading) {
                            Text(c.title).font(.headline)
                            if c.title != c.address { Text(c.address).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Button { model.dial(c.address) } label: { Image(systemName: "phone.fill") }
                            .help("Call")
                    }
                    .padding(10)
                    Divider()
                    thread(c)
                    composer(to: c.address)
                } else {
                    EmptyState(icon: "message", title: model.conversations.isEmpty ? "No messages yet" : "Select a conversation")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: ui.selected) { value in
            if value != nil { ui.composingNew = false }
        }
    }

    @ViewBuilder private var suggestions: some View {
        let q = ui.newTo.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            let digits = q.filter { $0.isNumber }
            let matches = model.contacts.filter { c in
                c.name.localizedCaseInsensitiveContains(q) || (!digits.isEmpty && c.number.filter { $0.isNumber }.contains(digits))
            }.prefix(6)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(matches)) { c in
                    Button {
                        ui.newTo = c.number
                    } label: {
                        HStack {
                            Avatar(name: c.name, size: 26)
                            Text(c.name)
                            Spacer()
                            Text(c.number).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func thread(_ c: Conversation) -> some View {
        let key = phoneKey(c.address)
        let items = c.messages + model.pending.filter { phoneKey($0.address) == key }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(items) { m in
                        Bubble(message: m).id(m.id)
                    }
                }
                .padding(14)
            }
            .onAppear { if let id = items.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
            .onChange(of: items.last?.id) { last in
                if let id = last { withAnimation { proxy.scrollTo(id, anchor: .bottom) } }
            }
        }
    }

    private func composer(to address: String) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Text message", text: $ui.draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onSubmit { send(to: address) }
            Button { send(to: address) } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 26))
            }
            .buttonStyle(.plain)
            .foregroundStyle(ui.draft.isEmpty || address.isEmpty ? Color.secondary : Theme.accent)
            .disabled(ui.draft.isEmpty || address.isEmpty)
        }
        .padding(10)
    }

    private func send(to address: String) {
        let to = address.trimmingCharacters(in: .whitespaces)
        guard !to.isEmpty, !ui.draft.isEmpty else { return }
        model.sendSMS(to: to, body: ui.draft)
        ui.draft = ""
        if ui.composingNew {
            ui.composingNew = false
            ui.selected = model.conversations.first { phoneKey($0.address) == phoneKey(to) }?.id
        }
    }
}

struct Bubble: View {
    let message: SMS

    var body: some View {
        HStack {
            if message.outgoing { Spacer(minLength: 60) }
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 2) {
                Text(message.body)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .foregroundStyle(message.outgoing ? Color.white : Color.primary)
                    .background(message.outgoing ? Theme.accent : Color.gray.opacity(0.22),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .opacity(message.pending ? 0.55 : 1)
                Text(message.pending ? "Sending…" : message.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            if !message.outgoing { Spacer(minLength: 60) }
        }
    }
}

// MARK: - Calls

struct CallsView: View {
    @ObservedObject private var ui = UIState.shared
    @EnvironmentObject var model: AppModel

    private var shown: [CallEntry] {
        ui.missedOnly ? model.callLog.filter { $0.type == 3 } : model.callLog
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PaneHeader(title: "Calls", subtitle: "Tap the green button to call back from your phone")
                Picker("", selection: $ui.missedOnly) {
                    Text("All").tag(false)
                    Text("Missed").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .padding(.trailing, 22)
            }
            if shown.isEmpty {
                EmptyState(icon: "phone", title: ui.missedOnly ? "No missed calls" : "No recent calls")
            } else {
                List(shown) { c in
                    HStack(spacing: 12) {
                        Avatar(name: c.name)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name.isEmpty ? (c.number.isEmpty ? "Unknown" : c.number) : c.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(c.type == 3 ? Color.red : Color.primary)
                            HStack(spacing: 4) {
                                Image(systemName: icon(c.type))
                                Text(label(c))
                            }
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(c.date.formatted(.relative(presentation: .named)))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        Button { model.dial(c.number) } label: {
                            Image(systemName: "phone.fill").font(.system(size: 12)).foregroundStyle(.white)
                                .frame(width: 30, height: 30).background(Color.green, in: Circle())
                        }
                        .buttonStyle(PressScale())
                        .disabled(c.number.isEmpty)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func icon(_ type: Int) -> String {
        switch type {
        case 1: return "phone.arrow.down.left"
        case 2: return "phone.arrow.up.right"
        default: return "phone.down"
        }
    }

    private func label(_ c: CallEntry) -> String {
        let kind: String
        switch c.type {
        case 1: kind = "Incoming"
        case 2: kind = "Outgoing"
        case 3: kind = "Missed"
        case 5: kind = "Declined"
        default: kind = "Call"
        }
        guard c.duration > 0 else { return kind }
        return "\(kind) · \(c.duration / 60)m \(c.duration % 60)s"
    }
}

// MARK: - Keypad

struct DialKey: Identifiable {
    let id: String
    let letters: String
}

struct KeypadView: View {
    @ObservedObject private var ui = UIState.shared
    @EnvironmentObject var model: AppModel
    private let keys: [DialKey] = [
        DialKey(id: "1", letters: ""), DialKey(id: "2", letters: "ABC"), DialKey(id: "3", letters: "DEF"),
        DialKey(id: "4", letters: "GHI"), DialKey(id: "5", letters: "JKL"), DialKey(id: "6", letters: "MNO"),
        DialKey(id: "7", letters: "PQRS"), DialKey(id: "8", letters: "TUV"), DialKey(id: "9", letters: "WXYZ"),
        DialKey(id: "*", letters: ""), DialKey(id: "0", letters: "+"), DialKey(id: "#", letters: ""),
    ]

    private var matches: [Contact] {
        let q = ui.keypadNumber.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(model.contacts.prefix(8)) }
        let digits = q.filter { $0.isNumber }
        let found = model.contacts.filter { c in
            if c.name.localizedCaseInsensitiveContains(q) { return true }
            if digits.isEmpty { return false }
            return c.number.filter { $0.isNumber }.contains(digits)
        }
        return Array(found.prefix(8))
    }

    private var subtitle: String {
        model.connected ? "The call is placed from \(model.phoneName)" : "Connect your phone to place calls"
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Keypad", subtitle: subtitle)
            HStack(alignment: .top, spacing: 28) {
                pad.padding(20)
                contactsCard.frame(width: 300)
            }
            .padding(.horizontal, 22)
            Spacer(minLength: 0)
        }
    }

    private var pad: some View {
        VStack(spacing: 14) {
            TextField("Name or number", text: $ui.keypadNumber)
                .textFieldStyle(.plain)
                .font(.system(size: 26, weight: .medium))
                .multilineTextAlignment(.center)
                .frame(width: 270, height: 44)
                .onSubmit { call() }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(70), spacing: 16), count: 3), spacing: 12) {
                ForEach(keys) { key in
                    Button { ui.keypadNumber.append(key.id) } label: {
                        VStack(spacing: 0) {
                            Text(key.id).font(.system(size: 24, weight: .regular))
                            Text(key.letters).font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                                .frame(height: 10)
                        }
                        .frame(width: 70, height: 70)
                        .background(Color.primary.opacity(0.07), in: Circle())
                        .contentShape(Circle())
                    }
                    .buttonStyle(PressScale())
                }
            }
            HStack(spacing: 22) {
                Color.clear.frame(width: 44, height: 44)
                Button(action: call) {
                    Image(systemName: "phone.fill").font(.system(size: 24)).foregroundStyle(.white)
                        .frame(width: 70, height: 70)
                        .background(Color.green.opacity(ui.keypadNumber.isEmpty ? 0.4 : 1), in: Circle())
                }
                .buttonStyle(PressScale())
                .disabled(ui.keypadNumber.isEmpty)
                Button { if !ui.keypadNumber.isEmpty { ui.keypadNumber.removeLast() } } label: {
                    Image(systemName: "delete.left").font(.system(size: 20)).frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var contactsCard: some View {
        Card(title: ui.keypadNumber.isEmpty ? "Contacts" : "Matching contacts") {
            if matches.isEmpty {
                Text(model.contacts.isEmpty ? "Contacts appear here once the phone is connected" : "No matching contact")
                    .foregroundStyle(.secondary).font(.callout)
            }
            ForEach(matches) { c in
                Button { model.dial(c.number) } label: {
                    HStack {
                        Avatar(name: c.name, size: 30)
                        VStack(alignment: .leading) {
                            Text(c.name).font(.system(size: 13, weight: .medium))
                            Text(c.number).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "phone.fill").foregroundStyle(.green)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func call() {
        let q = ui.keypadNumber.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        // A typed name calls the first matching contact; anything else is dialled as typed.
        if q.contains(where: { $0.isLetter }), let first = matches.first {
            model.dial(first.number)
        } else {
            model.dial(q)
        }
        ui.keypadNumber = ""
    }
}

// MARK: - Notifications

struct NotificationsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
        PaneHeader(title: "Notifications", subtitle: "What is on your phone right now")
        if model.notifs.isEmpty {
            EmptyState(icon: "bell", title: "No notifications from your phone")
        } else {
            List {
                ForEach(model.notifs) { n in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(n.app.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                                Text(n.time.formatted(.relative(presentation: .named)))
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            if !n.title.isEmpty { Text(n.title).font(.system(size: 13, weight: .semibold)) }
                            if !n.text.isEmpty { Text(n.text).font(.system(size: 12)).lineLimit(4) }
                        }
                        Spacer()
                        Button { model.dismiss(n) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless)
                            .help("Dismiss on the phone too")
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject private var ui = UIState.shared
    @EnvironmentObject var model: AppModel
    @ObservedObject private var handsFree = AppModel.shared.handsFree

    var body: some View {
        Form {
            SwiftUI.Section("Pair your phone") {
                HStack(spacing: 18) {
                    QRView(text: model.pairingLink, side: 130)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.code).font(.system(size: 22, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                        Button("New code") { model.regenerateCode() }
                    }
                }
                Text("In PhoneBridge on the phone tap Scan QR code and point it at this square, or type the code. Both devices must be on the same Wi-Fi. A new code disconnects the phone until you scan again.")
                    .font(.callout).foregroundStyle(.secondary)
                LabeledContent("Status", value: model.connected ? "Connected to \(model.phoneName)" : "Waiting for the phone")
                LabeledContent("This Mac's address", value: ui.addresses.isEmpty ? "No network" : ui.addresses.joined(separator: ", "))
            }

            SwiftUI.Section("Talk on the Mac (Bluetooth)") {
                Picker("Phone", selection: Binding(
                    get: { model.bluetoothAddress },
                    set: { model.connectBluetooth($0) }
                )) {
                    Text("Automatic").tag("")
                    ForEach(ui.devices) { d in Text(d.name).tag(d.id) }
                }
                LabeledContent("Bluetooth", value: handsFree.status)
                if handsFree.connected {
                    HStack {
                        Button("Move call audio to Mac") { handsFree.audioToMac() }
                        Button("Move call audio to phone") { handsFree.audioToPhone() }
                    }
                }
                Text("To talk on the Mac, pair the phone once in System Settings → Bluetooth. PhoneBridge then finds it by itself. Without Bluetooth, calls are still answered and dialled from the Mac, but you talk on the phone.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            SwiftUI.Section("General") {
                Toggle("Show phone app notifications on this Mac", isOn: $model.mirrorNotifs)
                Toggle("Open PhoneBridge when I log in", isOn: $ui.launchAtLogin)
                    .onChange(of: ui.launchAtLogin) { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            model.lastError = "Could not change the login setting: \(error.localizedDescription)"
                        }
                    }
                HStack {
                    Button("Sync now") { model.refresh() }.disabled(!model.connected)
                    Button("Find my phone") { model.findPhone() }.disabled(!model.connected)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear {
            ui.devices = handsFree.pairedDevices()
            ui.addresses = localIPv4Addresses()
        }
    }
}

func localIPv4Addresses() -> [String] {
    var result: [String] = []
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0 else { return [] }
    defer { freeifaddrs(ifaddr) }
    var pointer = ifaddr
    while let p = pointer {
        let flags = Int32(p.pointee.ifa_flags)
        if let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
           flags & IFF_LOOPBACK == 0, flags & IFF_UP != 0 {
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                result.append(String(cString: host))
            }
        }
        pointer = p.pointee.ifa_next
    }
    return result
}
