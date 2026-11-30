# Plan vibe coding · Upload background, pemutar audio, dan impor rekaman

Dibuat 1 Des 2026 dari templat `plan_vibe_coding.md`. Status: **draf untuk disetujui pemilik project, belum ada kode yang ditulis.**

Aturan pakai: satu tugas per giliran, berurutan. Hal yang belum diputuskan ditulis "belum diputuskan". Pembagian wilayah file tetap mengikuti `docs/handover.md` (Logic: `Models/` dan `Services/`; UI: `Views/` dan `DesignSystem/`).

## 0. Jalur

- [x] Project berjalan: bagian A versi ringkas, lalu B sampai F.

## A. Persiapan

### Kondisi awal (dibaca dari git dan kode, 1 Des 2026)

- Branch `main`, commit terakhir `ad17e86` (27 Nov). Enam commit terakhir belum ada di `origin/main`.
- Working tree hanya berubah di `.vscode/settings.json`. Worktree `meeting-summary-ios-export` punya perubahan yang belum di-commit (`PLAN-logic.md` dan tiga PNG ikon).
- Tes unit dijalankan 1 Des 2026 di simulator iPhone 17: 130 tes, 0 gagal. Tes UI (`MoMentumUITests`) belum dijalankan.
- Alur upload sekarang: `MeetingProcessor.uploadStep` menggabung segmen dengan `AudioMerger` (`AVAssetExportSession`, preset `AppleM4A`), memindahkan hasilnya ke `PendingUploads/`, lalu `AssemblyAITranscriptionProvider.submit` mengunggah lewat `BackgroundTransfer` (background `URLSession`) dan membuat job transkripsi.
- Pemutar audio untuk user belum ada. `AVAudioPlayer` hanya dipakai di `AudioRecorder` untuk membaca durasi. Fitur impor file belum ada.

### Checklist awal (pemilik project)

- [x] Jalankan tes unit dan catat hasilnya (perintah ada di `CLAUDE.md`). Hasil: 130 tes lolos, 1 Des 2026.
- [ ] Putuskan nasib enam commit yang belum di-push: buka PR dari `main` atau pindahkan ke branch fitur dulu. `CLAUDE.md` melarang push ke `main` tanpa review.
- [x] Gejala kegagalan upload background dicatat sebagian (lihat D10 dan "Pembaruan 1 Des 2026" di bagian C).
- [ ] Setujui rencana ini sebelum kode ditulis.

## B. Tiga tujuan, dikerjakan berurutan

### T1. Upload background berjalan di perangkat (bug)

Selesai kalau: rekaman minimal 30 menit, ditekan "Simpan & proses", layar dikunci atau app dipindah ke Home, dan upload tetap mulai serta selesai tanpa app dibuka lagi. Diuji di iPhone 11 (iOS 26.0), bukan simulator, dan hasilnya dicatat di bagian F.

### T2. Rekaman bisa didengar di dalam app, sejajar dengan upload ke STT

Selesai kalau: begitu "Simpan & proses" ditekan, user bisa memutar rekamannya dari layar Memproses (05) dan dari Detail, dengan seek dan lompat 15 detik, sementara upload dan transkripsi jalan di belakang. Memutar audio tidak mengganggu upload, dan upload tidak menghentikan audio.

### T3. Impor file rekaman

Selesai kalau: user dapat memilih file audio dari Files, mengisi konteks (judul, agenda, istilah), lalu file itu masuk ke alur proses yang sama dengan rekaman dari app, sampai MoM jadi.

Alasan urutan: T1 adalah bug pada fitur yang sudah dirilis ke TestFlight, jadi didahulukan. Impor (T3) akan memakai perbaikan T1 dan pemutar T2, sehingga paling akhir.

## C. T1: diagnosis dan pendekatan

### Hipotesis penyebab

Semuanya berasal dari membaca kode. Belum ada log perangkat, jadi belum satu pun terkonfirmasi.

