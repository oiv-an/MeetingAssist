import AppKit
import SwiftUI
import MeetingCore

/// Native scroll geometry check using synthetic speech; no preferences, audio, or API access.
@MainActor
enum TranscriptScrollCheck {
    static func run(folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for compact in [false, true] {
            let name = compact ? "compact" : "full"
            let model = MeetingModel(loadSettings: false)
            model.isDemo = true
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            for index in 0..<30 {
                model.store.upsert(.init(id: UUID(), speaker: .remote,
                    startedAt: start.addingTimeInterval(Double(index)),
                    text: "История \(index): предыдущая реплика разговора.", isFinal: true))
            }
            var newest = TranscriptLine(id: UUID(), speaker: .me, startedAt: start.addingTimeInterval(31),
                text: "НОВАЯ РЕПЛИКА — начало остаётся здесь.", isFinal: false)
            model.store.upsert(newest)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: compact ? 430 : 540, height: 380),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "MeetingAssist · проверка расшифровки · \(name)"
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = NSHostingView(rootView: TranscriptPane(model: model, compact: compact,
                backgroundOpacity: compact ? 0.6 : 1, fontSize: compact ? 15 : 13))
            window.center(); window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            try await settle()
            guard let scroll = descendant(NSScrollView.self, in: window.contentView) else { throw failure("No native transcript scroll view") }
            try snapshot(window, to: folder.appendingPathComponent("\(name)-short.png"))
            try require(topDistance(scroll) < 1, "Initial transcript is not at the top")

            newest.text += String(repeating: "\nНовая часть распознавания; начало текста остаётся на месте.", count: 18)
            model.store.upsert(newest)
            try await settle()
            try require(topDistance(scroll) < 1, "Growing preview moved the top of the transcript")
            try snapshot(window, to: folder.appendingPathComponent("\(name)-growing.png"))

            // Reading history must remain possible while this same preview keeps changing.
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 160))
            scroll.reflectScrolledClipView(scroll.contentView)
            let readingPosition = scroll.contentView.bounds.origin.y
            try require(topDistance(scroll) > 100, "Fixture failed to scroll into history")
            newest.text += "\nЕщё одна часть."
            model.store.upsert(newest)
            try await settle()
            try require(abs(scroll.contentView.bounds.origin.y - readingPosition) < 1,
                "Updating the same preview interrupted manual scrolling")

            newest.isFinal = true; model.store.upsert(newest)
            let next = TranscriptLine(id: UUID(), speaker: .remote, startedAt: start.addingTimeInterval(32),
                text: "СЛЕДУЮЩАЯ РЕПЛИКА — снова вверху.", isFinal: false)
            model.store.upsert(next)
            try await settle()
            try require(topDistance(scroll) < 1, "A new block did not return to the top")
            try snapshot(window, to: folder.appendingPathComponent("\(name)-next.png"))
            print("TRANSCRIPT_SCROLL_OK: \(name), growing preview anchored, manual scroll retained, new block at top")
        }
    }

    private static func topDistance(_ scroll: NSScrollView) -> CGFloat {
        guard let document = scroll.documentView else { return .infinity }
        if document.isFlipped { return abs(scroll.contentView.bounds.minY - document.bounds.minY) }
        return abs(document.bounds.maxY - scroll.contentView.bounds.maxY)
    }
    private static func snapshot(_ window: NSWindow, to url: URL) throws {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw failure("No snapshot view")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw failure("No PNG") }
        try data.write(to: url)
    }
    private static func settle() async throws { try await Task.sleep(nanoseconds: 350_000_000) }
    private static func require(_ condition: Bool, _ message: String) throws { if !condition { throw failure(message) } }
    private static func failure(_ message: String) -> NSError {
        NSError(domain: "TranscriptScrollCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    private static func descendant<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for child in view.subviews { if let match = descendant(type, in: child) { return match } }
        return nil
    }
}
