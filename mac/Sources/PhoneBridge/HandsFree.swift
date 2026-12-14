import Foundation
import IOBluetooth

/// Makes the Mac act as a Bluetooth hands-free device for the phone, so call audio
/// (speaker + microphone) runs through the Mac. Pair the phone in System Settings → Bluetooth first.
final class HandsFree: NSObject, ObservableObject, IOBluetoothHandsFreeDeviceDelegate {
    struct Device: Identifiable, Hashable {
        let id: String      // Bluetooth address
        let name: String
    }

    @Published var status = "Not connected"
    @Published var connected = false
    @Published var audioOnMac = false
    private(set) var connecting = false

    var onIncoming: ((String) -> Void)?
    var onCallActive: ((Bool) -> Void)?

    private var device: IOBluetoothHandsFreeDevice?

    func pairedDevices() -> [Device] {
        let list = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return list.compactMap { d in
            guard let address = d.addressString else { return nil }
            return Device(id: address, name: d.name ?? address)
        }
    }

    func connect(address: String) {
        disconnect()
        guard !address.isEmpty, let bt = IOBluetoothDevice(addressString: address) else {
            status = "Phone not found — pair it in Bluetooth settings"
            return
        }
        status = "Connecting…"
        connecting = true
        device = IOBluetoothHandsFreeDevice(device: bt, delegate: self)
        device?.connect()
        // Give up quietly if the phone does not answer, so a later call can try again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.connecting = false }
    }

    func disconnect() {
        device?.disconnect()
        device = nil
        connecting = false
        connected = false
        audioOnMac = false
        status = "Not connected"
    }

    func dial(_ number: String) -> Bool {
        guard connected, let d = device else { return false }
        d.dialNumber(number)
        return true
    }

    func accept() -> Bool {
        guard connected, let d = device else { return false }
        d.acceptCall()
        return true
    }

    func end() -> Bool {
        guard connected, let d = device else { return false }
        d.endCall()
        return true
    }

    func audioToMac() { device?.transferAudioToComputer() }
    func audioToPhone() { device?.transferAudioToPhone() }

    // MARK: IOBluetoothHandsFreeDelegate

    func handsFree(_ device: IOBluetoothHandsFree!, connected status: NSNumber!) {
        DispatchQueue.main.async {
            let ok = (status?.intValue ?? -1) == 0
            self.connecting = false
            self.connected = ok
            self.status = ok ? "Connected — calls will use this Mac's speaker and microphone" : "Could not connect (error \(status?.intValue ?? -1))"
        }
    }

    func handsFree(_ device: IOBluetoothHandsFree!, disconnected status: NSNumber!) {
        DispatchQueue.main.async {
            self.connected = false
            self.audioOnMac = false
            self.status = "Not connected"
        }
    }

    func handsFree(_ device: IOBluetoothHandsFree!, scoConnectionOpened status: NSNumber!) {
        DispatchQueue.main.async { self.audioOnMac = true }
    }

    func handsFree(_ device: IOBluetoothHandsFree!, scoConnectionClosed status: NSNumber!) {
        DispatchQueue.main.async { self.audioOnMac = false }
    }

    // MARK: IOBluetoothHandsFreeDeviceDelegate

    func handsFree(_ device: IOBluetoothHandsFreeDevice!, incomingCallFrom number: String!) {
        let n = number ?? ""
        DispatchQueue.main.async { self.onIncoming?(n) }
    }

    func handsFree(_ device: IOBluetoothHandsFreeDevice!, isCallActive: NSNumber!) {
        let active = (isCallActive?.intValue ?? 0) != 0
        DispatchQueue.main.async { self.onCallActive?(active) }
    }
}
