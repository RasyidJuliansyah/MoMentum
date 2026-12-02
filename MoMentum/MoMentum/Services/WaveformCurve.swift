import Foundation

/// Kurva dan peredaman level suara untuk tampilan gelombang (layar rekam dan layar kunci).
/// `averagePower` dipetakan linear ke 0...1 oleh perekam; suara bicara hanya mengisi sempit di tengahnya,
/// jadi batang hampir sama tinggi lalu menyentak. Kurva ini membuang derau ruangan dan melebarkan rentang bicara.
nonisolated enum WaveformCurve {
    /// Di bawah ini dianggap hening (±-42 dB): derau ruangan tidak menggerakkan batang.
    static let floor = 0.3
    /// Di atas ini batang penuh (±-6 dB).
    static let ceiling = 0.9
    /// Sedikit mengangkat suara pelan supaya tetap kelihatan.
    static let gamma = 0.9
    /// Naik cepat (suara terasa terdengar), turun pelan (batang tidak jatuh seketika).
    static let attack = 0.65
    static let release = 0.3

    static func expand(_ raw: Double) -> Double {
        let unit = min(1, max(0, (raw - floor) / (ceiling - floor)))
        return pow(unit, gamma)
    }

    /// Kurva lalu peredaman berurutan, dari yang tertua ke terbaru.
    static func smooth(_ raw: [Double]) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(raw.count)
        var previous = 0.0
        for value in raw {
            let target = expand(value)
            let factor = target > previous ? attack : release
            previous += (target - previous) * factor
            result.append(previous)
        }
        return result
    }
}