| # | Hipotesis | Dasar di kode | Cara memastikan |
|---|---|---|---|
| H1 | Penggabungan segmen jalan di foreground dan terlalu lama | `uploadStep` memanggil `AudioMerger.merge` sebelum upload task dibuat. Task background baru lahir setelah merge selesai. Di background app hanya mendapat `beginBackgroundTask` yang waktunya pendek (kira-kira puluhan detik, angka ini sebaiknya dicek ke dokumentasi Apple). Merge rekaman panjang dengan preset `AppleM4A` mengenkode ulang audio dan bisa lebih lama dari itu | Log waktu mulai dan selesai merge, bandingkan dengan saat app dibekukan |
| H2 | App ditutup dengan swipe dari app switcher | Pemahaman saya, belum diverifikasi: iOS membatalkan transfer background jika user force-quit. Catatan "Aman ditutup" di layar proses bisa menyesatkan untuk kasus ini | Uji dua skenario: kunci layar saja, dan force-quit |
| H3 | Langkah sesudah upload bergantung pada app yang sedang hidup | `createTranscript` memakai `session.data` (foreground), dan polling `fetchStatus` juga. Keduanya hanya jalan jika iOS membangunkan app. `BGTaskScheduler` tidak menjamin waktu, dan tidak berjalan di simulator | Log saat `didCompleteWithError`, saat `handleEventsForBackgroundURLSession`, dan saat `createTranscript` |
| H4 | Pengaturan perangkat | Low Power Mode atau Background App Refresh mati dapat menahan tugas background | Cek di iPhone 11 |

### Pembaruan 1 Des 2026: gejala dari pemilik project

Setelah selesai merekam, user keluar dari app dan mengunci HP. Upload ke STT langsung gagal, sehingga MoM tidak terbentuk. Ini selalu terjadi, bukan sesekali.

- H2 (force-quit) tidak relevan: user hanya mengunci layar, tidak menutup paksa app.
- Keychain diperiksa di kode: `KeychainStore.set` memakai `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` dan menimpa item lama, jadi API key tetap terbaca saat layar terkunci. Satu pengecualian: key yang disimpan sebelum perbaikan L1.5 dan belum pernah disimpan ulang. Murah dicek dengan menyimpan ulang key.
- "Selalu gagal saat dikunci" paling cocok dengan H1 (merge `AVAssetExportSession` ikut dibekukan atau dibatalkan saat app masuk background) dan H3. Ini masih dugaan. Penentunya adalah **pesan error di layar 13 atau di kartu Riwayat**, karena `handleFailure` memetakan tiap penyebab ke pesan yang berbeda:

| Pesan di layar | Artinya |
|---|---|
| "File rekaman gagal digabung: ..." | Merge gagal (H1 terkonfirmasi) |
| "API key belum diisi atau tidak valid ..." | Masalah key (Keychain atau key salah) |
| "Terjadi kesalahan tak terduga. Coba lagi." | Error di luar pemetaan, misalnya ekspor yang dibatalkan sistem; butuh log |
| Status "Antre" (`.queued`), bukan "Gagal" | Error jaringan; kode memang tidak menganggapnya gagal |

Kemampuan melihat log: asisten kode tidak bisa membaca log dari iPhone pemilik. Jalur yang tersedia adalah menyambungkan iPhone ke Mac lalu menjalankan app dari Xcode (konsol debug) atau membuka Console.app, atau menambah tombol "Bagikan log diagnostik" di Pengaturan sehingga pemilik bisa mengirim log tanpa Xcode (D17).

### Pendekatan perbaikan (pilih sebelum kode, lihat D11)

| Opsi | Isi | Trade-off |
|---|---|---|
| A (usulan) | Gabungkan segmen saat user menekan Simpan, ketika app masih di depan, dengan indikator progres. Coba preset `Passthrough` supaya tanpa enkode ulang | Paling sederhana dan tetap sesuai D2. Waktu tunggu di layar Simpan perlu diukur. Kecocokan hasil passthrough dengan AssemblyAI perlu diuji |
| B | Tulis file gabungan sambil merekam | Tidak ada waktu tunggu, tetapi rumit dan rawan korup saat crash, padahal segmen terpisah dibuat justru demi tahan crash |
| C | Unggah per segmen | Menggugurkan D2 (diarization sekali jalan), label speaker tidak konsisten antarsegmen |

