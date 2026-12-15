# DimScan — Product & Engineering Brief

> Hand this file to a new Cursor agent in the FitScan repo (product name: **DimScan**):
> «תקרא את BRIEF.md ותתחיל לפתח לפי הסדר שבו.»

**Owner:** Noam  
**Related product:** AnyCloset (closet design web app) — DimScan is a **separate, global** measurement product, not AnyCloset-only branding.  
**Platform:** iOS (iPhone Pro / Pro Max with LiDAR). Android later if needed.  
**Primary language (UI):** Hebrew RTL first; English strings ready for localization.

---

## 1. What DimScan is

Mobile app that measures rooms with **LiDAR + ARKit** so furniture / closet / joinery installers get:

- Width / height / depth of openings and walls
- **Wall profile** (out-of-plumb / bow) for side closures
- **Skirting** left in place: height, thickness, clearance implications
- Explicit **uncertainty (± mm)** on every critical dimension
- Offline-first project → room → wall hierarchy
- Export JSON (machine) + PDF (human / client)

**Trust thesis:** Compete on honesty of accuracy (show ±), wall profile for caulk/filler (~5 mm typical), and ownership of measurements tied to a project — not on “pretty RoomPlan dollhouse.”

---

## 2. Target accuracy

| Goal | Value |
|------|--------|
| Critical linear dims (width/height of opening) | **±3–5 mm** under good scan conditions |
| Typical closure / caulk allowance | ~**5 mm** per side (user-editable later) |
| Device | iPhone **Pro / Pro Max** with LiDAR required for MVP |

Do **not** claim sub-mm. Always surface confidence / ± on results UI and exports.

**Do not use RoomPlan as the source of truth for numbers.** RoomPlan can be optional visualization later; MVP numerics come from **ARKit mesh / raycast / plane / custom profile sampling**.

---

## 3. Domain model

```
Project
  └── Room[]
        └── Wall[]  (or Opening / Surface — start with Wall)
              └── Measurement[]
```

### Project
- `id` (UUID)
- `name`
- `clientName?`, `address?`, `notes?`
- `createdAt`, `updatedAt`
- `rooms: [Room]`

### Room
- `id`, `projectId`
- `name` (e.g. «חדר הורים», «מסדרון»)
- `floorLevel?`, `notes?`
- `walls: [Wall]`

### Wall (measure target)
- `id`, `roomId`
- `label` (e.g. «קיר צפון», «נישה שמאל»)
- `kind`: `.fullWall` | `.niche` | `.opening` | `.custom`
- Dimensions (nullable until scanned):
  - `widthMm`, `heightMm`, `depthMm?`
  - Each with `± uncertaintyMm` and `confidence` (low/medium/high)
- **Profile:** polyline or samples along width at several heights  
  `profileSamples: [{ xMm, deviationMm, heightMm }]`  
  Used for side closures / filler estimate
- **Skirting (left in place):**
  - `skirtingPresent: Bool`
  - `skirtingHeightMm`
  - `skirtingThicknessMm`
  - Derived / stored: `clearanceHintMm` (how much cabinet toe / side must clear)
- Capture metadata: device model, iOS version, scan duration, mesh triangle count, timestamp
- Optional: thumbnail / snapshot image path

### Measurement (optional finer grain)
- Named reading on a wall (e.g. «רוחב במידה נמוכה», «גובה שמאל»)
- `valueMm`, `uncertaintyMm`, `method` (lidarRaycast / meshSlice / manualOverride)

**Persistence:** local JSON or SwiftData / Codable files under Application Support. Cloud sync is **not** MVP.

---

## 4. Core user flows (MVP)

1. **Projects list** → create / open / delete project  
2. **Project detail** → list rooms → add room  
3. **Room detail** → list walls → add wall / “סרוק קיר”  
4. **Scan session (ARKit)**  
   - Coaching UI: walk slowly, light wall, cover full height  
   - Capture mesh / planes  
   - User marks left/right edges (or auto-detect + confirm)  
   - Sample wall profile at 2–3 heights  
   - Optional skirting measure (height + thickness)  
5. **Results**  
   - Show W × H (±), profile chart (simple), skirting summary  
   - Edit / override with warning that override drops confidence  
6. **Export**  
   - JSON (schema versioned)  
   - PDF one-pager per room or wall  
   - Share sheet  

---

## 5. Technical stack

