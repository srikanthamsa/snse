<div align="center">

<img src="App/Assets.xcassets/LiveTopHero.imageset/LiveTopHero.png" width="280" alt="Checkmate hero artwork" style="border-radius: 28px;" />

# CHECKMATE

**Ultra-low-latency, 100% local Stockfish 11 chess companion for iOS**  
Real-time screen reading · Floating PiP Move Pill · Dynamic Island · Multi-Board Support

<p>
  <img alt="Platform" src="https://img.shields.io/badge/platform-iOS%2017%2B%20%7C%20iOS%2026%20Liquid%20Glass-black?style=for-the-badge&logo=apple" />
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5.0-F05138?style=for-the-badge&logo=swift&logoColor=white" />
  <img alt="Engine" src="https://img.shields.io/badge/Stockfish-11%20Local-00F5A0?style=for-the-badge&labelColor=0D1117" />
  <img alt="Latency" src="https://img.shields.io/badge/Live%20Latency-39.5%20ms-FFB6CD?style=for-the-badge&labelColor=0D1117" />
  <img alt="Tests" src="https://img.shields.io/badge/Tests-98%2F98%20Passing-2EA043?style=for-the-badge&logo=checkmarx&logoColor=white" />
  <img alt="Zero AI" src="https://img.shields.io/badge/Cloud%20%2F%20AI-Zero%20(100%25%20Offline)-58A6FF?style=for-the-badge&labelColor=0D1117" />
</p>

</div>

---

## Highlights

- **100% Local Stockfish 11** — No cloud APIs, no API keys, no subscriptions. Runs entirely on-device (`-O2` C++ engine + `-O` wholemodule Swift).
- **Real-Time Live Broadcast (`SNSEBroadcast`)** — Reads **Lichess**, **Chess.com**, **TakeTakeTake**, and custom themes directly from ReplayKit video frames with **no starting-position calibration required** for Lichess.
- **Floating PiP Move Pill (`LivePiPController`)** — Draggable Picture-in-Picture pill rendered via IOSurface-backed `AVSampleBufferDisplayLayer`. Shows the best move, coordinates, and live evaluation on top of any chess app — and keeps the app alive legally on a **free Apple Developer account** so both the pill and **Dynamic Island** update live in real time.
- **Liquid Glass UI (`LiquidGlassKit`)** — Built natively with Apple's iOS 26+ `.glassEffect(.clear.interactive())` (with clean frosted fallbacks for iOS 17–25):
  - Draggable fluid **GlassTabs** bottom navigation bar with velocity-reactive lens stretching and haptic detents
  - **GlassButton**, **GlassButtonGroup** (Undo · Redo · Flip), **GlassSwitch**, **GlassRangeSlider**, **GlassCard**, and **GlassBadge**
  - Dual **Light Pastel** (Bubblegum Pink → Lavender → Sky Blue) & **OLED Dark** (Obsidian + Baby Pink `#FFB6CD` + living pastel blobs) themes
- **Plain-English Game Review** — Translates Stockfish moves into human commentary with inline **rounded-border square chips** (`e4`, `f3`), animated eval bar, **Microsoft Fluent 3D** move mood badges, piece traversal glide animations, and instant **Check / Checkmate / Stalemate** detection.
- **Dynamic Island & Lock Screen (`SNSEWidgets`)** — Matches Checkmate's Baby Pink / Mint / Coral palette with bold expanded typography and square coordinate chips.

---

## Real-Device Performance (iPhone 17)

Measured directly from `Documents/snse-live.log` during live Lichess gameplay (`884×1920` NV12 frames):

