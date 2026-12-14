import CryptoKit
import Foundation
import Network

/// Listens on the local network (advertised with Bonjour) for the Android app.
/// Frames are 4-byte big-endian length + AES-GCM sealed JSON.
final class BridgeServer {
    static let port: UInt16 = 47821

    var onConnect: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onMessage: (([String: Any]) -> Void)?

    private let queue = DispatchQueue(label: "phonebridge.server")
    private var listener: NWListener?
    private var conn: NWConnection?
    private var buffer = Data()
    private var authed = false
    private var key = BridgeCrypto.key(from: "")

    func setCode(_ code: String) {
        queue.async {
            self.key = BridgeCrypto.key(from: code)
            self.conn?.cancel()
        }
    }

    func start() {
        queue.async { self.listen() }
    }

    func kick() {
        queue.async { self.conn?.cancel() }
    }

    private func listen() {
        listener?.cancel()
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 20
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: BridgeServer.port),
              let l = try? NWListener(using: params, on: port) else {
            queue.asyncAfter(deadline: .now() + 5) { self.listen() }
            return
        }
        l.service = NWListener.Service(name: nil, type: "_phonebridge._tcp")
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.queue.asyncAfter(deadline: .now() + 5) { self?.listen() }
            }
        }
        l.start(queue: queue)
        listener = l
    }

    private func accept(_ c: NWConnection) {
        conn?.cancel()
        conn = c
        buffer = Data()
        authed = false
        c.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .failed, .cancelled:
                if self.conn === c { self.drop() }
            default:
                break
            }
        }
        c.start(queue: queue)
        receive(c)
    }

    private func drop() {
        let wasAuthed = authed
        conn = nil
        authed = false
        buffer = Data()
        if wasAuthed { DispatchQueue.main.async { self.onDisconnect?() } }
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, error in
            guard let self = self, self.conn === c else { return }
            if let data = data, !data.isEmpty {
                self.buffer.append(data)
                if !self.drain(c) { return }
            }
            if done || error != nil {
                c.cancel()
                return
            }
            self.receive(c)
        }
    }

    /// Returns false if the connection was rejected.
    private func drain(_ c: NWConnection) -> Bool {
        while buffer.count >= 4 {
            let len = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard len > 0, len < 16_000_000 else { c.cancel(); return false }
            guard buffer.count >= 4 + len else { break }
            let frame = Data(buffer.dropFirst(4).prefix(len))
            buffer = Data(buffer.dropFirst(4 + len))
            guard let plain = BridgeCrypto.open(frame, key: key),
                  let obj = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any] else {
                // Wrong pairing code (or not our phone): refuse.
                c.cancel()
                return false
            }
            if !authed {
                authed = true
                DispatchQueue.main.async { self.onConnect?() }
            }
            DispatchQueue.main.async { self.onMessage?(obj) }
        }
        return true
    }

    func send(_ obj: [String: Any]) {
        queue.async {
            guard self.authed, let c = self.conn,
                  let json = try? JSONSerialization.data(withJSONObject: obj),
                  let sealed = BridgeCrypto.seal(json, key: self.key) else { return }
            var header = UInt32(sealed.count).bigEndian
            var out = Data(bytes: &header, count: 4)
            out.append(sealed)
            c.send(content: out, completion: .contentProcessed { _ in })
        }
    }
}