Untuk H3: pindahkan `createTranscript` ke `HTTPTransport` (upload task dengan body JSON dari file), seperti yang sudah dilakukan pada ringkasan Claude. Polling tetap bergantung pada `BGTaskScheduler`. Cara yang benar-benar bebas dari app hidup adalah webhook AssemblyAI, tetapi itu butuh backend penerima. Hal ini dicatat untuk fase backend proxy di `docs/architecture.md`, di luar rencana ini.

## D. T2: pemutar audio

Rancangan awal:

- Service baru `AudioPlayerService` (`@Observable`, di `Services/`) memakai `AVPlayer` dengan `AVMutableComposition` yang disusun dari segmen. Hasilnya satu garis waktu yang bisa di-seek, dan cocok dengan `Utterance.startMs` yang dihitung dari awal audio meeting.
- Sumber putar adalah segmen di `AudioRecorder.segmentsDirectory()`, bukan file di `PendingUploads/`. Dengan begitu pemutaran tidak bergantung pada upload, dan tidak ikut hilang saat file gabungan dihapus setelah job dibuat.
- Aturan audio session: saat `AudioRecorder` aktif, pemutar dinonaktifkan. Setelah rekaman selesai, kategori diganti ke `.playback`. Aturan ini harus dites karena recorder memakai kategori rekam dan background mode `audio` sudah aktif.
- Kontrol minimum: putar/jeda, seek, mundur dan maju 15 detik, posisi dan durasi.
- Tempat tampil: layar Memproses (05) dan Detail. Di Detail, ketuk kalimat transkrip untuk loncat ke waktunya adalah langkah terpisah yang belum diputuskan (D14).
- Jika audio sudah dihapus oleh retensi (D5), pemutar disembunyikan dan diganti catatan "Audio sudah dihapus".
- Flow baru: Simpan → layar Memproses yang kini memuat pemutar → Detail. Perubahan ini perlu desain Figma lebih dulu.

### Desain (Figma), 1 Des 2026

File: `MoMentum-Assistance` (`bsWJpX68qR4SKYnZsc7F66`), baris baru di bawah layar 01 sampai 15, judul "Update 1 Des 2026". Gaya: biru utama Skolla `#0E97D6` (nilai sama dengan `MColor` di `Colors.swift`) dan font Rubik.

| Frame | Isi |
|---|---|
| Komponen "Audio Player" (`88:540`) | `Audio Player / Card` (varian Paused dan Playing) dan `Audio Player / Bar` (kapsul ringkas) |
| 16 · Beranda · Impor Rekaman (`89:540`) | Kartu "Impor rekaman" di bawah tombol rekam |
| 17 · Impor · Konteks (`90:550`) | File terpilih (nama, durasi, ukuran), judul terisi dari nama file, agenda, istilah, "Simpan & proses" |
| 18 · Memproses · Pemutar (`91:560`) | 4 langkah (sesuai `ProcessingStep`, bukan 5 seperti layar 05 lama) dan pemutar yang bisa dipakai selagi diproses |
| 19 · Detail · Pemutar (`92:594`) | Bilah pemutar ringkas di atas Action Bar |

Variabel baru: koleksi `MoMentum / Color · Skolla Blue` (nama token sama dengan koleksi hijau lama) dan 9 text style `Rubik/...`. Layar 01 sampai 15 dan koleksi hijau lama **tidak diubah**: masih hijau dan memakai SF Pro. Menyelaraskannya adalah pekerjaan tersendiri.

Hal yang perlu diputuskan atau dicek sebelum ke kode:
- Layar 05 lama menulis "App boleh ditutup. Proses tetap jalan". Setelah T1, kalimat ini harus dicek ulang terhadap kenyataan di perangkat. Layar 18 sengaja tidak mengulang klaim itu.
- Layar 18 dan 19 memakai data contoh (judul, angka, nama) dari layar lama. Tidak ada data nyata.
- Rubik belum ada di app, yang memakai font sistem. Memakainya berarti menambah file font ke bundle (aset baru, lisensinya perlu dicek) dan mendaftarkannya di Info.plist (D16).

