import Foundation

/// Teks ringkasan file di sheet impor (layar 17), dihitung terpisah dari tampilan supaya bisa dites.
enum ImportRecordingSummary {
    /// "1j 58m • 112 MB". Di bawah semenit memakai detik ("45 dtk") karena file impor bisa sangat pendek.
    static func subtitle(duration: TimeInterval, bytes: Int64) -> String {
        let length = duration < 60 ? "\(max(1, Int(duration))) dtk" : MFormat.duration(duration)
        return "\(length) • \(MFormat.storage(bytes))"
    }

    /// Ukuran file salinan di folder rekaman. 0 kalau tidak terbaca.
    static func fileSize(of meeting: Meeting) -> Int64 {
        guard let name = meeting.segments.min(by: { $0.index < $1.index })?.fileName else { return 0 }
        let url = AudioRecorder.segmentsDirectory().appendingPathComponent(name)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return Int64(size)
    }
}
