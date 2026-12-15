# DimScan

iOS app that measures rooms with **LiDAR + ARKit** for furniture / closet / joinery installers.

App display name: **DimScan** · Bundle ID: `com.dimscan.app` (Xcode target/scheme still `FitScan`).

- Hierarchy: **Project → Room → Wall**
- Critical dims with honest **± mm** and confidence
- Wall **profile** (bow / out-of-plumb) for side closures
- **Skirting** left in place: height, thickness, clearance
- Offline-first local persistence (JSON under Application Support)
- Export **JSON** (machine) + **PDF** (human)

Product brief: [`BRIEF.md`](BRIEF.md)

## Requirements

| Item | Value |
|------|--------|
| Language | Swift 5.9+ |
| UI | SwiftUI |
| 3D / measure | ARKit + RealityKit (mesh) |
| Min iOS | 17.0 |
| Device (real scan) | iPhone **Pro / Pro Max** with LiDAR |
| Simulator | Supported with **mock** scan results |

## Project layout

```
FitScan/
  BRIEF.md
  README.md
  project.yml          ← XcodeGen
  codemagic.yaml       ← cloud IPA
  FitScan/
    App/
    Models/
    Services/
    Scanning/
    Views/
    Export/
    Resources/
    Utilities/
```

## Generate Xcode project

Requires [XcodeGen](https://github.com/yonaskolb/XcodeGen) on a Mac (or CI):

```bash
brew install xcodegen
cd /path/to/FitScan
xcodegen generate
open FitScan.xcodeproj
```

No checked-in `.xcodeproj` is required if you always generate from `project.yml`.

## Local run

1. Open `FitScan.xcodeproj` in Xcode 15+.
2. Select an iPhone simulator → Run. Scan flow uses **mock dimensions**.
3. On a LiDAR device: AR mesh capture → tap left/right edges → profile + W×H with ±.
   Simulator / non-Pro: mock results (never crashes).

Camera / LiDAR usage strings are in `Info.plist` + `he.lproj` / `en.lproj` `InfoPlist.strings`.

## Cloud Mac — Free first (Simulator)

You do **not** need a paid Apple Developer account to verify the project compiles on a real Mac/Xcode in the cloud.

### Option A — Codemagic (recommended)

1. Create a free [Codemagic](https://codemagic.io) account.
2. Push this repo to GitHub / GitLab / Bitbucket and connect it in Codemagic.
3. Run workflow **`DimScan Simulator (Free)`** (`ios-simulator` in `codemagic.yaml`).
4. Download the `DimScan-simulator.zip` artifact if the build is green.

No certificates, no App Store Connect, no paid team.

### Option B — GitHub Actions

Push to GitHub → Actions runs [`.github/workflows/ios-simulator.yml`](.github/workflows/ios-simulator.yml) on `macos-14`.

### What Free gets you vs Paid

| Goal | Free Apple ID | Paid Developer ($99/yr) |
|------|---------------|-------------------------|
| Cloud compile / Simulator build | Yes | Yes |
| Install on your iPhone via Codemagic IPA | No (impractical) | Yes |
| TestFlight | No | Yes |
| Real LiDAR testing on device | Only with a Mac + cable + Xcode | Easy via TestFlight |

**Honest limit:** Free + cloud Mac = prove the app **builds**. Real LiDAR on a Pro still needs a device install path (paid + TestFlight, or a Mac with Xcode + free 7-day install).

## Cloud IPA later (Paid)

Workflow **`DimScan IPA (Paid)`** in `codemagic.yaml`:

1. Enroll in [Apple Developer Program](https://developer.apple.com/programs/).
2. In Codemagic: Apple team, certs/profiles for `com.dimscan.app`, App Store Connect API key.
3. Align integration name `app_store_connect: DimScan` with Codemagic UI.
4. Run `ios-ipa` → IPA / TestFlight.

This product builds an **IPA**, not an Android APK.

## Export JSON (schema v1)

```json
{
  "schemaVersion": 1,
  "app": "DimScan",
  "exportedAt": "ISO-8601",
  "project": {
    "id": "...",
    "name": "...",
    "rooms": [
      {
        "id": "...",
        "name": "...",
        "walls": [
          {
            "id": "...",
            "label": "...",
            "widthMm": 1802,
            "widthUncertaintyMm": 4,
            "heightMm": 2405,
            "heightUncertaintyMm": 5,
            "confidence": "medium",
            "profileSamples": [{ "xMm": 0, "deviationMm": 0, "heightMm": 1200 }],
            "skirting": { "present": true, "heightMm": 80, "thicknessMm": 14 }
          }
        ]
      }
    ]
  }
}
```

AnyCloset (or other CAD) can ingest this later — no hard brand coupling in MVP.

## MVP status

| Step | Status |
|------|--------|
| Scaffold + XcodeGen | Done |
| Models + ProjectStore | Done |
| SwiftUI CRUD | Done |
| Scan UI + Simulator mock | Done |
| ARKit real mesh profile | Done (device LiDAR; Simulator stays mock) |
| Export JSON + PDF | Done |
| Codemagic IPA workflow | Config ready |

## Accuracy policy

Target **±3–5 mm** under good conditions. Do **not** claim sub-mm. Never invent precision beyond reported ±. RoomPlan is **not** the source of truth for numbers.
