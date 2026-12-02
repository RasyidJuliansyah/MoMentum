import SwiftUI

/// Perhitungan posisi gelombang yang menggulir kontinu. Dipisah dari tampilan supaya bisa dites.
enum LiveWaveformLayout {
    /// Posisi kiri batang ke-`index` (0 = terbaru). `phase` 0...1 = seberapa jauh jalan menuju sampel berikutnya;
    /// seluruh batang bergeser satu langkah selama satu interval sampel, jadi geraknya mulus di antara dua sampel.
    static func x(ofBar index: Int, phase: Double, width: CGFloat, step: CGFloat, barWidth: CGFloat) -> CGFloat {
        width - (CGFloat(index) + CGFloat(phase)) * step - barWidth
    }

    /// 0 saat sampel baru tiba, 1 saat sampel berikutnya diharapkan. Berhenti di 1 kalau sampel terlambat
    /// (tidak melompat), dan diam di 1 saat tidak merekam.
    static func phase(since seconds: TimeInterval, interval: TimeInterval, isRunning: Bool) -> Double {
        guard isRunning, interval > 0 else { return 1 }
        return min(1, max(0, seconds / interval))
    }
}

/// Gelombang suara langsung untuk layar rekam: menggulir kontinu (60 fps), batang terbaru tumbuh mulus dari
/// tinggi sebelumnya, dengan kurva dan peredaman supaya tidak menyentak. `levels` adalah level mentah 0...1,
/// terbaru di akhir. `sampleToken` berubah tiap sampel baru tiba (mis. durasi rekaman).
struct LiveWaveformView: View {
    let levels: [Double]
    var isRunning: Bool
    var sampleToken: Double
    var color: Color = MColor.n400
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 4
    var minBarHeight: CGFloat = 4
    var sampleInterval: TimeInterval = 0.2

    @State private var lastSampleAt = Date()

    var body: some View {
        let display = WaveformCurve.smooth(levels)
        TimelineView(.animation(paused: !isRunning)) { timeline in
            Canvas { context, size in
                let step = barWidth + spacing
                let phase = LiveWaveformLayout.phase(
                    since: timeline.date.timeIntervalSince(lastSampleAt), interval: sampleInterval, isRunning: isRunning
                )
                let eased = 1 - pow(1 - phase, 2)
                let visible = Int(size.width / step) + 3
                for index in 0..<visible {
                    let source = display.count - 1 - index
                    var level = source >= 0 ? display[source] : 0
                    // Batang terbaru tumbuh dari tinggi sebelumnya ke nilainya, bukan muncul tiba-tiba.
                    if index == 0, source >= 1 {
                        level = display[source - 1] + (display[source] - display[source - 1]) * eased
                    }
                    let height = max(minBarHeight, CGFloat(min(max(level, 0), 1)) * size.height)
                    let x = LiveWaveformLayout.x(ofBar: index, phase: phase, width: size.width, step: step, barWidth: barWidth)
                    let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color))
                }
            }
        }
        .onChange(of: sampleToken) { lastSampleAt = .now }
        // Batang tertua memudar di tepi kiri, bukan terpotong.
        .mask(
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        )
        .accessibilityHidden(true)
    }
}

#Preview {
    LiveWaveformView(
        levels: WaveformView.decorativeLevels(count: 60, seed: 2),
        isRunning: true, sampleToken: 0, color: .white
    )
    .frame(height: 104)
    .background(MColor.brand700)
}
