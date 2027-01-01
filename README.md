<div align="center">

<img src="ios/icon-1024.png" width="96" alt="Mystify logo">

# Mystify (Windows & Native iOS Port)

**A fast, native Spotify client in Rust — GPU-rendered on Windows (`wgpu`) and native Rust + SwiftUI on iPhone (`iOS 16+`), with no Electron or Chromium.**

[![iOS Latest Release](https://img.shields.io/badge/iOS%20Release-v0.10.2-2EF2C9?style=flat-square&logo=apple&logoColor=black)](https://github.com/Artaniel901/Mystify/releases/tag/ios-latest)
[![1-Tap iPhone Installer](https://img.shields.io/badge/iPhone-1--Tap%20SideStore%20%2F%20AltStore-15C9A8?style=flat-square)](https://artaniel901.github.io/Mystify/)
[![Upstream Release](https://img.shields.io/github/v/release/Angelydapeely56/Mystify?style=flat-square&color=b69aff&label=upstream)](https://github.com/Angelydapeely56/Mystify/releases/latest)
[![Built with Rust](https://img.shields.io/badge/built%20with-Rust-dea584?style=flat-square)](#build-from-source)
[![MIT license](https://img.shields.io/badge/license-MIT-48c6a9?style=flat-square)](LICENSE)

[**Install on iPhone (1-Tap)**](https://artaniel901.github.io/Mystify/) · [**Download iOS `.ipa`**](https://github.com/Artaniel901/Mystify/releases/download/ios-latest/MystifyiOS-unsigned.ipa) · [**iOS Build Guide**](ios/BUILD-IOS.md) · [**Upstream Windows Releases**](https://github.com/Angelydapeely56/Mystify/releases/latest) · [**Features**](#core-features)

</div>

> **Fork attribution:** This repository is a fork of [Angelydapeely56/Mystify](https://github.com/Angelydapeely56/Mystify) adding a native **iOS port** (`crates/mystify-ios` + `ios/MystifyiOS`) built automatically via GitHub Actions. All original Windows desktop work and MIT license terms remain credited to the upstream Mystify authors.

---

## Install on iPhone (iOS 16+)

Because iOS requires every `.ipa` to be signed, open the **1-Tap Installer page** in **Safari on your iPhone** or download the latest unsigned `.ipa` from [Releases (`ios-latest`)](https://github.com/Artaniel901/Mystify/releases/tag/ios-latest):

[![Open 1-Tap iPhone Installer](https://img.shields.io/badge/Open%201--Tap%20iPhone%20Installer-SideStore%20%7C%20AltStore%20%7C%20Feather-2EF2C9?style=for-the-badge&logo=apple&logoColor=black)](https://artaniel901.github.io/Mystify/)
[![Download Latest iOS IPA](https://img.shields.io/badge/Download%20Latest-.ipa%20(v0.10.2)-16202C?style=for-the-badge&logo=github&logoColor=white)](https://github.com/Artaniel901/Mystify/releases/download/ios-latest/MystifyiOS-unsigned.ipa)

### Option 1 — SideStore / AltStore / Feather (1-Tap on iPhone + Auto-Updates)

1. Open **[https://artaniel901.github.io/Mystify/](https://artaniel901.github.io/Mystify/)** in Safari on your iPhone and tap **Add to SideStore**, **Add to AltStore**, or **Add to Feather** — or paste this Source URL manually inside your app:
   ```text
   https://github.com/Artaniel901/Mystify/releases/download/ios-latest/altstore-source.json
   ```
2. Tap **Get** on **Mystify**. Every new build on `ios-port` automatically updates the `ios-latest` release so you can update directly on your iPhone without a PC.

### Option 2 — TrollStore / LiveContainer / ESign (Direct on iPhone, No PC)

1. Download **[MystifyiOS-unsigned.ipa](https://github.com/Artaniel901/Mystify/releases/download/ios-latest/MystifyiOS-unsigned.ipa)** directly in Safari on your iPhone.
2. Open it from **Files** → **Share** → **TrollStore / LiveContainer / ESign / Feather**.

### Option 3 — Sideloadly (Windows / macOS)

1. Download **[MystifyiOS-unsigned.ipa](https://github.com/Artaniel901/Mystify/releases/download/ios-latest/MystifyiOS-unsigned.ipa)** on your computer.
2. Drag it into **Sideloadly**, connect your iPhone via USB, sign with your Apple ID, and click **Start**.
3. On iPhone: **Settings → General → VPN & Device Management → Trust** your developer profile, and enable **Settings → Privacy & Security → Developer Mode** (iOS 16+).

<details>
<summary><b>What's included in Mystify iOS v2 (0.10.2)</b></summary>

- **Spotify Connect:** Dealer WebSocket integration — register your iPhone as a Connect device, transfer playback seamlessly between iPhone, PC Mystify, speakers, and TVs, with remote volume and auto-handoff pause.
- **Spotify Jam:** Start Jam, copy/share invite links, join via `spotify.link`/code (Listen or Control-Only), live participant list, host Queue-Only toggle, kick, and leave/end Jam.
- **Liquid Glass & Flat UI:** 8 built-in themes (including Mystify Mint), dynamic cover-art accent colors, glass opacity, and ambient glow controls.
- **Desktop-Parity Audio & DSP:** 6-band Basic / 12-band Pro Equalizer, Auto-Preamp, 8 DSP Sound Effects, Real-Time Pitch/Key Shifter (`-12..+12` semitones), Loudness Normalization (LUFS), 4 Shuffle modes, Smart Crossfade, Sleep Timer, A-B Repeat, Lyric Sync Offset, What's New, Friend Activity, Audio Cache manager, and Proxy settings.
- **Native iOS Integration:** Background playback (`AVAudioSession`), Lock Screen & Control Center controls (`MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`), and Apple Keychain-encrypted session storage.

See [`ios/BUILD-IOS.md`](ios/BUILD-IOS.md) to build `.ipa` yourself via GitHub Actions or Xcode.

</details>

---

<p align="center">
  <img src="docs/images/home.webp" alt="Mystify Home page in Liquid Glass layout">
</p>

## About Mystify

Mystify is an independent desktop client for your Spotify library and local music collection, written from the ground up in Rust. Instead of wrapping a web browser in Electron or Chromium, Mystify draws its interface directly on the GPU using a custom `wgpu` UI toolkit (`rust-glass`). That keeps startup quick, scrolling responsive, and memory and VRAM usage low — even while you leave it open all day alongside games or heavy creative apps.

Everything you expect from a daily music player lives in one native window: your playlists and local audio files, word-by-word synced lyrics, a 6/12-band equalizer with a live spectrum, Friend Activity, a followed-artist **What's New** feed, local listening stats, and casting to network speakers. You can pin your library beside an album, unpin it to auto-hide on hover, resize the side panel, switch between translucent **Liquid Glass** and the flat **Mystify** layout, or shrink down to a compact mini player while you work.

> [!CAUTION]
> **Security warning — never run PowerShell commands from strangers:** Automated malware bots on GitHub regularly reply to issues and pull requests pretending to be developers with fake PowerShell "installers" or "fixes". **Mystify has no PowerShell installer or setup script.** Only trust official downloads and replies from [@Angelydapeely56](https://github.com/Angelydapeely56) and [@Livasky](https://github.com/Livasky) on [GitHub Releases](https://github.com/Angelydapeely56/Mystify/releases).

---

## Getting Started

1. Download **`Mystify-*-Setup.exe`** (Windows installer) or **`Mystify-*-Portable.exe`** (standalone, no install required) from [GitHub Releases](https://github.com/Angelydapeely56/Mystify/releases/latest).
2. *(Optional)* Windows builds are currently unsigned. You can verify your download against **`SHA256SUMS.txt`** on the release page:
   ```powershell
   Get-FileHash -Algorithm SHA256 -LiteralPath '.\Mystify-0.10.0-Setup.exe'
   ```
3. Launch Mystify, sign in with your Spotify account, and pick **This computer** in **Devices** to play audio natively. *(Features like Lossless/FLAC audio require a compatible Spotify Premium plan.)*

> **Support development:** Mystify is free and open-source, and every feature stays free for everyone. If you use Mystify daily and want to help support development, you can sponsor on GitHub or leave a voluntary tip on Ko-fi:
>
> [![Sponsor on GitHub](https://img.shields.io/badge/Sponsor%20on-GitHub%20Sponsors-ea4aaa?style=for-the-badge&logo=githubsponsors&logoColor=white)](https://github.com/sponsors/Livasky) [![Support Mystify on Ko-fi](https://img.shields.io/badge/Support%20Mystify%20on-Ko--fi-ff5e5b?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/livasky)

---

## Core Features

### Native Performance & Offline Playback

- **Built directly on the GPU:** Written in Rust with `wgpu`, zero browser processes, fast cached startup, and hardware-accelerated layout and blur shaders.
- **Light on RAM and VRAM:** Large cached tracks stream from disk instead of sitting in memory, offscreen cover textures release automatically when minimized or sent to the system tray, and background repaints throttle down while the window is unfocused.
- **Automatic offline mode & downloads:** Mystify detects connectivity drops automatically and switches to your offline playlist downloads and local music files without needing a restart.
- **Full local music integration:** Scan local folders (MP3, FLAC, OGG, WAV, M4A), play them alongside Spotify tracks, drag them onto **Liked Songs**, and manage liked local tracks right inside your library.

---

### Layouts, Liquid Glass & Themes

Switch freely between **Liquid Glass** (frosted translucent surfaces, subtle moving album backgrounds, and optional **Desktop behind the glass** translucency) and the flat **Mystify** layout. In **Settings → Appearance**, you can tune **Glass blur** and **Glass opacity** sliders natively, turn on **Dynamic accent from cover art** so controls match the album playing, schedule automatic day/night themes, or browse built-in looks in the **Theme Gallery** (including light and dark presets).

<table>
  <tr>
    <td width="50%"><img src="docs/images/spotify.webp" alt="Flat Mystify layout"><br><sub><b>Flat Mystify layout</b> — clean panels, customizable accent colors, and full CSS/JS theming</sub></td>
    <td width="50%"><img src="docs/images/themes.webp" alt="Built-in Theme Gallery"><br><sub><b>Theme Gallery</b> — ready-made presets, copy/paste sharing, and live-reloading custom themes</sub></td>
  </tr>
</table>

---

### Audio Engine, Equalizer & Casting

Mystify uses its own Rust audio pipeline for gapless playback, loudness normalization, Lossless/FLAC streaming (Premium), and smart crossfade (up to 12 seconds, automatically avoiding overlaps between consecutive album tracks).

<p align="center">
  <img src="docs/images/equalizer.webp" alt="Mystify 6 and 12-band Equalizer with live FFT spectrum">
</p>

- **6-band & 12-band Equalizer + Pitch & Key Shifter:** Switch between Basic and Pro bands, load presets, apply sound effects, watch the live FFT frequency spectrum from either **Settings → Audio** or **Full-Screen Mode** (`F11`), and shift pitch/key in real time (`-12` to `+12` semitones) with an interactive 12-key piano and Camelot notation.
- **Per-device audio profiles:** Mystify remembers separate volume, normalization, and EQ settings for each output device (headphones, speakers, DACs), and can auto-pause when a device disconnects.
- **Smarter queue & shuffle:** Right-click Shuffle to pick **Random**, **Balanced** (spreads out artists), **Fresh** (prefers tracks you haven't heard recently), or **Smart shuffle**. Turn on **Keep queue when changing song** in **Settings → Audio → Everyday listening** to hold onto manually queued songs when switching playlists or tracks.
- **Multi-room & device casting:** Control Mystify remotely over **Spotify Connect**, or cast straight from the **Devices** picker to **Google Cast**, **Sonos** (with speaker groups and artwork), and **DLNA/UPnP** receivers on your local network.
  - Mystify streams 192 kbps MP3 to Sonos and DLNA/UPnP receivers. Compatible local MP3s play unchanged. Samsung D-series TVs need a complete, seekable file, so playback can take longer to start.

---

### Synced Lyrics, Discovery & Listening Stats

Lyrics are fetched concurrently from Spotify, LyricsPlus, BiniLyrics, and an LRCLIB search fallback so more of your library has timing data. Word-by-word highlighting tracks lead lines alongside overlapping vocals and supporting backing vocals, with romanization for Japanese, Korean, and Chinese tracks and a per-song timing offset saved via the clock button (applied in the mini player too).

<table>
  <tr>
    <td width="50%"><img src="docs/images/lyrics.webp" alt="Word-by-word synced lyrics"><br><sub><b>Synced lyrics</b> — word-by-word highlighting, overlapping vocals, romanization, and per-song timing offset</sub></td>
    <td width="50%"><img src="docs/images/sections.webp" alt="Customizing Home page sections"><br><sub><b>Customizable Home</b> — reorder or hide shelves, filter Liked Songs by genre/mood chips, and browse What's New</sub></td>
  </tr>
</table>

- **What's New feed:** Click the sparkles button in the header to see recent albums, singles, and EPs from artists you follow, filtered by `All`, `Albums`, or `Singles & EPs`.
- **Discover Weekly customization:** Use Spotify's genre and mood pills above the tracklist to refresh your recommendations. Click the selected pill again, or choose **All**, to return to the weekly mix. Choices appear when Spotify offers them for your playlist.
- **Quick discover & Friend Activity:** Sample new music quickly with **Quick discover** and follow what friends are listening to in the side panel.
- **Discover Weekly dismissals:** Hover a song and click **X** to hide it from that playlist in Mystify. Hidden songs stay hidden for your account on this computer, including during playlist playback. Use **Restore hidden songs** above the list to bring them back. Hiding does not sync dislikes to Spotify.
- **Private local listening history:** Press `Ctrl+H` to inspect your play history and listening stats (up to 100,000 plays). History stays strictly on your machine in `%LOCALAPPDATA%\mystify\listening\` and can be paused or cleared anytime under **Settings → General**.

---

### Everyday Workflow & Shortcuts

Drag single songs or multi-selections onto sidebar playlists, **Liked Songs**, or the Queue; click a liked track's heart to add or remove it across multiple playlists at once; click any cover art to open a zoomable lightbox (up to 300% zoom with drag-to-pan); use **Play once** or **Snooze song** (1/7/30 days) from track menus; and rely on native multi-monitor DPI scaling and touchscreen support.

| Shortcut | Action | Shortcut | Action |
| --- | --- | --- | --- |
| `Ctrl+K` | Global search | `L` / `Q` | Toggle Lyrics / Queue panel |
| `Ctrl+F` | Filter inside playlist or Settings | `Ctrl+Shift+M` | Toggle compact mini player |
| `Ctrl+J` | Jump to currently playing track | `F11` | Toggle Full-Screen Mode |
| `Ctrl+H` | Listening history & stats | `Ctrl+Z` | Undo track removal (within 30 s) |

---

## What's New in 0.10.0

- **High-Hz Liquid Glass rendering & video fixes (Issue #176):** Quality-aware Liquid Glass capture and reach reduction at Reduced/Low graphics settings, multi-monitor refresh-rate detection, and clean NV12 stride and dynamic canvas dimension handling.
- **Smaller binary, lower RAM/VRAM & Storage UI:** OS-specific `wgpu` backends, unified `rustls` TLS (removing `native-tls` and blocking HTTP), compressed embedded locales and fonts (`~1.85 MB` smaller release binary), on-demand system font loading, tighter cover art/page/track caches, lazy-loaded listening history, plus a **Storage & Cache** breakdown with per-category Clear buttons and a Cover cache limit picker under **Settings → System**.
- **Settings redesign & optional Discord Rich Presence (Issue #177):** Collapsible Settings subsections (auto-expanded when searching), an optional pure-Rust **Discord Rich Presence** toggle under **Settings → General** (off by default, clears on pause/close), and a Square cover shape option.
- **Spicetify-class Extension & Theme Platform:** New `Mystify.player` (`setCoverVideo`, `setCoverImage`, `clearCoverOverride`, `setStatusBadge`), `Mystify.lyrics.registerProvider`, and native `Mystify.pages` Custom Pages APIs; URL installer, `@updateURL` update checks, Browse Community link, hot-reload polling, Slider/Color extension settings, and an Extension **Console & Inspector**; Theme Studio `@scheme` color scheme switcher, declarative `@setting` controls, WCAG contrast ratio indicator, and official TypeScript definitions (`docs/mystify.d.ts`).

Read [RELEASE_NOTES.md](RELEASE_NOTES.md) for the full version history.

---

## Customize & Build

Mystify is built to be extended and restyled without touching Rust, and structured cleanly if you want to contribute to the app itself:

| Guide | What it covers |
| --- | --- |
| [**Extension Developer Guide**](docs/extensions.md) | Build one-file JavaScript extensions running in Mystify's sandboxed **QuickJS** runtime. Add toolbar buttons, context menus, keyboard shortcuts, settings panels, modals, playlist tools, and webhooks using `Mystify.*` APIs (plus Spicetify compatibility). Drop any `.js` file onto the window to install. |
| [**Theme & Scripting Guide**](docs/themes.md) | Author custom `.css` themes with variables, fonts, custom wallpapers, and panel/player-bar repositioning, plus optional `<script>` blocks that react to album colors or time of day. Save your file and watch Mystify reload live. |
| [**App Architecture & Contributing**](docs/app.md) | Workspace crate map (`mystify`, `mystify-core`, `mystify-player`, `mystify-audio`, `rust-glass`), state and playback architecture, build/test commands, adding translations across all 12 languages, and crash/debug diagnostics. |

Browse the documentation index in [`docs/`](docs/README.md) or explore starter scripts in [`crates/mystify/src/extensions/examples`](crates/mystify/src/extensions/examples).

---

## Build from Source

All source builds require **[Rust](https://rustup.rs) 1.90 or newer**.

### Windows

Install the **Visual Studio C++ Build Tools** alongside Rust, then build:

```bash
git clone https://github.com/Angelydapeely56/Mystify.git
cd Mystify
cargo build --locked --release -p mystify
```

Cargo outputs the binary to `target/release/Mystify.exe`.

### Linux & macOS (experimental source builds)

> [!NOTE]
> **Platform support:** Official prebuilt releases are **Windows-only**, and we aren't planning official releases for other operating systems right now. Mystify is still evolving and our focus is getting performance and features rock-solid on Windows first. I'm a high school student and don't have macOS hardware to test on, and maintaining official Linux packages across different NVIDIA/Vulkan driver setups adds extra overhead. That said, you're always welcome to clone the repo, build and tweak Mystify locally on Linux or macOS, and open issues or pull requests.

<details>
<summary><b>Linux build steps (Ubuntu/Debian, Fedora, Arch)</b></summary>

Requires Rust 1.90+, a C compiler, a working Vulkan driver (`vulkaninfo`), and audio/SSL/D-Bus/windowing development headers:

```bash
# Ubuntu / Debian
sudo apt install build-essential pkg-config libasound2-dev libpulse-dev libssl-dev libdbus-1-dev libxkbcommon-dev libwayland-dev libx11-dev libxcb1-dev

# Fedora
sudo dnf install gcc pkgconf-pkg-config alsa-lib-devel pulseaudio-libs-devel openssl-devel dbus-devel libxkbcommon-devel wayland-devel libX11-devel libxcb-devel

# Arch Linux
sudo pacman -S base-devel pkgconf alsa-lib libpulse openssl dbus libxkbcommon wayland libx11 libxcb
```

Clone and run:

```bash
git clone https://github.com/Angelydapeely56/Mystify.git
cd Mystify
cargo run --locked --release -p mystify
```

If Wayland misbehaves on your GPU driver, try launching with `WINIT_UNIX_BACKEND=x11`.

</details>

<details>
<summary><b>macOS build steps & running tests</b></summary>

Install Xcode Command Line Tools (`xcode-select --install`) and Rust 1.90+, then:

```bash
git clone https://github.com/Angelydapeely56/Mystify.git
cd Mystify
cargo run --locked --release -p mystify
```

**Run the full test suite (all platforms):**

```bash
cargo test --locked --workspace
cargo test --locked --manifest-path vendor/rust-glass/Cargo.toml
```

</details>

---

## Feedback, Disclaimer & License

- **Bug reports & feature requests:** Search [GitHub Issues](https://github.com/Angelydapeely56/Mystify/issues) first before opening a new one. For bugs or crashes, open **Settings → System → About → Copy debug info** (collects system info, recent sanitized errors, and any crash summary without account, song, or file names). If Mystify crashed, click **Open logs folder** there and attach `last-crash.log` after reviewing it.
- **Independent project:** Mystify is an unofficial client and is not affiliated with, endorsed by, or sponsored by Spotify AB. Spotify and its logo are trademarks of their respective owners. Spotify's terms apply when using its service. All artists, songs, and album covers shown in screenshots are fictional placeholders.
- **License:** [MIT License](LICENSE). Bundled third-party resources with separate terms:
  - [PlayPlay resources](crates/mystify-core/src/playplay/data/NOTICE.md) (CC BY-NC-SA 4.0, non-commercial)
  - [Lyrics reading dictionaries](crates/mystify-core/src/readings/data/NOTICE.md)
  - [Google Cast sign-in](crates/mystify-core/src/cast/NOTICE.md) (MIT, adapted from Spotifast)
