import SwiftUI

struct CompactTranscriptView: View {
    @ObservedObject var model: MeetingModel

    var body: some View {
        TranscriptPane(model: model, compact: true,
            backgroundOpacity: model.appearance.backgroundOpacity, fontSize: model.appearance.fontSize,
            onClose: { model.appearance.showsTranscript = false })
            .padding(6)
            .overlay(alignment: .bottomTrailing) {
                OverlayResizeHandle().frame(width: 20, height: 20).padding(9)
            }
            .preferredColorScheme(.dark)
    }
}
