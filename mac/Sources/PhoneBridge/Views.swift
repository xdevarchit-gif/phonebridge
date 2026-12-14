import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Shell

enum Pane: String, CaseIterable, Identifiable {
    case messages = "Messages"
    case calls = "Calls"
    case keypad = "Keypad"
    case notifications = "Notifications"
    case settings = "Settings"

    var id: String { rawValue }
    var icon: String {
        switch self {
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
    @State private var section: Pane? = .messages

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(Pane.allCases) { s in
                    Label(s.rawValue, systemImage: s.icon)
                        .badge(s == .notifications ? model.notifs.count : 0)
                        .tag(Optional(s))
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) {
                PhoneStatusView().padding(12)
            }
        } detail: {
            Group {
                if !model.connected && model.conversations.isEmpty && section != .settings {
                    WelcomeView { section = .settings }
                } else {
                    switch section ?? .messages {
                    case .messages: MessagesView()
                    case .calls: CallsView()
                    case .keypad: KeypadView()
                    case .notifications: NotificationsView()
                    case .settings: SettingsView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    var openSettings: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "iphone.radiowaves.left.and.right")
                .font(.system(size: 52)).foregroundStyle(.tint)
            Text("Connect your Android phone").font(.title2.bold())
            Text("Install PhoneBridge on the phone, join the same Wi-Fi as this Mac, and type this code there:")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 380)
            Text(model.code)
                .font(.system(size: 30, weight: .semibold, design: .monospaced))
                .textSelection(.enabled)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Button("Connection settings", action: openSettings)
        }
        .padding(40)
    }
}

struct PhoneStatusView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(model.connected ? Color.green : Color.orange).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.connected ? (model.phoneName.isEmpty ? "Phone" : model.phoneName) : "Phone not connected")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if model.connected {
                    HStack(spacing: 6) {
                        if model.battery >= 0 {
                            Label("\(model.battery)%", systemImage: model.charging ? "battery.100.bolt" : "battery.75")
                        }
                        if model.ringer == "silent" {
                            Label("Silent", systemImage: "bell.slash.fill")
                        } else if model.ringer == "vibrate" {
                            Label("Vibrate", systemImage: "iphone.radiowaves.left.and.right")
                        }
                    }
                    .font(.system(size: 11)).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                }
            }
            Spacer(minLength: 0)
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

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color.gray.opacity(0.55), Color.gray.opacity(0.85)],
                                         startPoint: .top, endPoint: .bottom))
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
    @EnvironmentObject var model: AppModel
    @State private var selected: Int?
    @State private var composingNew = false
    @State private var newTo = ""
    @State private var draft = ""
    @State private var search = ""

    private var filtered: [Conversation] {
        guard !search.isEmpty else { return model.conversations }
        return model.conversations.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.address.contains(search)
                || ($0.last?.body.localizedCaseInsensitiveContains(search) ?? false)
        }
    }

    private var current: Conversation? {
        model.conversations.first { $0.id == selected }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                    Button {
                        composingNew = true
                        selected = nil
                        newTo = ""
                    } label: { Image(systemName: "square.and.pencil") }
                        .help("New message")
                }
                .padding(10)
                List(selection: $selected) {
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
            }
            .frame(width: 290)

            Divider()

            VStack(spacing: 0) {
                if composingNew {
                    HStack {
                        Text("To:").foregroundStyle(.secondary)
                        TextField("Phone number", text: $newTo).textFieldStyle(.plain)
                    }
                    .padding(12)
                    Divider()
                    suggestions
                    Spacer()
                    composer(to: newTo)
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
        .onChange(of: selected) { value in
            if value != nil { composingNew = false }
        }
    }

    @ViewBuilder private var suggestions: some View {
        let q = newTo.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            let digits = q.filter { $0.isNumber }
            let matches = model.contacts.filter { c in
                c.name.localizedCaseInsensitiveContains(q) || (!digits.isEmpty && c.number.filter { $0.isNumber }.contains(digits))
            }.prefix(6)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(matches)) { c in
                    Button {
                        newTo = c.number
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
            TextField("Text message", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onSubmit { send(to: address) }
            Button { send(to: address) } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 26))
            }
            .buttonStyle(.plain)
            .foregroundStyle(draft.isEmpty || address.isEmpty ? Color.secondary : Color.accentColor)
            .disabled(draft.isEmpty || address.isEmpty)
        }
        .padding(10)
    }

    private func send(to address: String) {
        let to = address.trimmingCharacters(in: .whitespaces)
        guard !to.isEmpty, !draft.isEmpty else { return }
        model.sendSMS(to: to, body: draft)
        draft = ""
        if composingNew {
            composingNew = false
            selected = model.conversations.first { phoneKey($0.address) == phoneKey(to) }?.id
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
                    .background(message.outgoing ? Color.accentColor : Color.gray.opacity(0.22),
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
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.callLog.isEmpty {
            EmptyState(icon: "phone", title: "No recent calls")
        } else {
            List(model.callLog) { c in
                HStack(spacing: 12) {
                    Avatar(name: c.name.isEmpty ? "" : c.name)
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
                        Image(systemName: "phone.fill").foregroundStyle(.green)
                    }
                    .buttonStyle(.borderless)
                    .disabled(c.number.isEmpty)
                }
                .padding(.vertical, 4)
            }
            .listStyle(.inset)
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

struct KeypadView: View {
    @EnvironmentObject var model: AppModel
    @State private var number = ""
    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]

    private var matches: [Contact] {
        let q = number.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let digits = q.filter { $0.isNumber }
        return Array(model.contacts.filter {
            $0.name.localizedCaseInsensitiveContains(q) || (!digits.isEmpty && $0.number.filter { $0.isNumber }.contains(digits))
        }.prefix(6))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 40) {
            VStack(spacing: 16) {
                TextField("Name or number", text: $number)
                    .textFieldStyle(.plain)
                    .font(.system(size: 26, weight: .medium))
                    .multilineTextAlignment(.center)
                    .frame(width: 280)
                    .onSubmit { call() }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(72), spacing: 16), count: 3), spacing: 14) {
                    ForEach(keys, id: \.self) { k in
                        Button { number.append(k) } label: {
                            Text(k).font(.system(size: 26, weight: .regular))
                                .frame(width: 72, height: 72)
                                .background(.quaternary, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 24) {
                    Color.clear.frame(width: 44, height: 44)
                    Button(action: call) {
                        Image(systemName: "phone.fill").font(.system(size: 26)).foregroundStyle(.white)
                            .frame(width: 72, height: 72).background(Color.green, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(number.isEmpty)
                    Button { if !number.isEmpty { number.removeLast() } } label: {
                        Image(systemName: "delete.left").font(.system(size: 20)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Contacts").font(.headline)
                if matches.isEmpty {
                    Text(number.isEmpty ? "Type a name or number" : "No matching contact")
                        .foregroundStyle(.secondary).font(.callout)
                }
                ForEach(matches) { c in
                    Button { model.dial(c.number) } label: {
                        HStack {
                            Avatar(name: c.name, size: 30)
                            VStack(alignment: .leading) {
                                Text(c.name)
                                Text(c.number).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "phone.fill").foregroundStyle(.green)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 260, alignment: .leading)
        }
        .padding(30)
    }

    private func call() {
        let q = number.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        // A typed name calls the first matching contact; anything else is dialled as typed.
        if q.contains(where: { $0.isLetter }), let first = matches.first {
            model.dial(first.number)
        } else {
            model.dial(q)
        }
        number = ""
    }
}

// MARK: - Notifications

struct NotificationsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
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
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var handsFree = AppModel.shared.handsFree
    @State private var devices: [HandsFree.Device] = []
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var addresses = localIPv4Addresses()

    var body: some View {
        Form {
            SwiftUI.Section("Pair your phone") {
                HStack {
                    Text(model.code).font(.system(size: 24, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button("New code") { model.regenerateCode() }
                }
                Text("Type this code in PhoneBridge on your Android phone. Both devices must be on the same Wi-Fi. A new code disconnects the phone until you enter it there.")
                    .font(.callout).foregroundStyle(.secondary)
                LabeledContent("Status", value: model.connected ? "Connected to \(model.phoneName)" : "Waiting for the phone")
                LabeledContent("This Mac's address", value: addresses.isEmpty ? "No network" : addresses.joined(separator: ", "))
            }

            SwiftUI.Section("Talk on the Mac (Bluetooth)") {
                Picker("Phone", selection: Binding(
                    get: { model.bluetoothAddress },
                    set: { model.connectBluetooth($0) }
                )) {
                    Text("Off — talk on the phone").tag("")
                    ForEach(devices) { d in Text(d.name).tag(d.id) }
                }
                LabeledContent("Bluetooth", value: handsFree.status)
                if handsFree.connected {
                    HStack {
                        Button("Move call audio to Mac") { handsFree.audioToMac() }
                        Button("Move call audio to phone") { handsFree.audioToPhone() }
                    }
                }
                Text("First pair the phone with this Mac in System Settings → Bluetooth, then pick it here. Without this, calls are answered and dialled from the Mac but you talk on the phone itself.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            SwiftUI.Section("General") {
                Toggle("Show phone app notifications on this Mac", isOn: $model.mirrorNotifs)
                Toggle("Open PhoneBridge when I log in", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { on in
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
        .onAppear {
            devices = handsFree.pairedDevices()
            addresses = localIPv4Addresses()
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
