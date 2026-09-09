import AppKit
import SwiftUI
import Combine
import MeetingCore

final class MeetingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class TransparentHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }
}

/// Every window retains the same model. Presentation changes never touch capture or API tasks.
@MainActor
final class MeetingWindowController: NSObject, NSWindowDelegate {
    let model: MeetingModel
    let fullWindow: NSWindow
    private(set) var panel: MeetingOverlayPanel?
    private(set) var transcriptPanel: MeetingOverlayPanel?
    private var observations: [AnyCancellable] = []
    private var applyingFrame = false

    var visibleWindow: NSWindow { panel?.isVisible == true ? panel! : fullWindow }

    init(model: MeetingModel, fullWindow: NSWindow) {
        self.model = model; self.fullWindow = fullWindow
        super.init()
        fullWindow.delegate = self
        // Settings must make the parent visible before SwiftUI attaches its sheet.
        model.$showSettings.dropFirst().removeDuplicates().sink { [weak self] show in
            guard let self else { return }
            if show { self.present(appearance: self.model.appearance, settings: true) }
            else { DispatchQueue.main.async { [weak self] in self?.presentCurrent() } }
        }.store(in: &observations)
        model.$appearance.dropFirst().removeDuplicates().sink { [weak self] appearance in
            guard let self else { return }
            self.present(appearance: appearance, settings: self.model.showSettings)
        }.store(in: &observations)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.presentCurrent() }.store(in: &observations)
    }

    func presentCurrent() { present(appearance: model.appearance, settings: model.showSettings) }

    func centerPanel() {
        let screen = panel?.screen?.visibleFrame ?? fullWindow.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        var appearance = model.appearance
        appearance.centerX = screen.midX; appearance.topY = screen.midY + appearance.panelSize.height / 2
        model.appearance = appearance
    }

    private func present(appearance: MeetingAppearance, settings: Bool) {
        if appearance.mode == .compact && !settings {
            let panel = makePanelIfNeeded()
            applyFrame(appearance, to: panel)
            // Order out, never close: drafts, the current stream and recording remain alive.
            fullWindow.orderOut(nil)
            if !panel.isVisible { panel.orderFrontRegardless() }
            if appearance.showsTranscript && !appearance.collapsed {
                let transcript = makeTranscriptPanelIfNeeded()
                applyTranscriptFrame(appearance, beside: panel, to: transcript)
                if !transcript.isVisible { transcript.orderFrontRegardless() }
            } else { transcriptPanel?.orderOut(nil) }
        } else {
            panel?.orderOut(nil)
            transcriptPanel?.orderOut(nil)
            if !fullWindow.isVisible {
                fullWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func makePanelIfNeeded() -> MeetingOverlayPanel {
        if let panel { return panel }
        let panel = MeetingOverlayPanel(contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.title = "На встрече · Компактный вид"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.isFloatingPanel = true; panel.hidesOnDeactivate = false; panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .darkAqua)
        let host = TransparentHostingView(rootView: CompactMeetingView(model: model, centerPanel: { [weak self] in
            self?.centerPanel()
        }))
        host.sizingOptions = []
        host.wantsLayer = true; host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host; panel.delegate = self
        self.panel = panel
        return panel
    }

    private func makeTranscriptPanelIfNeeded() -> MeetingOverlayPanel {
        if let transcriptPanel { return transcriptPanel }
        let transcript = MeetingOverlayPanel(contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        transcript.title = "На встрече · Распознавание"
        transcript.isReleasedWhenClosed = false
        transcript.isOpaque = false; transcript.backgroundColor = .clear; transcript.hasShadow = false
        transcript.isFloatingPanel = true; transcript.hidesOnDeactivate = false
        transcript.becomesKeyOnlyIfNeeded = true; transcript.level = .floating
        transcript.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        transcript.appearance = NSAppearance(named: .darkAqua)
        let host = TransparentHostingView(rootView: CompactTranscriptView(model: model))
        host.sizingOptions = []
        host.wantsLayer = true; host.layer?.backgroundColor = NSColor.clear.cgColor
        transcript.contentView = host; transcript.delegate = self
        transcriptPanel = transcript
        return transcript
    }

    private func applyTranscriptFrame(_ appearance: MeetingAppearance, beside panel: NSPanel,
                                      to transcript: NSPanel) {
        let appearance = appearance.normalized
        let savedAnchor = appearance.transcriptCenterX.flatMap { x in appearance.transcriptTopY.map { CGPoint(x: x, y: $0) } }
        let screen = savedAnchor.flatMap { point in
            NSScreen.screens.first { $0.visibleFrame.contains(CGPoint(x: point.x, y: point.y - 50)) }
        } ?? panel.screen ?? fullWindow.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let frame = savedAnchor.map {
            MeetingAppearance.visibleFrame(size: appearance.transcriptPanelSize, topCenter: $0, screen: area)
        } ?? MeetingAppearance.transcriptFrame(size: appearance.transcriptPanelSize, beside: panel.frame, screen: area)
        applyingFrame = true
        defer { applyingFrame = false }
        transcript.minSize = NSSize(width: min(300, area.width), height: min(240, area.height))
        transcript.maxSize = NSSize(width: min(900, area.width), height: min(1000, area.height))
        if transcript.frame != frame { transcript.setFrame(frame, display: true) }
    }

    private func applyFrame(_ appearance: MeetingAppearance, to panel: NSPanel) {
        let appearance = appearance.normalized
        let savedAnchor = appearance.centerX.flatMap { x in appearance.topY.map { CGPoint(x: x, y: $0) } }
        let existingAnchor = panel.frame.width > 0 ? CGPoint(x: panel.frame.midX, y: panel.frame.maxY) : nil
        let anchor = savedAnchor ?? existingAnchor
        let screen = anchor.flatMap { point in
            NSScreen.screens.first { $0.visibleFrame.contains(CGPoint(x: point.x, y: point.y - 50)) }
        } ?? fullWindow.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let target = anchor ?? CGPoint(x: area.midX, y: area.midY + appearance.panelSize.height / 2)
        let frame = MeetingAppearance.visibleFrame(size: appearance.panelSize, topCenter: target, screen: area)
        applyingFrame = true
        defer { applyingFrame = false }
        panel.minSize = appearance.collapsed ? NSSize(width: 104, height: 104) :
            NSSize(width: min(380, area.width), height: min(390, area.height))
        panel.maxSize = appearance.collapsed ? panel.minSize :
            NSSize(width: min(900, area.width), height: min(1000, area.height))
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    func windowDidMove(_ notification: Notification) { rememberFrame(notification) }
    func windowDidResize(_ notification: Notification) { rememberFrame(notification) }

    private func rememberFrame(_ notification: Notification) {
        guard !applyingFrame, let moved = notification.object as? NSWindow else { return }
        var appearance = model.appearance
        if moved === panel {
            appearance.centerX = moved.frame.midX; appearance.topY = moved.frame.maxY
            if !appearance.collapsed {
                appearance.width = moved.frame.width; appearance.height = moved.frame.height
            }
        } else if moved === transcriptPanel {
            appearance.transcriptCenterX = moved.frame.midX; appearance.transcriptTopY = moved.frame.maxY
            appearance.transcriptWidth = moved.frame.width; appearance.transcriptHeight = moved.frame.height
        } else { return }
        if appearance != model.appearance { model.appearance = appearance }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === transcriptPanel { model.appearance.showsTranscript = false; return false }
        if sender === panel { model.appearance.mode = .full; return false }
        // Preserve the app's explicit quit/export-wait flow when closing the full window.
        NSApp.terminate(nil)
        return false
    }
}
