import AppKit
import SwiftUI

private let overlayAccent = Color(red: 0.39, green: 0.87, blue: 0.73)

struct CompactMeetingView: View {
    @ObservedObject var model: MeetingModel
    var centerPanel: () -> Void

    var body: some View {
        GeometryReader { _ in
            VStack(spacing: 8) {
                controller.frame(maxWidth: .infinity)
                if !model.appearance.collapsed {
                    transparencyControl
                    if let error = model.error {
                        Text(error).font(.system(size: 12)).foregroundStyle(.orange)
                            .lineLimit(3).help(error).padding(10).frame(
                                maxWidth: .infinity, alignment: .leading
                            )
                            .background(
                                .black.opacity(model.appearance.backgroundOpacity),
                                in: RoundedRectangle(cornerRadius: 12))
                    }
                    AnswerPane(
                        model: model, compact: true,
                        backgroundOpacity: model.appearance.backgroundOpacity,
                        fontSize: model.appearance.fontSize
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.padding(model.appearance.collapsed ? 0 : 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .bottomTrailing) {
                    if !model.appearance.collapsed {
                        OverlayResizeHandle().frame(width: 20, height: 20).padding(9)
                    }
                }
        }.preferredColorScheme(.dark)
            .modifier(
                TranslationDownloadHost(model: model, enabled: model.appearance.mode == .compact))
    }

    private var transparencyControl: some View {
        HStack(spacing: 10) {
            Text("Прозрачность").font(.system(size: 11))
            Slider(
                value: Binding(
                    get: { 1 - model.appearance.backgroundOpacity },
                    set: { model.appearance.backgroundOpacity = 1 - $0 }
                ), in: 0.05...0.7
            )
            .controlSize(.small).tint(overlayAccent)
            .accessibilityLabel("Прозрачность фона")
            .help("Изменить прозрачность фона. Текст остаётся непрозрачным.")
            Text("\(Int(((1 - model.appearance.backgroundOpacity) * 100).rounded())) %")
                .font(.system(size: 11)).monospacedDigit().frame(width: 36, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(
            Color(red: 0.075, green: 0.09, blue: 0.115)
                .opacity(max(0.55, model.appearance.backgroundOpacity)),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.18), lineWidth: 1)
                .allowsHitTesting(false))
    }

    private var controller: some View {
        ZStack {
            Circle().fill(
                Color(red: 0.075, green: 0.09, blue: 0.115)
                    .opacity(max(0.55, model.appearance.backgroundOpacity))
            )
            .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
            VStack(spacing: 5) {
                if model.busy {
                    ProgressView().controlSize(.small).frame(height: 24)
                } else {
                    Image(
                        systemName: model.state == .listening
                            ? "waveform" : "arrow.up.left.and.arrow.down.right"
                    )
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(model.error != nil ? .orange : overlayAccent)
                }
                Text(model.state == .listening ? "Слушаю" : (model.busy ? "Подождите" : "Пауза"))
                    .font(.system(size: 9, weight: .medium)).foregroundStyle(.white)
            }.allowsHitTesting(false)
            DraggableCircle(
                onClick: { model.appearance.mode = .full }, label: "Открыть полное окно"
            )
            .help(
                "Открыть полное окно. Перетащите кружок, чтобы передвинуть панель. \(model.status)")
        }.frame(width: 78, height: 78)
            .overlay(alignment: .bottomTrailing) {
                Button(action: model.toggleListening) {
                    Image(systemName: model.state == .listening ? "stop.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 32, height: 32)
                        .background(overlayAccent.opacity(0.92), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1))
                }.buttonStyle(.plain).disabled(model.busy).opacity(model.busy ? 0.5 : 1)
                    .accessibilityLabel(
                        model.state == .listening ? "Остановить прослушивание" : "Начать встречу"
                    )
                    .help(model.state == .listening ? "Остановить прослушивание" : "Начать встречу")
                    .keyboardShortcut(.return, modifiers: .command)
                    .offset(x: 9, y: 7)
            }
            .overlay(alignment: .topTrailing) {
                smallButton(
                    model.appearance.collapsed ? "chevron.down" : "chevron.up",
                    label: model.appearance.collapsed ? "Показать ответы" : "Свернуть до кружка"
                ) {
                    model.appearance.collapsed.toggle()
                }.offset(x: 6, y: -3)
            }
            .overlay(alignment: .topLeading) {
                smallButton("gearshape", label: "Настройки встречи") { model.showSettings = true }
                    .offset(x: -6, y: -3)
            }
            .contextMenu {
                Button("Открыть полное окно") { model.appearance.mode = .full }
                Button("Настройки…") { model.showSettings = true }
                Button("По центру экрана", action: centerPanel)
            }
            .frame(width: 104, height: 100)
    }

    private func smallButton(_ symbol: String, label: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white).frame(width: 24, height: 24)
                .background(.black.opacity(0.7), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

private struct DraggableCircle: NSViewRepresentable {
    var onClick: () -> Void
    var label: String
    func makeNSView(context: Context) -> CircleDragView { CircleDragView() }
    func updateNSView(_ view: CircleDragView, context: Context) {
        view.onClick = onClick
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(label)
    }
}

final class CircleDragView: NSView {
    var onClick: () -> Void = {}
    private var initialEvent: NSEvent?
    private var dragged = false
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }
    override func mouseDown(with event: NSEvent) {
        initialEvent = event
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard !dragged, let initialEvent else { return }
        let dx = event.locationInWindow.x - initialEvent.locationInWindow.x
        let dy = event.locationInWindow.y - initialEvent.locationInWindow.y
        guard hypot(dx, dy) > 3 else { return }
        dragged = true
        window?.performDrag(with: initialEvent)
    }
    override func mouseUp(with event: NSEvent) {
        defer { initialEvent = nil }
        if !dragged { onClick() }
    }
}

struct OverlayResizeHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> OverlayResizeView { OverlayResizeView() }
    func updateNSView(_ view: OverlayResizeView, context: Context) {}
}

final class OverlayResizeView: NSView {
    private var start: (point: NSPoint, frame: NSRect)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.5).setStroke()
        let path = NSBezierPath()
        for inset in [CGFloat(4), 9] {
            path.move(to: NSPoint(x: inset, y: 3))
            path.line(to: NSPoint(x: bounds.width - 3, y: bounds.height - inset))
        }
        path.lineWidth = 1
        path.stroke()
    }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        start = (NSEvent.mouseLocation, window.frame)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start, let window else { return }
        let point = NSEvent.mouseLocation
        let width = min(
            window.maxSize.width,
            max(window.minSize.width, start.frame.width + point.x - start.point.x))
        let height = min(
            window.maxSize.height,
            max(window.minSize.height, start.frame.height - point.y + start.point.y))
        window.setFrame(
            NSRect(x: start.frame.minX, y: start.frame.maxY - height, width: width, height: height),
            display: true)
    }
    override func mouseUp(with event: NSEvent) { start = nil }
}
