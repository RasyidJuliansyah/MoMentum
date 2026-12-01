import Foundation
import os

/// Log diagnostik untuk jalur upload dan proses (L1.1). Hanya status teknis: nama langkah, kode
/// error, ukuran, durasi. Judul meeting, isi transkrip, dan API key tidak pernah masuk log.
///
/// Cara baca: Console.app (pilih iPhone, filter `subsystem:com.momentum.app`) atau konsol Xcode.
enum Log {
    static let subsystem = "com.momentum.app"

    static let transfer = Logger(subsystem: subsystem, category: "transfer")
    static let processing = Logger(subsystem: subsystem, category: "processing")
    static let merge = Logger(subsystem: subsystem, category: "merge")
    static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
}
