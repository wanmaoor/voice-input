import SwiftUI

struct WaveformView: View {

    let level: CGFloat

    private let barWeights: [CGFloat] = [0.5, 0.8, 1.0, 0.75, 0.55]
    private let barWidth: CGFloat = 4
    private let barSpacing: CGFloat = 3
    private let containerWidth: CGFloat = 44
    private let containerHeight: CGFloat = 32
    private let minBarHeight: CGFloat = 4
    private let maxBarHeight: CGFloat = 32
    private let attackCoeff: CGFloat = 0.4
    private let releaseCoeff: CGFloat = 0.15
    private let jitterAmount: CGFloat = 0.04

    @State private var smoothedLevels: [CGFloat] = [0, 0, 0, 0, 0]
    @State private var jitters: [CGFloat] = [0, 0, 0, 0, 0]

    var body: some View {
        HStack(spacing: barSpacing) {
            ForEach(0..<5, id: \.self) { index in
                let height = barHeight(for: index)
                RoundedRectangle(cornerRadius: barWidth / 2)
                    .fill(Color.white.opacity(0.9))
                    .frame(width: barWidth, height: height)
            }
        }
        .frame(width: containerWidth, height: containerHeight)
        .onChange(of: level) {
            updateLevels()
        }
    }

    private func barHeight(for index: Int) -> CGFloat {
        let effectiveLevel = smoothedLevels[index] * barWeights[index] + jitters[index]
        let clamped = min(max(effectiveLevel, 0), 1)
        return minBarHeight + clamped * (maxBarHeight - minBarHeight)
    }

    private func updateLevels() {
        for i in 0..<5 {
            let target = level * barWeights[i]
            let current = smoothedLevels[i]

            if target > current {
                smoothedLevels[i] = current + (target - current) * attackCoeff
            } else {
                smoothedLevels[i] = current + (target - current) * releaseCoeff
            }

            // ±4% random jitter for organic feel
            jitters[i] = CGFloat.random(in: -jitterAmount...jitterAmount)
        }
    }
}
