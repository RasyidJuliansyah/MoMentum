# Rencana: Live Activity rekaman di layar kunci (waveform dan durasi)

Dibuat 2 Des 2026. Status: **rencana, belum ada kode.** Permintaan pemilik project: saat merekam, layar kunci tetap menampilkan gelombang suara yang bergerak halus beserta durasi rekaman.

## 0. Jalur

- Branch kerja: `feat/live-activity-recording`, satu branch per tahap. Commit kecil per tugas yang lolos tes.
- Wilayah: `Services/` dan `Info.plist` milik sesi Logic. Tampilan widget dan desain Figma milik sesi UI (lihat `docs/handover.md`). Target Xcode baru disentuh bersama.
- Tidak ada dependency pihak ketiga. ActivityKit dan WidgetKit adalah framework bawaan iOS.

## A. Tujuan dan kriteria selesai

Fitur ini disebut **Live Activity** (ActivityKit). Widget biasa tidak bisa muncul di layar kunci sebagai kartu yang diperbarui selama rekaman berjalan.

Selesai jika, di iPhone 11 dengan iOS 26:

1. Setelah rekaman dimulai lalu HP dikunci, kartu "Merekam" tampil di layar kunci dan di Dynamic Island (pada HP yang punya).
2. Durasi berjalan tanpa putus selama rekaman, dan berhenti menghitung saat rekaman dijeda atau terpotong telepon.
3. Gelombang suara bergerak mengikuti level suara sungguhan, bukan animasi hiasan.
4. Kartu hilang saat rekaman disimpan, dibatalkan, atau app dihentikan paksa.
5. Rekaman, proses upload, dan baterai tidak terganggu (rekaman tidak putus walau Live Activity gagal dibuat).

## B. Fakta teknis dan batasnya

Tanda keyakinan: **[doc]** tertulis di dokumentasi Apple yang terbaca, **[forum]** laporan developer, belum terkonfirmasi, **[kode]** dibaca dari repo ini, **[uji]** hanya bisa dipastikan lewat uji di perangkat.

| # | Fakta | Dampak ke rencana |
|---|---|---|
| B1 | Rekaman tetap berjalan saat layar kunci karena `UIBackgroundModes` berisi `audio`. [kode: `Info.plist`] | App tetap hidup, jadi bisa memperbarui Live Activity dari proses app sendiri. Server push tidak diperlukan. |
| B2 | `AudioRecorder.tick()` mengambil level tiap 0,2 detik (5 kali per detik) dan menyimpannya di `levels`. [kode] | Data gelombang sudah ada. Tinggal menentukan berapa yang dikirim ke layar kunci. |
| B3 | Live Activity dimulai dari app yang sedang foreground. [doc: sesi WWDC26 223, "any time your app is running in the foreground"] | Mulai saat tombol rekam ditekan, bukan dari background. |
| B4 | Sistem **mengabaikan** `withAnimation` dan `.animation` di Live Activity dan memakai waktu animasinya sendiri. Teks mendapat transisi blur, gambar mendapat transisi bawaan. Transisi yang bisa dipilih: opacity, move, slide, push. [doc ActivityKit, dari ringkasan pencarian; halaman aslinya gagal terbaca penuh] | **Gelombang tidak bisa dianimasikan sendiri secara kontinu.** Gerak hanya terjadi saat data diperbarui. Ini batas terbesar fitur ini. |
| B5 | `Text(timerInterval:)` berjalan sendiri tanpa pembaruan dari app. [doc, ringkasan pencarian] | Durasi bisa benar-benar halus dan hemat. Untuk jeda dipakai parameter `pauseTime` (perlu dikonfirmasi di SDK sebelum dipakai). |
| B6 | Pembaruan dari app dibatasi sistem. Kunci `NSSupportsLiveActivitiesFrequentUpdates` meminta jatah lebih besar, tetapi pengguna dapat mematikannya sendiri di Pengaturan. Angka jatah tidak tertulis di sumber yang terbaca. [doc sesi WWDC23 10185; angka: tidak diketahui] | Laju pembaruan tidak boleh diasumsikan. Harus diukur (tugas S0) dan didesain agar tetap layak saat dibatasi. |
| B7 | Satu Live Activity aktif maksimal 8 jam, lalu dihapus sistem dari Dynamic Island. Di layar kunci bisa tampil sampai 12 jam total. [doc, tafsir 8+4 jam dari forum] | Rekaman lebih dari 8 jam kehilangan kartunya walau rekaman jalan terus. Meeting umumnya 1 sampai 2 jam, jadi diterima dan dicatat. |
| B8 | Data `ContentState` maksimal 4 KB. [doc, ringkasan pencarian] | 30 level berukuran 1 byte jauh di bawah batas. |
| B9 | Pembaruan setelah tampilan Always-On: animasi ditahan sistem untuk hemat baterai. [doc] | Layar kunci yang redup tidak akan menganimasikan gelombang sama sekali. Tampilan harus tetap terbaca statis. |
| B10 | Proyek memakai berkas `project.xcproj` format baru (JSON), bukan `.pbxproj`. Hanya ada target app, tes unit, dan tes UI. [kode] | Menambah target Widget Extension di berkas ini belum pernah dicoba. Risiko ditangani di S0. |

