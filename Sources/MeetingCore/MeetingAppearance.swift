import Foundation
import CoreGraphics

public struct MeetingAppearance: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case full, compact }

    public var mode: Mode = .full
    public var backgroundOpacity: Double = 0.72
    public var fontSize: Double = 15
    public var showsTranscript = false
    public var collapsed = false
    public var width: Double = 540
    public var height: Double = 570
    public var centerX: Double?
    public var topY: Double?
    // Optional keys keep saved appearance from earlier releases readable.
    public var transcriptWidth: Double?
    public var transcriptHeight: Double?
    public var transcriptCenterX: Double?
    public var transcriptTopY: Double?

    public static let defaultsKey = "meetingAppearance"
    public init() {}

    public var normalized: Self {
        var value = self
        value.backgroundOpacity = Self.clamp(backgroundOpacity, to: 0.3...0.95, fallback: 0.72)
        value.fontSize = Self.clamp(fontSize, to: 12...24, fallback: 15)
        value.width = Self.clamp(width, to: 380...900, fallback: 540)
        value.height = Self.clamp(height, to: 390...1000, fallback: 570)
        if centerX?.isFinite != true || topY?.isFinite != true { value.centerX = nil; value.topY = nil }
        if let transcriptWidth { value.transcriptWidth = Self.clamp(transcriptWidth, to: 300...900, fallback: 380) }
        if let transcriptHeight { value.transcriptHeight = Self.clamp(transcriptHeight, to: 240...1000, fallback: 420) }
        if transcriptCenterX?.isFinite != true || transcriptTopY?.isFinite != true {
            value.transcriptCenterX = nil; value.transcriptTopY = nil
        }
        return value
    }

    public var panelSize: CGSize {
        let value = normalized
        return value.collapsed ? CGSize(width: 104, height: 104) : CGSize(width: value.width, height: value.height)
    }

    public var transcriptPanelSize: CGSize {
        let value = normalized
        return CGSize(width: value.transcriptWidth ?? 380,
            height: value.transcriptHeight ?? max(240, value.height - 150))
    }

    public static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: defaultsKey),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value.normalized
    }

    public func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(normalized) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    public mutating func resetStyle() {
        let defaults = Self()
        backgroundOpacity = defaults.backgroundOpacity; fontSize = defaults.fontSize
        width = defaults.width; height = defaults.height
        showsTranscript = defaults.showsTranscript; collapsed = false
        transcriptWidth = nil; transcriptHeight = nil; transcriptCenterX = nil; transcriptTopY = nil
    }

    /// Prefer a free side of the answers panel; keep the transcript reachable on small screens.
    public static func transcriptFrame(size: CGSize, beside panel: CGRect, screen: CGRect) -> CGRect {
        let width = min(size.width, screen.width), gap: CGFloat = 12
        let rightSpace = screen.maxX - panel.maxX - gap
        let leftSpace = panel.minX - screen.minX - gap
        let useRight = rightSpace >= width || (leftSpace < width && rightSpace >= leftSpace)
        let x = useRight ? panel.maxX + gap + width / 2 : panel.minX - gap - width / 2
        return visibleFrame(size: size, topCenter: CGPoint(x: x, y: panel.maxY - 150), screen: screen)
    }

    /// Keep the entire panel reachable after a display is disconnected or its scale changes.
    public static func visibleFrame(size: CGSize, topCenter: CGPoint, screen: CGRect) -> CGRect {
        let width = min(size.width, screen.width), height = min(size.height, screen.height)
        let x = min(max(topCenter.x - width / 2, screen.minX), screen.maxX - width)
        let y = min(max(topCenter.y - height, screen.minY), screen.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
    }
}
