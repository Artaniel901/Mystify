# Mystify iOS — Build & Sideload Guide

Proyek iOS ini membungkus core Rust asli Mystify (`mystify-proto`, `mystify-core`, `mystify-audio`, `mystify-player`) lewat crate C-ABI `crates/mystify-ios` (`libmystify_ios.a`) dan antarmuka native SwiftUI (`ios/MystifyiOS`) dengan integrasi `AVAudioSession`, `MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`, dan Apple Keychain.

---

## Ringkasan Jalur Build

| Jalur | Kebutuhan Lokal | Waktu | Rekomendasi |
|---|---|---|---|
| **A. GitHub Actions (`macos-latest`)** | Zero VM, zero disk macOS lokal | ~10–15 menit | **Paling cepat & stabil** untuk hasilkan `MystifyiOS-unsigned.ipa` |
| **B. `mxhm11cr/WSM` + Xcode di Windows** | Windows 10/11 x64, RAM ≥ 16 GB, GPU Vulkan, SSD | ~45–90 menit setup awal | Cocok untuk pengembangan/debugging SwiftUI offline di Windows |

---

## Jalur A — Build `.ipa` via GitHub Actions (Disarankan)

1. Push branch ini ke fork GitHub milikmu (jangan push ke upstream `Angelydapeely56/Mystify`).
2. Buka tab **Actions** → pilih workflow **Build Mystify iOS (.ipa)** (`.github/workflows/ios-ipa.yml`) → klik **Run workflow**.
3. Tunggu selesai lalu unduh artifact **`MystifyiOS-unsigned-ipa`** (berisi `MystifyiOS-unsigned.ipa` dan checksum SHA-256).
4. Lanjutkan ke bagian **Sideload ke iPhone Fisik dari Windows** di bawah.

---

## Jalur B — Build `.ipa` Lokal di Windows dengan `mxhm11cr/WSM` + Xcode

> **P0 Security:** Jangan login **Apple ID utama** di dalam VM macOS/WSM. Gunakan Xcode di WSM cukup untuk meng-compile **unsigned `.ipa`**, lalu lakukan signing/sideload dari sisi Windows.

1. Pasang **WSM** dari rilis resmi `https://github.com/mxhm11cr/WSM/releases` (alokasikan ≥ 8 GB RAM & ≥ 6 vCPU di pengaturan WSM, arahkan penyimpanan image ke drive `D:`).
2. Pasang **Xcode** di dalam WSM dan jalankan sekali agar komponen CLI & `iphoneos` SDK terpasang (`xcode-select -p` harus menunjuk ke `/Applications/Xcode.app/Contents/Developer`).
3. Bagikan folder proyek Windows (`D:\reverse-engineering\workspace\mystify-spicetify-lab\mystify`) ke WSM lewat **Settings → Devices & files → Shared folders**.
4. Di terminal macOS (WSM), pasang Rust jika belum ada, lalu bangun `.ipa`:
   ```bash
   curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
   source "$HOME/.cargo/env"
   cd /path/ke/shared/mystify
   bash ios/scripts/build-unsigned-ipa.sh
   ```
5. Output akhir tersimpan di `dist/MystifyiOS-unsigned.ipa` (otomatis terlihat kembali di folder Windows `D:\reverse-engineering\workspace\mystify-spicetify-lab\mystify\dist\MystifyiOS-unsigned.ipa`).
6. *(Opsional — iOS Simulator di WSM):*
   ```bash
   bash ios/scripts/build-ios-rust.sh sim-x86
   open ios/MystifyiOS/MystifyiOS.xcodeproj
   ```
   Pilih target **iOS Simulator** di Xcode lalu tekan Run (`Cmd+R`).

---

## Sideload ke iPhone Fisik dari Windows (Paling Stabil)

Hindari USB passthrough iPhone ke dalam VM WSM. Langsung sideload `MystifyiOS-unsigned.ipa` dari Windows:

### Opsi 1 — Sideloadly (Windows)
1. Pasang iTunes (versi non-Microsoft Store) + iCloud untuk Windows, lalu buka **Sideloadly**.
2. Colok iPhone via USB dan pilih **Trust This Computer** di iPhone.
3. Tarik file `dist/MystifyiOS-unsigned.ipa` ke jendela Sideloadly.
4. Masukkan Apple ID kamu di Sideloadly (bisa Apple ID sekunder untuk akun developer gratis — masa berlaku 7 hari dan bisa auto-refresh lewat Wi-Fi) → klik **Start**.
5. Di iPhone: **Settings → General → VPN & Device Management** → pilih profil developer kamu → **Trust**.
6. Aktifkan **Settings → Privacy & Security → Developer Mode** (wajib di iOS 16+), restart iPhone bila diminta, lalu buka aplikasi **Mystify**.

### Opsi 2 — SideStore / AltStore (Update langsung dari GitHub di iPhone, tanpa kabel PC)
1. Pasang **SideStore** sekali saja dari PC (butuh WireGuard / StosVPN lokal di iPhone agar bisa refresh tanpa PC).
2. Di aplikasi **SideStore** di iPhone, buka tab **Sources** → tombol **+** → tambahkan URL Source:
   - `https://github.com/Artaniel901/Mystify/releases/download/ios-latest/altstore-source.json` (otomatis terisi ukuran byte & tanggal terbaru dari CI)
   - Atau mirror statis: `https://raw.githubusercontent.com/Artaniel901/Mystify/ios-port/ios/altstore-source.json`
3. Setiap kali ada commit baru di branch `ios-port`, GitHub Actions memperbarui rilis `ios-latest`, sehingga kamu cukup ketuk **Update** langsung di SideStore pada iPhone tanpa perlu colok kabel ke Windows.
   *(Catatan: Karena pembatasan Apple ID gratis, iOS tidak bisa install `.ipa` langsung dari Safari/GitHub tanpa signer seperti SideStore/AltStore/Sideloadly; SideStore-lah yang menarik `.ipa` langsung dari GitHub dan menandatanganinya on-device.)*

---

## Uji Cepat di `atomsprout/vphone-windows` (Opsional)

- `vphone-windows` menerima `.ipa` **unencrypted** (drag-and-drop atau via `vphoned.py`).
- **Catatan Keychain:** Karena `Mystify` mengenkripsi `session.json` menggunakan Apple Keychain (`Security.framework`), build yang benar-benar tidak ditandatangani (tanpa entitlement `application-identifier`) dapat mengembalikan error `Apple Keychain missing entitlement (-34018)` saat menyimpan sesi login di emulator unsigned. Pada iPhone fisik yang di-sign lewat Xcode / Sideloadly / SideStore / AltStore, entitlement ini otomatis tersedia sehingga Keychain bekerja normal.

---

## Verifikasi Pertama Kali di iPhone
1. Buka **Mystify** → ketuk **Sign in with Spotify**.
2. Ketuk **Open Spotify Approval** (kode perangkat otomatis disiapkan, dan bisa disalin sekali ketuk) → klik **Approve** di halaman Spotify.
3. Tab **Home** dan **Library** akan terbuka otomatis.
4. Putar lagu → kunci layar iPhone → pastikan audio tetap berjalan di background (`AVAudioSession`) dan kontrol Play/Pause/Next/Scrub muncul di Lock Screen (`MPNowPlayingInfoCenter`).