Sumber yang dibaca (cek ulang sebelum dijadikan acuan, sebagian halaman dimuat lewat JavaScript dan tidak terbaca penuh):
[Displaying live data with Live Activities](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities),
[Update Live Activities with push notifications, WWDC23](https://developer.apple.com/videos/play/wwdc2023/10185/),
[Live Activities essentials, WWDC26](https://developer.apple.com/videos/play/wwdc2026/223/),
[forum: max duration](https://developer.apple.com/forums/thread/797676),
[forum: budget exceeded](https://developer.apple.com/forums/thread/799505).

## C. Pendekatan gelombang yang "halus"

Karena B4, kehalusan sungguhan (60 fps) tidak mungkin. Yang bisa dicapai adalah **kesan gerak yang mulus** lewat tiga keputusan:

1. **Durasi lewat timer sistem** (B5). Angka detik berganti sendiri tanpa memakai jatah pembaruan.
2. **Gelombang berupa riwayat yang bergeser.** `ContentState` memuat 30 batang (level 0 sampai 255, satu byte). Tiap pembaruan, batang baru masuk dari kanan dan sisanya bergeser ke kiri. Mata membaca ini sebagai gelombang yang berjalan, walau hanya berganti sekali per pembaruan.
3. **Pembaruan sekitar satu kali per detik**, tiap batang adalah nilai puncak dari lima sampel terakhir. Satu batang per detik berarti jendela 30 detik. Kalau sistem menolak laju ini (B6), turunkan ke satu pembaruan per 2 detik dan lebarkan tiap batang. Kalau uji memperlihatkan 5 kali per detik masih diterima, naikkan, tetapi hanya dengan kunci `NSSupportsLiveActivitiesFrequentUpdates`.

Cadangan jika hasil S0 mengecewakan: kartu hanya menampilkan durasi, titik rekam berkedip lewat transisi, dan satu batang level terakhir. Fitur tetap berguna, hanya gelombangnya lebih sederhana.

## D. Arsitektur

- **Target baru** `MoMentumWidgets` (Widget Extension, bundle `com.skolla.MoMentum.Widgets`), berisi `ActivityConfiguration` untuk tampilan layar kunci, Dynamic Island compact, expanded, dan minimal.
- **Berkas bersama** `RecordingActivityAttributes` (`ActivityAttributes` dengan `ContentState`: `levels: [UInt8]`, `isPaused: Bool`, `timerStart: Date`, `pausedAt: Date?`). Dipakai oleh app dan extension, jadi anggota kedua target.
- **`RecordingActivityController`** di `Services/`, memantau `AudioRecorder` dan mengatur siklus hidup Live Activity: mulai, perbarui, jeda, akhiri. Dibuat di balik protokol `RecordingActivityClient` supaya tes tidak memanggil ActivityKit sungguhan.
- **Pemetaan murni** `RecordingActivityState.make(levels:elapsed:isPaused:)` menghasilkan 30 batang dan tanggal timer. Fungsi ini diuji unit.
- **Info.plist** app: `NSSupportsLiveActivities = YES`, dan `NSSupportsLiveActivitiesFrequentUpdates = YES` hanya jika S0 menunjukkan perlu.
- **Pemulihan:** saat app diluncurkan, akhiri Live Activity yatim (`Activity.activities`) yang tidak punya rekaman berjalan.
- **Privasi:** kartu layar kunci tidak menampilkan judul meeting secara bawaan (D18), karena layar kunci terlihat orang lain.

## E. Risiko

| Risiko | Peluang | Penanganan |
|---|---|---|
| Target Widget Extension tidak bisa ditambah lewat `project.xcproj` dari terminal | Sedang | S0 mencobanya lebih dulu. Jika gagal, target dibuat lewat Xcode (satu kali, kira-kira 5 menit) dan sisanya dikerjakan di kode. |
| Pembaruan dibatasi sistem sehingga gelombang tersendat | Sedang sampai tinggi | Desain di bagian C sudah memakai laju rendah. Ukur di S0. |
| Akun Apple gratis membatasi pendaftaran App ID baru untuk extension | Gugur | Build untuk perangkat berhasil dengan tanda tangan untuk app dan extension (2 Des 2026). |
| Live Activity gagal dibuat (dimatikan pengguna, batas jumlah aktif) | Sedang | Rekaman jalan terus. Kegagalan hanya dicatat di log diagnostik. Pengaturan menampilkan petunjuk jika `areActivitiesEnabled` bernilai false. |
| Pembaruan tiap detik menambah konsumsi baterai | Rendah, karena rekaman audio sudah menahan CPU | Ukur selisih baterai pada rekaman 30 menit di S0. |

## F. Daftar tugas berurutan

### Tahap 0, spike (satu sesi, hasilnya menentukan sisanya)
- [x] **S0.1** Target Widget Extension ditambah (3 Des 2026, lihat catatan di bawah). Berkas proyek **tidak** bisa ditanami extension dari terminal; Xcode yang menulisnya.
- [ ] **S0.2** Uji di iPhone 11 (build Debug punya pemilih laju di Pengaturan, "Laju layar kunci (uji)"): perbarui 1 kali per detik, 1 kali per 2 detik, lalu 5 kali per detik. Catat apakah tersendat, dibatasi, atau berhenti (pemilik project menonton layar kunci, log di `diagnostics.log`).
- [ ] **S0.3** Ukur baterai dan pastikan rekaman tidak putus. Putuskan laju final dan apakah kunci `FrequentUpdates` dipakai.

**Catatan S0.1 (2 Des 2026):**
- Percobaan dari terminal gagal: sekitar 40 nama fase dan belasan kunci dependensi dicoba, `.appex` tidak pernah masuk ke `PlugIns`. Hanya `compile-sources`, `frameworks`, `resources`, dan `headers` yang dikenal sebagai nama fase, dan kunci tak dikenal diabaikan tanpa peringatan.
- Setelah pemilik project menambah target lewat Xcode, format penanamannya terbaca: fase objek `{"kind": "copy", "name": "Embed Foundation Extensions", "bundle-base-path": "plugins-directory"}` di target app, plus `target-membership` pada produk `.appex` yang menunjuk fase itu (`"MoMentum/copy/Embed Foundation Extensions"`), dan `dependencies` ke target extension.
- Koreksi yang perlu setelah Xcode menulis proyek: `IPHONEOS_DEPLOYMENT_TARGET` extension terisi `27.2` (app 26.0), diubah ke `26.0`. Bundle id extension: `com.skolla.MoMentum.MoMentumWidgets`, produk `MoMentumWidgetsExtension.appex`.
- Folder `Shared/` menjadi anggota dua target (`MoMentum` dan `MoMentumWidgetsExtension`) untuk `RecordingActivityAttributes`.

### Tahap 1, Logic
- [x] **L1** `RecordingActivityState` (pemetaan level ke batang, tanggal timer saat jeda), dengan tes.
- [x] **L2** Protokol `RecordingActivityClient` dan `RecordingActivityController`, dengan tes memakai klien tiruan: mulai saat rekam, perbarui, jeda dan lanjut, akhiri saat simpan atau batal, gagal dibuat tidak mengganggu rekaman.
- [x] **L3** Sambungkan ke `AudioRecorder` dan `RecordingView`, lalu akhiri Live Activity yatim saat peluncuran.
- [x] **L4** Log diagnostik (mulai, diakhiri beserta jumlah pembaruan, gagal dimulai, dimatikan di Pengaturan iPhone).

### Tahap 2, UI
- [ ] **UI1** Desain Figma: kartu layar kunci, Dynamic Island compact, expanded, dan minimal, dengan primary color biru dan font Rubik sesuai desain lain. Termasuk keadaan jeda.
- [~] **UI2** Tampilan widget (versi spike sudah ada di `MoMentumWidgets/RecordingLiveActivity.swift`, belum mengikuti Figma) di target extension, pratinjau Xcode untuk tiap keadaan (merekam, dijeda, hening).
- [ ] **UI3** Petunjuk di Pengaturan jika Live Activity dimatikan di iPhone.

### Tahap 3, uji dan penutup
- [ ] **T1** Uji di iPhone 11 untuk empat skenario: kunci layar 10 menit, telepon masuk saat merekam, force-quit saat merekam, rekaman lebih dari 8 jam (sekali, untuk mencatat perilaku).
- [ ] **T2** Perbarui `docs/architecture.md`, `docs/handover.md`, dan catatan rilis.

## G. Keputusan terbuka

| # | Pertanyaan | Usulan | Status |
|---|---|---|---|
| D18 | Tampilkan judul meeting di layar kunci? | Tidak, tampilkan "Merekam" saja. Pilihan di Pengaturan menyusul jika perlu. | belum diputuskan |
| D19 | Tombol Jeda dan Stop di kartu layar kunci (butuh App Intent, iOS 17 ke atas)? | Fase berikutnya, bukan versi pertama. | belum diputuskan |
| D20 | Terima gerak gelombang per detik (kesan mulus, bukan 60 fps)? | Ya, sesuai bagian C. Putuskan final setelah S0.2. | belum diputuskan |
| D21 | Lanjut jika akun Apple gratis terbentur batas App ID? | Tunggu hasil S0.1. | belum diputuskan |
| D22 | Isi Dynamic Island compact: ikon mikrofon di kiri, timer di kanan? | Ya. | belum diputuskan |
| D23 | Rekaman lebih dari 8 jam: kartu hilang tanpa pengganti? | Diterima, dicatat di catatan rilis. | belum diputuskan |

## H. Batasan

- Tanpa dependency baru. Jangan buat enum status baru di model.
- Rekaman adalah prioritas pertama: kegagalan di jalur Live Activity tidak boleh menghentikan, menjeda, atau menunda rekaman.
- Log tidak memuat judul, agenda, atau isi rekaman.
- Angka batas Apple di bagian B bisa berubah antarversi iOS. Cek ulang sebelum S0 dijadikan dasar keputusan.
