import SwiftUI
import AppKit

struct ScanSignal: Equatable {
    enum Result { case scanning, success, failure }
    var title: String
    var detail: String
    var progress: Double
    var result: Result = .scanning
}

@MainActor
final class ScanPanel {
    private let window: NSPanel
    private let host = NSHostingView(rootView: SignalView(signal: nil))
    private var dismissal: Task<Void, Never>?

    init() {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 350, height: 76),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.contentView = host
    }

    func show(_ signal: ScanSignal) {
        dismissal?.cancel()
        guard NSApp.isActive, let screen = NSApp.keyWindow?.screen ?? NSScreen.main else {
            hide()
            return
        }
        host.rootView = SignalView(signal: signal)
        let frame = screen.visibleFrame
        window.setFrameTopLeftPoint(NSPoint(x: frame.midX - window.frame.width / 2, y: frame.maxY - 12))
        window.orderFront(nil)
        if signal.result != .scanning {
            dismissal = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.hide()
            }
        }
    }

    func hide() {
        dismissal?.cancel()
        window.orderOut(nil)
        host.rootView = SignalView(signal: nil)
    }
}

private struct SignalView: View {
    let signal: ScanSignal?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let signal {
            let color: Color = signal.result == .scanning ? .cyan : signal.result == .success ? .mint : .orange
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(color.opacity(0.15), lineWidth: 3)
                    Circle().trim(from: 0, to: signal.progress)
                        .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: signal.result == .scanning ? "viewfinder" :
                            signal.result == .success ? "checkmark" : "exclamationmark")
                        .font(.system(size: 16, weight: .semibold))
                }
                .frame(width: 38, height: 38)
                .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(signal.title).font(.headline).foregroundStyle(color)
                    Text(signal.detail).font(.callout).foregroundStyle(.white).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(width: 350, height: 76)
            .background(Color(red: 0.045, green: 0.072, blue: 0.11), in: RoundedRectangle(cornerRadius: 21))
            .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(color.opacity(0.38)))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.23), value: signal)
        }
    }
}