| Layer | Choice |
|-------|--------|
| Language | Swift 5.9+ |
| UI | SwiftUI |
| 3D / measure | ARKit + RealityKit (LiDAR mesh) |
| Project gen | XcodeGen (`project.yml`) — no checked-in `.xcodeproj` required if generated in CI |
| Min iOS | 17 (or 16 if forced; prefer 17) |
| Architecture | lightweight MVVM: Models / Services / Scanning / Views |
| Offline | default; no login in MVP |

### Suggested folder layout (already stubbed on disk)

```
FitScan/
  BRIEF.md                 ← this file
  README.md                ← build / Codemagic instructions
  project.yml              ← XcodeGen
  codemagic.yaml           ← IPA cloud build
  FitScan/
    App/                   FitScanApp.swift, AppState
    Models/                Project, Room, Wall, Measurement, Uncertainty
    Services/              ProjectStore, ExportService
    Scanning/              ScanSession, MeshProfiler, DimensionEstimator
    Views/
      Projects/
      Rooms/
      Scan/
      Results/
    Export/                JSON + PDF builders
    Resources/             Localizable, Assets
    Utilities/             Units (mm), Formatters
  ci/                      helper scripts if needed
```

---

## 6. Scanning pipeline (MVP stub → real)

**Phase A (ship UI + stubs):**  
Fake / demo dimensions so SwiftUI flow works on Simulator.

**Phase B (device):**  
1. `ARWorldTrackingConfiguration` + scene reconstruction (mesh)  
2. User aligns to wall; capture mesh slice  
3. Estimate width/height from mesh bounds or dual raycasts to corners  
4. Profile: sample points along horizontal line(s); `deviationMm` vs best-fit plane  
5. Attach ± from residual / frame stability / coverage score  

**Hard rules:**  
- Numbers never invent precision beyond reported ±  
- Simulator path must not crash (feature-detect LiDAR)  
- Privacy: camera/LiDAR usage strings in Info.plist (Hebrew + English)

---

## 7. Export JSON (draft schema)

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
            "profileSamples": [
              { "xMm": 0, "deviationMm": 0, "heightMm": 1200 }
            ],
            "skirting": {
              "present": true,
              "heightMm": 80,
              "thicknessMm": 14
            }
          }
        ]
      }
    ]
  }
}
```

AnyCloset (or other CAD) can ingest this later; **do not hard-couple** branding or API to AnyCloset in MVP.

---

## 8. Cloud Mac / IPA (no local Mac required)

User has **no Mac**. Build IPA in the cloud:

1. **Codemagic** (preferred for solo iOS) or GitHub Actions `macos-latest`  
2. Repo must include: `project.yml` or Xcode project, `codemagic.yaml`, signing docs  
3. Apple Developer account needed for device install / TestFlight  
4. Document in README:  
   - How to generate Xcode project (`xcodegen generate`)  
   - Codemagic env vars (certificates, profiles)  
   - TestFlight vs ad-hoc  

Do **not** confuse with Android APK — this product is **IPA**.

---

## 9. Non-goals (MVP)

- Full RoomPlan dollhouse as measurement source  
- Multi-user cloud sync / accounts  
- Android  
- Automatic furniture BOM  
- Sub-mm marketing claims  
- Deep AnyCloset UI embedding (export JSON is enough for now)

---

## 10. Implementation order (for the new agent)

1. **Scaffold:** `project.yml`, Info.plist, assets, `FitScanApp`, tab/navigation shell  
2. **Models + ProjectStore** (Codable persistence)  
3. **SwiftUI:** Projects → Rooms → Wall detail (CRUD)  
4. **Scan UI shell** + Simulator mock results  
5. **ARKit scan session** stub → real mesh profile on device  
6. **Export** JSON + simple PDF  
7. **README + codemagic.yaml** for cloud IPA  
8. Polish Hebrew copy, empty states, ± display everywhere  

---

## 11. Product decisions already locked

- Global app name **DimScan** (not AnyCloset Measure); Bundle ID `com.dimscan.app`  
- Hierarchy **Project → Room → Wall**  
- Skirting = left-in-place height + thickness + clearance awareness  
- Wall **profile** for closures / ~5 mm caulk context  
- Always show **±**  
- Offline-first  
- Cloud Mac for IPA when ready to install on iPhone  
- Refine copy / UX later with GPT if needed; Cursor builds the app  

---

## 12. Open questions (do not block MVP)

- Exact App Store category / keywords  
- Paid vs free / seat licensing  
- Whether niche vs full-wall needs separate scan UX  
- PDF branding (logo later)  
- Import into AnyCloset timeline  

When unsure, prefer a working offline MVP over perfect architecture.

---

*Last updated: 2026-03-14 — from AnyCloset planning chat, for FitScan repo handoff.*
