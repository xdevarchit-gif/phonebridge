import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI
import UserNotifications

struct SMS: Identifiable, Equatable {
    let id: Int
    let address: String
    let name: String
    let body: String
    let date: Date
    let type: Int          // 1 = received, anything else = sent by you
    let thread: Int
    var pending = false
    var outgoing: Bool { type != 1 }
}

struct Conversation: Identifiable {
    let id: Int
    let address: String
    let title: String
    let messages: [SMS]    // oldest first
    var last: SMS? { messages.last }
}

struct Contact: Identifiable, Hashable {
    let id: String
    let name: String
    let number: String
}

struct CallEntry: Identifiable {
    let id: Int
    let number: String
    let name: String
    let type: Int          // 1 incoming, 2 outgoing, 3 missed, 5 rejected
    let date: Date
    let duration: Int
}

struct PhoneNotif: Identifiable {
    let id: String
    let app: String
    let title: String
    let text: String
    let time: Date
}

struct CallInfo: Equatable {
    var state: String      // ringing, dialing, active
    var number: String
    var name: String
    var since: Date
    var outgoing = false
    var title: String { name.isEmpty ? (number.isEmpty ? "Unknown caller" : number) : name }
}

func phoneKey(_ number: String) -> String {
    let digits = number.filter { $0.isNumber }
    return digits.count > 10 ? String(digits.suffix(10)) : digits
}

/// A soft repeating chime for incoming calls, made in memory so the app needs no sound file.
enum Ringtone {
    static let sound: NSSound? = {
        let rate = 44100.0
        let notes: [(Double, Double)] = [
            (880.0, 0.0), (1108.73, 0.15), (1318.51, 0.30), (1760.0, 0.45),
            (1318.51, 0.85), (1760.0, 1.0),
        ]
        let total = Int(rate * 2.8)
        var samples = [Double](repeating: 0, count: total)
        for note in notes {
            let freq = note.0
            let first = Int(note.1 * rate)
            let length = Int(0.8 * rate)
            for i in 0..<length {
                let idx = first + i
                if idx >= total { break }
                let t = Double(i) / rate
                let env = min(1.0, t / 0.004) * exp(-t * 5.5)
                samples[idx] += (sin(2.0 * Double.pi * freq * t) * 0.26 + sin(4.0 * Double.pi * freq * t) * 0.05) * env
            }
        }
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append(Data("RIFF".utf8)); u32(UInt32(36 + total * 2))
        data.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(44100); u32(88200); u16(2); u16(16)
        data.append(Data("data".utf8)); u32(UInt32(total * 2))
        for s in samples {
            let clipped = max(-1.0, min(1.0, s))
            u16(UInt16(bitPattern: Int16(clipped * 32767.0)))
        }
        let sound = NSSound(data: data)
        sound?.loops = true
        return sound
    }()
}

/// A sharp QR code image for the pairing link.
func qrImage(_ text: String, side: CGFloat) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage, output.extent.width > 0 else { return nil }
    let scale = side * 2 / output.extent.width
    let scaled = output.samplingNearest().transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let rep = NSCIImageRep(ciImage: scaled)
    let image = NSImage(size: NSSize(width: side, height: side))
    image.addRepresentation(rep)
    return image
}

