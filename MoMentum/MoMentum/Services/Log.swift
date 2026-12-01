import Foundation
import os

/// Log diagnostik untuk jalur upload dan proses (L1.1, D17). Hanya status teknis: nama langkah, kode
/// error, ukuran, durasi. Judul meeting, isi transkrip, dan API key tidak pernah masuk log.
///
/// Setiap baris ditulis ke dua tempat: `os.Logger` (Console.app, konsol Xcode) dan file
/// `Documents/diagnostics.log` di dalam app. File itu bisa disalin dari Mac tanpa Console.app:
/// `xcrun devicectl device copy from --device <id> --domain-type appDataContainer
///  --domain-identifier com.skolla.MoMentum --source Documents/diagnostics.log --destination .`
enum Log {
    static let subsystem = "com.momentum.app"

    static let transfer = AppLogger(category: "transfer")
    static let processing = AppLogger(category: "processing")
    static let merge = AppLogger(category: "merge")
    static let lifecycle = AppLogger(category: "lifecycle")
}

nonisolated struct AppLogger: Sendable {
    let category: String
    private let logger: Logger

    init(category: String) {
        self.category = category
        logger = Logger(subsystem: Log.subsystem, category: category)
    }

    func info(_ message: @autoclosure () -> String) {
        let text = message()
        logger.info("\(text, privacy: .public)")
        DiagnosticFile.shared.append(category: category, level: "INFO", message: text)
    }

    func error(_ message: @autoclosure () -> String) {
        let text = message()
        logger.error("\(text, privacy: .public)")
        DiagnosticFile.shared.append(category: category, level: "ERROR", message: text)
    }
}

/// Log berbentuk file teks, satu baris per kejadian. Ditulis langsung (sinkron) karena app bisa
/// dibekukan kapan saja saat layar dikunci; antrean async bisa hilang di titik itu. Saat melewati
/// `maxBytes`, file dipindah ke `.old` (satu salinan), jadi ukurannya tetap kecil.
nonisolated final class DiagnosticFile: @unchecked Sendable {
    static let shared = DiagnosticFile(
        url: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("diagnostics.log")
    )

    private let url: URL
    private let maxBytes: Int
    private let lock = NSLock()
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    init(url: URL, maxBytes: Int = 256 * 1024) {
        self.url = url
        self.maxBytes = maxBytes
    }

    func append(category: String, level: String, message: String) {
        lock.lock()
        defer { lock.unlock() }
        let oneLine = message.replacingOccurrences(of: "\n", with: " ⏎ ")
        let line = "\(formatter.string(from: Date())) \(level) \(category): \(oneLine)\n"
        rotateIfNeeded()
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func rotateIfNeeded() {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size >= maxBytes else { return }
        let old = url.appendingPathExtension("old")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }
}