## E. T3: impor file

Rancangan awal:

- Titik masuk: tombol "Impor rekaman" di Beranda, memakai `.fileImporter` dengan tipe audio. Buka-lewat-share dari Voice Memos atau WhatsApp (document types di Info.plist) ditunda, belum diputuskan (D13).
- Alur: pilih file → `startAccessingSecurityScopedResource` → salin ke folder rekaman app sebagai satu `Segment` (index 0) → baca durasi → buat `Meeting` berstatus `.recorded` → sheet konteks yang sudah ada (judul bawaan dari nama file) → "Simpan & proses" → pipeline yang sama.
- Jika meeting hanya punya satu segmen, penggabungan dilewati dan file langsung diunggah, tanpa enkode ulang.
- Model: tambah `Meeting.source` (`recorded` atau `imported`, bawaan `recorded`). Penambahan field berdefault biasanya migrasi ringan, tetapi pernah ada crash migrasi (`88a2884`), jadi wajib dites dari database versi lama.
- `markerOffsets` kosong untuk meeting impor.
- Format dan batas: AssemblyAI menerima banyak format dan `PLAN-logic.md` mencatat batas 10 jam dan upload lokal sampai 2,2 GB (dicek 24 Nov 2026). Daftar format final harus dicek ulang ke dokumentasi resmi sebelum ditetapkan (D12).
- Kasus tepi yang harus punya tes atau penanganan: format tidak didukung, file 0 detik, file di iCloud yang belum terunduh, ruang penyimpanan kurang, file yang sama diimpor dua kali, izin akses file dicabut di tengah penyalinan.
- Privasi: tes memakai audio sintetis yang dibuat di kode (misalnya nada sinus). Jangan commit rekaman nyata.

## F. Daftar tugas berurutan

Setiap tugas: tes dulu untuk bug, commit kecil setelah lolos, format `feat(scope): deskripsi`. Branch baru dari `main` yang bersih (`fix/background-upload`, `feat/audio-player`, `feat/import-audio`).

### Tahap 0, pemilik project
- [ ] **P0.1** Tes lolos, nasib enam commit diputuskan, gejala dicatat (bagian A).

### Tahap 1, T1 (Logic)
- [ ] **L1.1 Log diagnostik** dengan `os.Logger` (framework bawaan, tanpa dependency): mulai dan selesai merge, `task.resume`, `didCompleteWithError`, `handleEventsForBackgroundURLSession`, `createTranscript`. Tanpa data pribadi di log.
- [ ] **L1.2 Uji di iPhone 11**, tiga skenario (kunci layar, ke Home, force-quit), lalu catat hasilnya di bagian G. Ini menentukan hipotesis mana yang benar dan opsi mana yang dipakai.
- [ ] **L1.3 Tes yang gagal dulu** untuk perilaku yang diputuskan, lalu perbaikan (opsi A bila disetujui).
- [ ] **L1.4 `createTranscript` lewat `HTTPTransport`**, dengan tes `URLProtocol` tiruan seperti tes yang sudah ada.
- [ ] **U1.5 Teks catatan "Aman ditutup"** disesuaikan jika H2 terbukti (UI).
- [ ] **L1.6** Uji ulang T1 di perangkat sampai kriteria bagian B terpenuhi.

### Tahap 2, T2
- [x] **UI2.1 Desain Figma** pemutar di layar 05 dan Detail (UI, Figma MCP). Selesai 1 Des 2026: komponen Audio Player, frame 18 dan 19. Menunggu persetujuan pemilik.
- [ ] **L2.2 `AudioPlayerService`** dengan tes memakai audio sintetis: putar, jeda, seek, urutan segmen, durasi total.
- [ ] **L2.3 Aturan audio session** terhadap `AudioRecorder`, dengan tes.
- [ ] **L2.4 Perilaku saat audio sudah dihapus** (retensi), dengan tes.
- [ ] **U2.5 Pemutar di layar Memproses dan Detail**, didaftarkan lewat `.environment(...)` di `MoMentumApp.swift`.
- [ ] **L2.6** Uji di perangkat: putar saat upload berjalan, putar saat layar dikunci (apakah suara berlanjut belum diputuskan, D14).