/// Everything the Mac knows about the phone. All changes happen on the main thread.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var code: String
    @Published var connected = false
    @Published var phoneName = ""
    @Published var battery = -1
    @Published var charging = false
    @Published var ringer = "normal"
    @Published var sims: [String] = []
    /// -1 = let the phone use its default SIM, otherwise the SIM slot index.
    @Published var simChoice: Int {
        didSet { UserDefaults.standard.set(simChoice, forKey: "simChoice") }
    }

    @Published var conversations: [Conversation] = []
    @Published var pending: [SMS] = []
    @Published var contacts: [Contact] = []
    @Published var callLog: [CallEntry] = []
    @Published var notifs: [PhoneNotif] = []
    @Published var call: CallInfo?
    @Published var lastError: String?

    @Published var mirrorNotifs: Bool {
        didSet { UserDefaults.standard.set(mirrorNotifs, forKey: "mirrorNotifs") }
    }
    @Published var bluetoothAddress: String {
        didSet { UserDefaults.standard.set(bluetoothAddress, forKey: "bluetoothAddress") }
    }

    let server = BridgeServer()
    let handsFree = HandsFree()

    private var names: [String: String] = [:]
    private var knownSMS = Set<Int>()
    private var smsPrimed = false
    private var lastSeen = Date()
    private var pingTimer: Timer?
    private var dialTimer: Timer?
    /// True when this call was answered or dialled on the Mac, so its sound should come to the Mac.
    private var wantsMacAudio = false
    private var phoneBluetoothName = ""
    private var pendingID = -1
    private var started = false

    private init() {
        let d = UserDefaults.standard
        if let saved = d.string(forKey: "code"), !saved.isEmpty {
            code = saved
        } else {
            let fresh = BridgeCrypto.newCode()
            d.set(fresh, forKey: "code")
            code = fresh
        }
        simChoice = d.object(forKey: "simChoice") as? Int ?? -1
        mirrorNotifs = d.object(forKey: "mirrorNotifs") as? Bool ?? true
        bluetoothAddress = d.string(forKey: "bluetoothAddress") ?? ""
    }

    func start() {
        guard !started else { return }
        started = true
        server.onConnect = { [weak self] in
            self?.connected = true
            self?.lastSeen = Date()
        }
        server.onDisconnect = { [weak self] in
            self?.connected = false
            if self?.handsFree.connected != true { self?.setCall(nil) }
        }
        server.onMessage = { [weak self] msg in self?.handle(msg) }
        server.setCode(code)
        server.start()

        pingTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            guard let self = self, self.connected else { return }
            if Date().timeIntervalSince(self.lastSeen) > 45 { self.server.kick() } else { self.server.send(["t": "ping"]) }
        }

        // Bluetooth is the fallback source of call events when Wi-Fi is not connected.
        handsFree.onIncoming = { [weak self] number in
            guard let self = self, !self.connected else { return }
            self.setCall(CallInfo(state: "ringing", number: number, name: self.name(for: number), since: Date()))
        }
        handsFree.onCallActive = { [weak self] active in
            guard let self = self, !self.connected else { return }
            if active {
                var c = self.call ?? CallInfo(state: "active", number: "", name: "", since: Date())
                if c.state != "active" { c.state = "active"; c.since = Date() }
                self.setCall(c)
            } else {
                self.setCall(nil)
            }
        }
        ensureBluetooth()
    }

    // MARK: helpers

    private func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
    private func str(_ v: Any?) -> String { v as? String ?? "" }
    private func date(_ v: Any?) -> Date { Date(timeIntervalSince1970: ((v as? NSNumber)?.doubleValue ?? 0) / 1000) }

    func name(for number: String) -> String {
        let k = phoneKey(number)
        return k.isEmpty ? "" : (names[k] ?? "")
    }

    /// The link the phone reads from the QR code: pairing code plus every address of this Mac.
    var pairingLink: String {
        let hosts = localIPv4Addresses().joined(separator: ",")
        return "phonebridge://pair?c=\(BridgeCrypto.normalize(code))&h=\(hosts)&p=\(BridgeServer.port)"
    }

    private func setCall(_ new: CallInfo?) {
        call = new
        if new?.state != "dialing" {
            dialTimer?.invalidate()
            dialTimer = nil
        }
        if new?.state == "ringing" {
            if Ringtone.sound?.isPlaying != true { Ringtone.sound?.play() }
        } else {
            Ringtone.sound?.stop()
        }
        if new == nil {
            wantsMacAudio = false
        } else {
            // Have the Bluetooth link ready before the call is answered.
            ensureBluetooth()
            if new?.state == "active" && wantsMacAudio { moveAudioToMac() }
        }
    }

    /// Connects to the phone over Bluetooth (needed for talking on the Mac). The phone is picked
    /// automatically from the Mac's paired Bluetooth devices unless one was chosen in Settings.
    func ensureBluetooth() {
        if handsFree.connected || handsFree.connecting { return }
        var address = bluetoothAddress
        if address.isEmpty {
            let paired = handsFree.pairedDevices()
            let wanted = phoneBluetoothName.lowercased()
            let brand = phoneName.split(separator: " ").first.map { String($0).lowercased() } ?? ""
            let model = phoneName.split(separator: " ").last.map { String($0).lowercased() } ?? ""
            let match = paired.first { !wanted.isEmpty && $0.name.lowercased() == wanted }
                ?? paired.first { !model.isEmpty && $0.name.lowercased().contains(model) }
                ?? paired.first { !brand.isEmpty && $0.name.lowercased().contains(brand) }
            address = match?.id ?? ""
        }
        if !address.isEmpty { handsFree.connect(address: address) }
    }

    private func moveAudioToMac() {
        // The phone needs a moment after the call connects before it accepts the request.
        for delay in [0.3, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, self.wantsMacAudio, self.call?.state == "active",
                      self.handsFree.connected, !self.handsFree.audioOnMac else { return }
                self.handsFree.audioToMac()
            }
        }
    }

    private func notify(title: String, subtitle: String = "", body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }

    // MARK: phone -> Mac

    private func handle(_ msg: [String: Any]) {
        lastSeen = Date()
        switch str(msg["t"]) {
        case "hello":
            phoneName = str(msg["device"])
            phoneBluetoothName = str(msg["btname"])
            applyStatus(msg)
            ensureBluetooth()
            server.send(["t": "welcome", "name": Host.current().localizedName ?? "Mac"])
        case "status":
            applyStatus(msg)
        case "contacts":
            let items = msg["items"] as? [[String: Any]] ?? []
            var map: [String: String] = [:]
            contacts = items.enumerated().map { i, c in
                let n = str(c["name"]), num = str(c["number"])
                if map[phoneKey(num)] == nil { map[phoneKey(num)] = n }
                return Contact(id: "\(i)|\(num)", name: n, number: num)
            }
            names = map
        case "sms_list":
            applySMS(msg["items"] as? [[String: Any]] ?? [])
        case "call_log":
            callLog = (msg["items"] as? [[String: Any]] ?? []).map {
                CallEntry(id: int($0["id"]), number: str($0["number"]), name: str($0["name"]),
                          type: int($0["type"]), date: date($0["date"]), duration: int($0["duration"]))
            }
        case "call":
            let state = str(msg["state"])
            if state == "idle" {
                setCall(nil)
            } else {
                let number = str(msg["number"]).isEmpty ? (call?.number ?? "") : str(msg["number"])
                var n = str(msg["name"])
                if n.isEmpty { n = name(for: number) }
                let since = call?.state == state ? (call?.since ?? Date()) : Date()
                let out = (msg["outgoing"] as? Bool) ?? (call?.outgoing ?? false)
                setCall(CallInfo(state: state, number: number, name: n, since: since, outgoing: out))
            }
        case "notif":
            let n = PhoneNotif(id: str(msg["key"]), app: str(msg["app"]), title: str(msg["title"]),
                               text: str(msg["text"]), time: date(msg["time"]))
            let isNew = !notifs.contains { $0.id == n.id && $0.text == n.text }
            notifs.removeAll { $0.id == n.id }
            notifs.insert(n, at: 0)
            if notifs.count > 200 { notifs.removeLast(notifs.count - 200) }
            if mirrorNotifs && isNew { notify(title: n.app, subtitle: n.title, body: n.text) }
        case "notif_removed":
            notifs.removeAll { $0.id == str(msg["key"]) }
        case "sms_sent":
            if (msg["ok"] as? Bool) == false { pending.removeAll() }
        case "dial_ok":
            break
        case "error":
            lastError = str(msg["message"])
            if call?.state == "dialing" { setCall(nil) }
        default:
            break
        }
    }

    private func applyStatus(_ msg: [String: Any]) {
        battery = int(msg["battery"])
        charging = (msg["charging"] as? Bool) ?? false
        ringer = str(msg["ringer"])
        if let list = msg["sims"] as? [String] {
            sims = list
            if simChoice >= list.count { simChoice = -1 }
        }
    }

    private func applySMS(_ items: [[String: Any]]) {
        let all = items.map {
            SMS(id: int($0["id"]), address: str($0["address"]), name: str($0["name"]), body: str($0["body"]),
                date: date($0["date"]), type: int($0["type"]), thread: int($0["thread"]))
        }
        // Tell the user about texts that arrived since the last sync.
        if smsPrimed {
            for m in all where !m.outgoing && !knownSMS.contains(m.id) {
                notify(title: m.name.isEmpty ? m.address : m.name, body: m.body)
            }
        }
        knownSMS = Set(all.map { $0.id })
        smsPrimed = true

        pending.removeAll { p in
            all.contains { $0.outgoing && $0.body == p.body && $0.date > p.date.addingTimeInterval(-10) }
        }

        let groups = Dictionary(grouping: all, by: { $0.thread })
        conversations = groups.map { thread, msgs in
            let sorted = msgs.sorted { $0.date < $1.date }
            let address = sorted.last?.address ?? ""
            var title = sorted.last(where: { !$0.name.isEmpty })?.name ?? ""
            if title.isEmpty { title = name(for: address) }
            if title.isEmpty { title = address }
            return Conversation(id: thread, address: address, title: title, messages: sorted)
        }
        .sorted { ($0.last?.date ?? .distantPast) > ($1.last?.date ?? .distantPast) }
    }

    // MARK: Mac -> phone

    func dial(_ raw: String) {
        let number = raw.trimmingCharacters(in: .whitespaces)
        guard !number.isEmpty else { return }
        if connected {
            server.send(["t": "dial", "number": number])
        } else if !handsFree.dial(number) {
            lastError = "Your phone is not connected. Open PhoneBridge on the phone and check it says Connected."
            return
        }
        wantsMacAudio = true
        setCall(CallInfo(state: "dialing", number: number, name: name(for: number), since: Date(), outgoing: true))
        // If the phone never reports the call, stop showing "Calling…" and say why.
        dialTimer?.invalidate()
        dialTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            guard let self = self, self.call?.state == "dialing" else { return }
            self.setCall(nil)
            self.lastError = "The phone did not start the call. Unlock the phone once and check PhoneBridge there has the Phone permission."
        }
    }

    func answer() {
        if connected { server.send(["t": "answer"]) } else { _ = handsFree.accept() }
        // Show the change at once; the phone confirms a moment later.
        wantsMacAudio = true
        if var c = call, c.state == "ringing" {
            c.state = "active"
            c.since = Date()
            setCall(c)
        }
    }

    func hangUp() {
        if connected { server.send(["t": "hangup"]) } else { _ = handsFree.end() }
        setCall(nil)
    }

    func sendSMS(to address: String, body: String) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, !text.isEmpty else { return }
        guard connected else { lastError = "Your phone is not connected."; return }
        server.send(["t": "send_sms", "address": address, "body": text])
        pendingID -= 1
        pending.append(SMS(id: pendingID, address: address, name: "", body: text, date: Date(), type: 2, thread: 0, pending: true))
    }

    func dismiss(_ n: PhoneNotif) {
        notifs.removeAll { $0.id == n.id }
        server.send(["t": "dismiss_notif", "key": n.id])
    }

    func findPhone() { server.send(["t": "find_phone"]) }
    func refresh() { server.send(["t": "sync"]) }

    func regenerateCode() {
        code = BridgeCrypto.newCode()
        UserDefaults.standard.set(code, forKey: "code")
        server.setCode(code)
    }

    func connectBluetooth(_ address: String) {
        bluetoothAddress = address
        if address.isEmpty { handsFree.disconnect(); ensureBluetooth() } else { handsFree.connect(address: address) }
    }
}
