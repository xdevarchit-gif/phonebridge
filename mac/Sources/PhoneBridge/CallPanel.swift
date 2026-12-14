import AppKit
import Combine
import SwiftUI

/// The floating call banner in the top-right corner, shown over every app and space.
final class CallPanelController {
    private let panel: NSPanel
    private var cancellable: AnyCancellable?

    init(model: AppModel) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 96),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: CallBanner().environmentObject(model))

        cancellable = model.$call
            .receive(on: DispatchQueue.main)
            .sink { [weak self] call in
                if call != nil { self?.show() } else { self?.panel.orderOut(nil) }
            }
    }

    private func show() {
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - panel.frame.width - 16, y: f.maxY - panel.frame.height - 12))
        }
        panel.orderFrontRegardless()
    }
}

struct CallBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Avatar(name: model.call?.title ?? "", size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.call?.title ?? "").font(.system(size: 16, weight: .semibold)).lineLimit(1)
                subtitle.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if model.call?.state == "ringing" {
                roundButton("phone.down.fill", .red) { model.hangUp() }
                roundButton("phone.fill", .green) { model.answer() }
            } else {
                roundButton("phone.down.fill", .red) { model.hangUp() }
            }
        }
        .padding(.horizontal, 16)
        .frame(width: 360, height: 96)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    @ViewBuilder private var subtitle: some View {
        if let call = model.call {
            switch call.state {
            case "ringing":
                Text(call.name.isEmpty ? "Incoming call · \(model.phoneName)" : "\(call.number) · \(model.phoneName)")
            case "dialing":
                Text("Calling…")
            default:
                TimelineView(.periodic(from: call.since, by: 1)) { ctx in
                    let s = max(0, Int(ctx.date.timeIntervalSince(call.since)))
                    Text(String(format: "%02d:%02d", s / 60, s % 60)).monospacedDigit()
                }
            }
        }
    }

    private func roundButton(_ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(color, in: Circle())
        }
        .buttonStyle(.plain)
    }
}