| Stage | Before (`-Onone`, full render) | After (`-O` wholemodule, Y-plane digest + crop) | Speedup |
| :--- | ---: | ---: | ---: |
| Unchanged frame check | Full render + alloc | **`0.012 ms`** (zero-copy Y-plane digest) | **~190×** |
| Board crop render | `23.9 ms` (`884×1920`) | **`5.6 ms`** (`884×884` cropped) | **4.3×** |
| `BoardReader.read` | `1,588.5 ms` | **`29.7 ms`** | **53.5×** |
| Stockfish 11 (`d6`, `120 ms` cap) | `2.4 ms` | **`3.2 ms`** | Instant |
| **Total end-to-end** | **`1,643.0 ms`** | **`39.5 ms`** | **41.6×** |

---

## Architecture

```mermaid
flowchart LR
    A["Chess App<br/>(Lichess / Chess.com / TakeTakeTake)"] -->|ReplayKit video| B["SNSEBroadcast<br/>(SampleHandler)"]
    B -->|Zero-copy Y-plane digest| C["BoardReader<br/>+ LichessBook"]
    C --> D["BroadcastStockfish<br/>(SF11 · d6 · 8 MB)"]
    D -->|0 ms non-blocking| E["Local Notification<br/>Banner"]
    D -->|127.0.0.1:47831<br/>HTTP/JSON| F["LiveBridgeServer<br/>(Main App)"]
    F --> G["Floating PiP Pill<br/>(AVSampleBufferDisplayLayer)"]
    F --> H["Dynamic Island<br/>& Lock Screen"]
```

---

## Project Structure

| Path | Description |
| :--- | :--- |
| `App/` | Main SwiftUI app (`ContentView`, `LiveBoard`, `LiquidGlassKit`, `LivePiPController`, `LiveBridgeServer`, `SettingsSheet`, `AnalysisPipeline`) |
| `Broadcast/` | ReplayKit Broadcast Upload Extension (`SampleHandler`, `BroadcastStockfish`) |
| `Widgets/` & `Shared/` | ActivityKit Live Activity & Dynamic Island views (`IslandViews`) |
| `Sources/SNSECore/` | Pure Swift board locator, palette estimator, template matching (`LichessBook`), chess rules, SAN, and `MoveExplainer` |
| `Vendor/Stockfish/` | Embedded Stockfish 11 C++ source (compiled with `-O2`) |
| `Tests/SNSECoreTests/` | 98 unit tests covering reading, turn detection, engine, and plain-English coaching |

---

## Quick Start

### Prerequisites
- macOS with **Xcode** (iOS 17+ SDK)
- [`xcodegen`](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- Connected iPhone (free personal Apple Developer account works!)

### Build & Run on Device

```bash
xcodegen generate
open SNSE.xcodeproj
```

Select your iPhone target and press **Run** (⌘R).  
On a free Apple account, trust the developer profile once on iOS:  
**Settings → General → VPN & Device Management → your Apple ID → Trust**.

> **Tip:** If your workspace lives inside **iCloud Drive**, stage to `/tmp/snse-build` and pass `-derivedDataPath /tmp/snse-dd` to avoid `xcodebuild` stalls from cloud-synced metadata.

### Run Tests

```bash
swift test
```

### Using Live Mode (Free Apple Account)
1. Open **Checkmate → Live**.
2. Tap **`SHOW FLOATING PILL`** (drag the pill to any corner).
3. Tap **`START BROADCAST`**, select **Checkmate Live**, and tap **Start Broadcast**.
4. Switch straight to **Lichess**, **Chess.com**, or **TakeTakeTake** — moves update live on both the floating pill and the Dynamic Island.

---

## Notes on Free Apple Developer Accounts
- **7-day signing expiry** is enforced by iOS for personal teams. Use a paid Apple Developer account ($99/yr) for 1-year signing, or SideStore / AltStore for Wi-Fi auto-refresh.
- **No App Groups required:** The Broadcast Extension communicates with Checkmate over localhost (`127.0.0.1:47831`) while active PiP keeps the app running.
- **Custom board themes:** Lichess works out of the box from any position. For other piece sets, add a starting-position screenshot once in **Settings → Board Themes → Add Board Theme**.

---

<div align="center">
  Built for speed, clarity, and zero cloud dependencies.
</div>
