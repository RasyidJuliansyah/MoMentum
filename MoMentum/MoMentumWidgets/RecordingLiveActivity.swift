import ActivityKit
import SwiftUI
import WidgetKit

/// Kartu rekaman di layar kunci dan Dynamic Island. Versi spike (S0): tampilan sederhana untuk mengukur
/// kehalusan dan batas pembaruan di perangkat. Desain final menyusul dari Figma (UI1).
struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            RecordingLockScreenView(state: context.state)
                .padding(16)
                .activityBackgroundTint(Color(red: 0.05, green: 0.15, blue: 0.22))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.isPaused ? "pause.fill" : "mic.fill")
                        .foregroundStyle(context.state.isPaused ? .orange : .red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RecordingTimerText(state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    RecordingBars(levels: context.state.levels)
                        .frame(height: 28)
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "mic.fill")
                    .foregroundStyle(context.state.isPaused ? .orange : .red)
            } compactTrailing: {
                RecordingTimerText(state: context.state)
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            }
        }
    }
}

struct RecordingLockScreenView: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(state.isPaused ? "Dijeda" : "Merekam", systemImage: state.isPaused ? "pause.fill" : "record.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(state.isPaused ? .orange : .red)
                Spacer()
                RecordingTimerText(state: state)
                    .font(.title3.weight(.semibold))
            }
            RecordingBars(levels: state.levels)
                .frame(height: 36)
        }
        .foregroundStyle(.white)
    }
}

/// Durasi dihitung timer sistem dari `timerStart`, tanpa pembaruan dari app. Berhenti di `pausedAt` saat dijeda.
struct RecordingTimerText: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        Text(
            timerInterval: state.timerStart...Date.distantFuture,
            pauseTime: state.pausedAt,
            countsDown: false,
            showsHours: true
        )
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
    }
}

struct RecordingBars: View {
    let levels: [UInt8]

    var body: some View {
        GeometryReader { proxy in
            let count = max(levels.count, 1)
            let spacing: CGFloat = 3
            let width = max(2, (proxy.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(Color(red: 0.31, green: 0.74, blue: 0.93))
                        .frame(width: width, height: max(3, proxy.size.height * CGFloat(level) / 255))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }
}
