import AppKit
import MeetingCore

@MainActor
enum OverlayCheck {
    static func run(controller: MeetingWindowController) async throws {
        print("OVERLAY_CHECK_START")
        let model = controller.model
        guard model.isDemo else { throw failure("This check requires a synthetic meeting") }
        model.state = .listening; model.status = "Слушаю · проверка интерфейса"
        model.apiKey = "overlay-test-key"
        model.manualQuestion = "Не терять набранный вопрос"
        let transcript = model.store.lines
        let messageID = UUID()
        model.answerHistory.begin(id: messageID, question: "Тест переключения")
        model.answerHistory.append("Первая часть.", to: messageID)
        model.answering = true

        model.appearance.mode = .compact
        try await settle()
        guard let panel = controller.panel else { throw failure("No overlay panel") }
        try require(panel.isVisible && !controller.fullWindow.isVisible, "Full-to-compact switch")
        try require(!panel.isOpaque && panel.backgroundColor.alphaComponent == 0, "Transparent native window")
        try require(panel.level == .floating && !panel.hidesOnDeactivate && panel.canBecomeKey,
            "Overlay remains visible and accepts text input")
        let expanded = panel.frame
        model.appearance.collapsed = true
        try await settle()
        try require(panel.frame.size == NSSize(width: 104, height: 104), "Collapse to circle")
        try require(abs(panel.frame.midX - expanded.midX) < 1 && abs(panel.frame.maxY - expanded.maxY) < 1,
            "Collapse keeps the circle in place")
        model.appearance.collapsed = false
        try await settle()
        try require(panel.frame == expanded, "Expansion restores the panel size and position")

        model.appearance.width = 430; model.appearance.height = 620
        model.appearance.showsTranscript = true; model.appearance.backgroundOpacity = 0.4
        try await settle()
        try require(panel.frame.width == 430, "Live panel width setting")
        guard let transcriptPanel = controller.transcriptPanel else { throw failure("No separate transcript panel") }
        try require(transcriptPanel !== panel && transcriptPanel.isVisible, "Transcript is in a separate visible window")
        try require(!transcriptPanel.isOpaque && transcriptPanel.backgroundColor.alphaComponent == 0 &&
            transcriptPanel.level == .floating && !transcriptPanel.hidesOnDeactivate && transcriptPanel.canBecomeKey,
            "Transcript transparency, floating level, and text selection")
        try require(descendant(HeaderDragView.self, in: transcriptPanel.contentView) != nil, "Transcript header can drag its window")
        let area = transcriptPanel.screen!.visibleFrame
        try require(area.contains(transcriptPanel.frame), "Transcript remains inside its display")
        let transcriptPosition = NSPoint(x: min(area.maxX - transcriptPanel.frame.width,
            max(area.minX, transcriptPanel.frame.minX + 20)), y: max(area.minY, transcriptPanel.frame.minY - 15))
        transcriptPanel.setFrameOrigin(transcriptPosition)
        transcriptPanel.setContentSize(NSSize(width: 340, height: 320))
        try await settle()
        let savedTranscriptFrame = transcriptPanel.frame
        try require(model.appearance.transcriptCenterX == transcriptPanel.frame.midX &&
            model.appearance.transcriptTopY == transcriptPanel.frame.maxY &&
            model.appearance.transcriptPanelSize == transcriptPanel.frame.size, "Transcript remembers its independent frame")
        try require(!controller.windowShouldClose(transcriptPanel), "Transcript close uses hide instead of termination")
        try await settle()
        try require(!transcriptPanel.isVisible && !model.appearance.showsTranscript && model.state == .listening && model.answering,
            "Closing transcript preserves the meeting and current answer")
        model.appearance.showsTranscript = true
        try await settle()
        try require(controller.transcriptPanel === transcriptPanel && transcriptPanel.isVisible &&
            transcriptPanel.frame == savedTranscriptFrame, "Reopening restores the same transcript panel")
        model.appearance.collapsed = true
        try await settle()
        try require(!transcriptPanel.isVisible && model.appearance.showsTranscript, "Collapse hides transcript without resetting its preference")
        model.appearance.collapsed = false
        try await settle()
        try require(transcriptPanel.isVisible && transcriptPanel.frame == savedTranscriptFrame, "Expansion restores transcript")
        let position = NSPoint(x: panel.frame.minX + 20, y: panel.frame.minY - 10)
        panel.setFrameOrigin(position)
        try await settle()
        try require(model.appearance.centerX == panel.frame.midX && model.appearance.topY == panel.frame.maxY,
            "Dragging remembers position")

        // The actual accessible circle action must restore the window, never toggle recording.
        guard let circle = descendant(CircleDragView.self, in: panel.contentView) else { throw failure("No circle action") }
        if let content = panel.contentView {
            let stopPoint = circle.convert(NSPoint(x: circle.bounds.maxX - 7, y: 9), to: content)
            try require(!(content.hitTest(stopPoint) is CircleDragView), "Stop button is not covered by the drag target")
        }
        try require(circle.accessibilityPerformPress(), "Accessible circle action")
        try await settle()
        try require(controller.fullWindow.isVisible && !panel.isVisible && model.appearance.mode == .full,
            "Circle opens the full window")
        try require(!transcriptPanel.isVisible, "Full mode hides the companion")
        model.answerHistory.append(" Вторая часть после переключения.", to: messageID)
        model.appearance.mode = .compact
        try await settle()
        try require(controller.panel === panel, "Reuse the existing overlay")
        model.showSettings = true
        try await settle()
        try require(controller.fullWindow.isVisible && !panel.isVisible, "Settings open from compact view")
        try require(!transcriptPanel.isVisible, "Settings hide the companion")
        try require(!controller.fullWindow.sheets.isEmpty, "Settings sheet is attached to visible parent")
        model.showSettings = false
        try await settle()
        try require(panel.isVisible && !controller.fullWindow.isVisible, "Return to compact after settings")
        try require(transcriptPanel.isVisible && transcriptPanel.frame == savedTranscriptFrame, "Settings preserve the companion position")
        try require(model.state == .listening && model.answering && model.store.lines == transcript,
            "Capture state and transcript survive every switch")
        try require(model.answerHistory.messages.first?.text == "Первая часть. Вторая часть после переключения.",
            "Streaming answer survives every switch")
        try require(model.apiKey == "overlay-test-key" && model.manualQuestion == "Не терять набранный вопрос",
            "Credentials in memory and question draft survive every switch")
        // Click the actual small stop button on a synthetic listening state. No capture was started.
        if let input = descendant(NSTextField.self, in: panel.contentView) {
            panel.makeKeyAndOrderFront(nil)
            try require(panel.makeFirstResponder(input), "The nonactivating panel accepts question input")
        } else { throw failure("No question input") }
        try await click(circle.convert(NSPoint(x: circle.bounds.maxX - 7, y: 9), to: nil), in: panel)
        try require(model.state == .idle && model.appearance.mode == .compact, "Small button stops without expanding")
        try require(!controller.windowShouldClose(panel) && model.appearance.mode == .full,
            "Closing the overlay restores a reachable full window")
        print("OVERLAY_CHECK_OK: transparency, collapse, geometry, companion show/hide/resize/position, circle action, settings, shared recording/answer/draft/key state")
    }

    private static func settle() async throws { try await Task.sleep(nanoseconds: 350_000_000) }
    private static func click(_ point: NSPoint, in window: NSWindow) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { throw failure("No mouse event") }
            NSApp.postEvent(event, atStart: false)
        }
        try await settle()
    }
    private static func require(_ value: Bool, _ message: String) throws { if !value { throw failure(message) } }
    private static func failure(_ message: String) -> NSError {
        NSError(domain: "OverlayCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    private static func descendant<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for child in view.subviews { if let match = descendant(type, in: child) { return match } }
        return nil
    }
}
