import SwiftUI

struct CapsuleContentView: View {

    enum CapsuleStatus {
        case recording
        case recognizing
        case refining
    }

    let level: CGFloat
    let text: String
    let status: CapsuleStatus

    var body: some View {
        HStack(spacing: 12) {
            WaveformView(level: status == .recording ? level : 0)
                .padding(.leading, 16)

            displayText
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(minWidth: 120, maxWidth: 520, alignment: .leading)
                .padding(.trailing, 16)
                .animation(.easeInOut(duration: 0.25), value: text)
        }
        .frame(height: 56)
    }

    @ViewBuilder
    private var displayText: some View {
        switch status {
        case .recording:
            if text.isEmpty {
                Text("Listening...")
                    .opacity(0.5)
            } else {
                Text(text)
            }
        case .recognizing:
            Text("Recognizing...")
                .opacity(0.5)
        case .refining:
            Text("Refining...")
                .italic()
                .opacity(0.5)
        }
    }
}
