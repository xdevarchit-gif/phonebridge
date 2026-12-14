import AppKit
import SwiftUI
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var callPanel: CallPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
        callPanel = CallPanelController(model: AppModel.shared)
        if Bundle.main.bundleIdentifier != nil {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    // Keep running in the menu bar when the window is closed, so calls still come through.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

@main
struct PhoneBridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        Window("PhoneBridge", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 940, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 700)

        MenuBarExtra {
            MenuBarView().environmentObject(model)
        } label: {
            Image(systemName: model.call != nil ? "phone.fill" : (model.connected ? "iphone" : "iphone.slash"))
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarView: View {
    @ObservedObject private var ui = UIState.shared
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(model.connected ? Color.green : Color.orange).frame(width: 9, height: 9)
                Text(model.connected ? (model.phoneName.isEmpty ? "Phone connected" : model.phoneName) : "Phone not connected")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if model.connected && model.battery >= 0 {
                    Text("\(model.battery)%").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if model.connected && model.ringer != "normal" {
                    Image(systemName: "bell.slash.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            if let call = model.call {
                HStack {
                    VStack(alignment: .leading) {
                        Text(call.title).font(.headline)
                        Text(call.state == "ringing" ? "Incoming call" : (call.state == "dialing" ? "Calling…" : "On call"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if call.state == "ringing" {
                        Button("Answer") { model.answer() }.tint(.green).buttonStyle(.borderedProminent)
                    }
                    Button(call.state == "ringing" ? "Decline" : "End") { model.hangUp() }
                        .tint(.red).buttonStyle(.borderedProminent)
                }
            } else {
                HStack {
                    TextField("Dial a number", text: $ui.menuNumber)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.dial(ui.menuNumber); ui.menuNumber = "" }
                    Button {
                        model.dial(ui.menuNumber); ui.menuNumber = ""
                    } label: { Image(systemName: "phone.fill") }
                        .tint(.green).buttonStyle(.borderedProminent)
                        .disabled(ui.menuNumber.isEmpty)
                }
            }

            Divider()
            Button("Open PhoneBridge") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Find my phone") { model.findPhone() }.disabled(!model.connected)
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain)
        .padding(14)
        .frame(width: 300)
    }
}