### Tahap 3, T3
- [x] **UI3.1 Desain Figma** tombol Impor di Beranda dan layar konteks impor (UI). Selesai 1 Des 2026: frame 16 dan 17.
- [ ] **UI3.1b Desain keadaan yang belum ada:** progres menyalin file besar, format tidak didukung, file di iCloud belum terunduh, ruang penyimpanan kurang.
- [ ] **L3.2 `Meeting.source`** beserta tes migrasi dari database lama.
- [ ] **L3.3 `AudioImporter`** (salin, baca durasi, buat `Meeting` dan `Segment`), dengan tes: format valid, format tidak didukung, file kosong, salinan gagal.
- [ ] **L3.4 Lewati merge untuk satu segmen** di `uploadStep`, dengan tes.
- [ ] **U3.5 Tombol Impor dan `.fileImporter`**, disambung ke sheet konteks yang sudah ada.
- [ ] **L3.6** Uji di perangkat dengan file `m4a` dan `mp3` pendek, lalu satu file di atas 1 jam.

### Tahap 4, penutup
- [ ] Semua tes lolos, working tree bersih, tidak ada secret atau rekaman nyata di commit.
- [ ] Dokumen diperbarui setelah pemilik setuju: `PRD_MoMentum.md` (requirement impor dan pemutar), `docs/handover.md` (nama service baru), `docs/architecture.md` (alur langkah 2), `docs/release-notes.md`.
- [ ] Catat file yang membengkak untuk sesi refactor. `MeetingProcessor.swift` sudah 345 baris.

## G. Keputusan terbuka

| # | Keputusan | Dibutuhkan sebelum | Usulan | Status |
|---|---|---|---|---|
| D10 | Gejala persis kegagalan upload | L1.1 | Pemilik mencatat dari percobaan kemarin | **Sebagian terjawab 1 Des 2026:** rekam selesai, keluar app, kunci HP, upload langsung gagal. Masih kurang: pesan error di layar 13 atau Riwayat, jaringan Wi-Fi atau seluler |
| D11 | Opsi perbaikan merge (A, B, atau C) | L1.3 | A, setelah L1.2 | **belum diputuskan** |
| D12 | Format audio yang diterima impor | L3.3 | Mulai dari `m4a`, `mp3`, `wav`; cek dokumentasi AssemblyAI | **belum diputuskan** |
| D13 | Buka-lewat-share dari Voice Memos atau aplikasi lain | setelah T3 | Ditunda ke rilis berikutnya | **belum diputuskan** |
| D14 | Pemutar: kecepatan putar, kontrol di lock screen, ketuk transkrip untuk loncat | UI2.1 | Dasar dulu (putar, seek, 15 detik); sisanya fase berikutnya | **belum diputuskan** |
| D15 | Pemutar di Detail: bilah tetap di bawah atau tab sendiri | UI2.1 | Bilah tetap di bawah | **Dipakai di desain** (frame 19), menunggu persetujuan |
| D16 | Memakai font Rubik di app (butuh file font di bundle, lisensi dicek, daftar di Info.plist) atau tetap font sistem | sebelum U2.5 | Putuskan bersama penyelarasan layar 01 sampai 15 | **belum diputuskan** |
| D17 | Cara mengambil log dari iPhone pemilik: Xcode atau Console.app, atau tombol "Bagikan log diagnostik" di Pengaturan | L1.1 | Mulai dari Xcode; tombol log hanya jika perlu berulang | **belum diputuskan** |

## H. Batasan

- Tidak ada dependency baru. Semua memakai framework bawaan (AVFoundation, UniformTypeIdentifiers, os).
- Jangan membuat enum status meeting baru. Pakai `MeetingStatus` dan `ProcessingStep` yang ada.
- Kontrak `TranscriptionProvider` dan nama di `docs/handover.md` bagian 3 tidak diubah tanpa koordinasi.
- Rekaman dan transkrip nyata tidak di-commit.
