import AppKit
import Combine
import SwiftUI

/// What the banner is showing. It keeps the last call for a moment after it ends,
/// so the banner can say "Call ended" and slide away instead of vanishing.
final class BannerState: ObservableObject {
    @Published var call: CallInfo?
    @Published var ended = false
}

/// The floating call banner in the top-right corner, shown over every app and space.
final class CallPanelController {
    private let panel: NSPanel
    private let state = BannerState()
    private weak var model: AppModel?
    private var cancellable: AnyCancellable?
    private var visible = false
    private var hideWork: DispatchWorkItem?
    private let size = NSSize(width: 348, height: 86)

    init(model: AppModel) {
        self.model = model
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(
            rootView: CallBanner().environmentObject(model).environmentObject(state)
        )

        cancellable = model.$call
            .receive(on: DispatchQueue.main)
            .sink { [weak self] call in self?.update(call) }
    }

    private func update(_ call: CallInfo?) {
        hideWork?.cancel()
        hideWork = nil
        if let call = call {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                state.call = call
                state.ended = false
            }
            slideIn()
        } else if visible {
            withAnimation(.easeInOut(duration: 0.2)) { state.ended = true }
            let work = DispatchWorkItem { [weak self] in self?.slideOut() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
        }
    }

    private func restingFrame() -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let f = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return NSRect(x: f.maxX - size.width - 8, y: f.maxY - size.height - 4, width: size.width, height: size.height)
    }

    private func slideIn() {
        guard !visible else { return }
        visible = true
        let end = restingFrame()
        var start = end
        start.origin.x += 60
        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.38
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func slideOut() {
        guard visible else { return }
        visible = false
        var end = panel.frame
        end.origin.x += 60
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self, !self.visible else { return }
            self.panel.orderOut(nil)
            self.state.call = nil
            self.state.ended = false
        })
    }
}

/// Moving bars shown while a call is connected, like the voice indicator on an iPhone call.
/// It is an animation that shows the call is live; it does not measure the real sound level.
struct VoiceBars: View {
    var color: Color = .green

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule()
                        .fill(color)
                        .frame(width: 2.5, height: VoiceBars.height(t, i))
                }
            }
            .frame(width: 24, height: 18)
        }
    }

    static func height(_ t: Double, _ i: Int) -> CGFloat {
        let a = sin(t * 7.0 + Double(i) * 1.3)
        let b = sin(t * 11.0 + Double(i) * 2.1)
        let v = (a * 0.6 + b * 0.4 + 1.0) / 2.0
        return CGFloat(4.0 + v * 13.0)
    }
}

struct CallBanner: View {
    @ObservedObject private var ui = UIState.shared
    @ObservedObject private var handsFree = AppModel.shared.handsFree
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var state: BannerState

    private var ringing: Bool { state.call?.state == "ringing" && !state.ended }
    private var active: Bool { state.call?.state == "active" && !state.ended }
    private let red = Color(red: 1.0, green: 0.27, blue: 0.23)
    private let green = Color(red: 0.19, green: 0.82, blue: 0.35)

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if ringing {
                    Circle().stroke(green.opacity(0.55), lineWidth: 2)
                        .frame(width: 42, height: 42)
                        .scaleEffect(ui.pulse ? 1.3 : 1)
                        .opacity(ui.pulse ? 0 : 0.9)
                }
                Avatar(name: state.call?.title ?? "", size: 40)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 2) {
                Text(state.call?.title ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                subtitle
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)

            if active {
                VoiceBars(color: green)
                if handsFree.connected {
                    circleButton(handsFree.audioOnMac ? "laptopcomputer" : "iphone", Color.white.opacity(0.18)) {
                        if handsFree.audioOnMac { handsFree.audioToPhone() } else { handsFree.audioToMac() }
                    }
                    .help(handsFree.audioOnMac ? "Talking on this Mac. Click to move the call to the phone." : "Talking on the phone. Click to talk on this Mac.")
                }
            }
            if !state.ended {
                circleButton("phone.down.fill", red) { model.hangUp() }
                if ringing {
                    circleButton("phone.fill", green) { model.answer() }
                }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(width: 332, height: 64)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.45))
            }
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.35), radius: 9, y: 4)
        .environment(\.colorScheme, .dark)
        .frame(width: 348, height: 86)
        .onAppear { startPulse() }
        .onChange(of: ringing) { _ in startPulse() }
    }

    private func startPulse() {
        ui.pulse = false
        guard ringing else { return }
        withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { ui.pulse = true }
    }

    private var place: String {
        if handsFree.audioOnMac { return "on this Mac" }
        return "on " + (model.phoneName.isEmpty ? "the phone" : model.phoneName)
    }

    @ViewBuilder private var subtitle: some View {
        if state.ended {
            Text("Call ended")
        } else if let call = state.call {
            let phone = model.phoneName.isEmpty ? "your phone" : model.phoneName
            switch call.state {
            case "ringing":
                Text(call.name.isEmpty ? "Incoming call · from \(phone)" : "\(call.number) · from \(phone)")
            case "dialing":
                Text("Calling from \(phone)…")
            default:
                TimelineView(.periodic(from: call.since, by: 1)) { ctx in
                    let s = max(0, Int(ctx.date.timeIntervalSince(call.since)))
                    Text(String(format: "%02d:%02d", s / 60, s % 60) + " · " + place)
                        .monospacedDigit()
                }
            }
        }
    }

    private func circleButton(_ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(color, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
    }
}

/// Buttons that shrink a little while pressed.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
