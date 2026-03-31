import AppKit
import SwiftUI

final class CapsulePanel: NSPanel {

    private var hostingView: NSHostingView<CapsuleContentView>?
    private var visualEffectView: NSVisualEffectView?

    private var currentLevel: CGFloat = 0
    private var currentText: String = ""
    private var currentStatus: CapsuleContentView.CapsuleStatus = .recording

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: style,
            backing: backingStoreType,
            defer: flag
        )
    }

    convenience init() {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 56),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        hidesOnDeactivate = false

        setupContent()
    }

    private func setupContent() {
        // Transparent container — the window itself must draw nothing
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 56))
        container.wantsLayer = true
        container.layer?.backgroundColor = .clear

        // Visual effect with rounded corners
        let effectView = NSVisualEffectView(frame: container.bounds)
        effectView.material = .hudWindow
        effectView.state = .active
        effectView.blendingMode = .behindWindow
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 28
        effectView.layer?.masksToBounds = true
        effectView.autoresizingMask = [.width, .height]
        self.visualEffectView = effectView

        // SwiftUI content
        let content = CapsuleContentView(level: currentLevel, text: currentText, status: currentStatus)
        let hosting = NSHostingView(rootView: content)
        hosting.frame = effectView.bounds
        hosting.autoresizingMask = [.width, .height]
        self.hostingView = hosting

        effectView.addSubview(hosting)
        container.addSubview(effectView)
        self.contentView = container
    }

    private func refreshContent() {
        let content = CapsuleContentView(level: currentLevel, text: currentText, status: currentStatus)
        hostingView?.rootView = content
    }

    // MARK: - Public API

    func updateLevel(_ level: CGFloat) {
        currentLevel = level
        refreshContent()
    }

    func updateText(_ text: String) {
        currentText = text
        refreshContent()
        resizeToFitText()
    }

    func updateStatus(_ status: CapsuleContentView.CapsuleStatus) {
        currentStatus = status
        refreshContent()
    }

    func showAnimated() {
        guard let screen = NSScreen.main else { return }

        // Position at bottom center, 80px from bottom
        let screenFrame = screen.visibleFrame
        let panelWidth = frame.width
        let x = screenFrame.origin.x + (screenFrame.width - panelWidth) / 2
        let y = screenFrame.origin.y + 80
        setFrameOrigin(NSPoint(x: x, y: y))

        // Start at 80% scale and transparent
        alphaValue = 0
        setFrame(
            NSRect(
                x: frame.origin.x + frame.width * 0.1,
                y: frame.origin.y + frame.height * 0.1,
                width: frame.width * 0.8,
                height: frame.height * 0.8
            ),
            display: false
        )

        orderFront(nil)

        // Animate to full size
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.35
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1
            let fullWidth = max(frame.width / 0.8, 240)
            let newX = screenFrame.origin.x + (screenFrame.width - fullWidth) / 2
            let newY = screenFrame.origin.y + 80
            self.animator().setFrame(
                NSRect(x: newX, y: newY, width: fullWidth, height: 56),
                display: true
            )
        })
    }

    func hideAnimated(completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0
            let shrunkWidth = frame.width * 0.8
            let shrunkHeight = frame.height * 0.8
            self.animator().setFrame(
                NSRect(
                    x: frame.origin.x + (frame.width - shrunkWidth) / 2,
                    y: frame.origin.y + (frame.height - shrunkHeight) / 2,
                    width: shrunkWidth,
                    height: shrunkHeight
                ),
                display: true
            )
        }, completionHandler: { [weak self] in
            self?.orderOut(nil)
            completion?()
        })
    }

    // MARK: - Width resizing

    private func resizeToFitText() {
        let font = NSFont.systemFont(ofSize: 14, weight: .medium)
        let displayText: String
        switch currentStatus {
        case .recording:
            displayText = currentText.isEmpty ? "Listening..." : currentText
        case .recognizing:
            displayText = "Recognizing..."
        case .refining:
            displayText = "Refining..."
        }

        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = (displayText as NSString).size(withAttributes: attributes)
        let textWidth = ceil(textSize.width)

        // 104 = waveform (44) + leading padding (16) + spacing (12) + trailing padding (16) + extra (16)
        let totalWidth = min(max(textWidth + 104, 200), 600)

        guard let screen = NSScreen.main else { return }
        let screenFrame = screen.visibleFrame
        let newX = screenFrame.origin.x + (screenFrame.width - totalWidth) / 2
        let newY = frame.origin.y

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.animator().setFrame(
                NSRect(x: newX, y: newY, width: totalWidth, height: 56),
                display: true
            )
        }
    }
}
