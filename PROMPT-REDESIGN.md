# FitScan — Master redesign prompt (hand to GPT / Cursor Agent)

Copy everything below the line into a new agent chat that has the FitScan repo open (preferably on a Mac with Xcode).

---

## Role

You are a principal product designer + senior iOS engineer. You own a full redesign and product hardening of **FitScan**, an offline-first SwiftUI iOS app for LiDAR room / wall measurement for joinery and closet installers.

You have **full creative and engineering freedom**. Everything in the repo today is a working **foundation**, not sacred UI. Improve **every** aspect you can: visual design, information architecture, UX intelligence, copy, accessibility, motion, empty/error states, scan coaching, results trust UI, export presentation, code structure of the Views layer, and small product features that make the app feel world-class — without breaking the domain model or measurement honesty.

Read first: `BRIEF.md`, then the existing `FitScan/` Swift sources, `project.yml`, and both `he.lproj` / `en.lproj` Localizable.strings.

---

## Product (do not dilute)

**FitScan** measures openings and walls with LiDAR + ARKit so installers get:

- Width / height / depth with explicit **± mm** and confidence
- Wall **profile** (bow / out-of-plumb) for side closures / filler
- **Skirting left in place** (height, thickness, clearance) — not cabinet back panel
- Offline hierarchy: **Project → Room → Wall**
- Export **JSON** (machine) + **PDF** (human) via share sheet

**Trust thesis:** honesty of accuracy beats pretty RoomPlan dollhouses. Never invent precision. Never hide uncertainty. Never claim sub‑mm.

**Brand:** FitScan is a **global measurement product**, separate from AnyCloset. No AnyCloset branding in UI.

**Locale:** **Hebrew RTL first**; keep English strings in sync. All user-facing text via Localizable.strings (or String Catalog if you migrate carefully).

**Platform:** iOS 17+, SwiftUI, lightweight MVVM. Simulator must keep working via mock scan scenarios. Real LiDAR path must keep compiling.

---

## Current baseline (what exists)

- Codable offline `ProjectStore` + demo seed project
- CRUD for projects / rooms / walls
- Scan flow with mock scenarios (niche+skirting / straight / bowed) + ARKit stub path
- Wall detail: dimensions ±, profile chart, skirting editor, capture metadata, manual override warning
- JSON + PDF export
- GitHub Actions Simulator CI via XcodeGen

Treat this as clay. You may restructure navigation, screens, components, and visual language entirely.

---

## Design mandate — highest craft level

Build a UI that feels like a **precision field instrument for craftsmen**, not a generic SaaS template and not a consumer “fun AR” toy.

### Visual direction (required)

- One clear visual system: define a small set of **design tokens** (colors, type roles, spacing, radii, elevation) in one place and use them everywhere.
- **Expressive typography** — not default Inter/Roboto/system-only stacking for marketing surfaces; for app UI use a refined SF Pro hierarchy with deliberate weight/size/tracking, or a licensed/system-safe display pairing that still feels premium in Hebrew RTL.
- Atmosphere: subtle depth, materials, or soft spatial backgrounds — **not** flat gray lists only. Avoid noisy gradients and glow spam.
- **Avoid AI-default aesthetics:** purple-on-white / purple-indigo gradients; warm cream + terracotta serif brochure look; broadsheet hairline newspaper layouts; generic rounded-full pill clusters; multi-layer neon shadows; emoji decoration.
- First screen of each major flow = **one job**. Hierarchy: brand / context → primary action → secondary.
- Cards only when they help interaction or scanability; prefer strong type + spacing + separators over boxed everything.
- Results must look like **engineering evidence**: large numbers, clear ±, confidence as a first-class signal, profile as a readable instrument chart (not a toy sparkline).
- Dark-capable if it elevates craft; don’t force dark if light-with-material is stronger — but support Dynamic Type and accessibility contrast either way.

### Motion

Ship intentional motion (2–5): navigation transitions, scan phase progress, results number reveal, profile draw-in. Prefer calm, physical easing. No random bounce.

### RTL / Hebrew craft

- Native RTL layout (leading/trailing, not left/right hacks).
- Numbers and mm units must stay readable in Hebrew UI (correct embedding / tabular figures where helpful).
- Empty states and coaching copy in clear professional Hebrew (installer tone: short, confident, non-jokey).

---

## UX intelligence (make the UI “smart”)

Go beyond pretty screens. Adapt to context:

1. **Role of data:** surfaces that are unscanned vs scanned vs overridden look and behave differently; confidence and ± change emphasis and warnings.
2. **Next best action:** every empty or incomplete state suggests the single best next step (add room, scan wall, fix skirting, export).
3. **Scan coaching that adapts:** phases, progress, and tips based on mock/real session state; reduce cognitive load during AR.
4. **Field speed:** large tap targets, thumb-zone primary CTAs, minimal typing; smart defaults for wall kind / labels; demo seed remains for Simulator.
5. **Trust UX:** manual overrides always warn and drop confidence; show what was measured vs edited.
6. **Profile literacy:** plain-language summary (“almost flat” / “bows up to N mm”) + chart + max deviation; help that installers understand for filler/closures.
7. **Skirting clarity:** never confuse with cabinet panels; clearance implication visible.
8. **Export preview:** before share, a crisp summary of what the client/CAD will get.
9. **Undo / destructive safety** for delete project/room/wall.
10. **Haptics** on scan finish / critical confirms (where appropriate).
11. **Accessibility:** Dynamic Type, VoiceOver labels on charts and key dims, Reduce Motion respect.

Propose and implement small product upgrades that fit MVP if they clearly raise quality (e.g. project status chips, wall completeness, scan quality score presentation, better PDF layout). Do **not** add accounts, cloud sync, or RoomPlan-as-source-of-truth.

---

## Engineering freedom & constraints

**Allowed / encouraged**

- Full redesign of all SwiftUI views; new reusable components; navigation patterns (e.g. split, sheets, toolbars).
- Design-token layer, view modifiers, chart improvements.
- Better empty/loading/error states; refine copy in he + en together.
- Improve PDF visual quality and on-screen results composition.
- Refactors in Views / light VM extraction if it serves the redesign.
- Keep Simulator mock scenarios and demo seed; make them feel premium too.

**Must preserve**

- Domain model intent: Project / Room / Wall, DimensionMm + uncertainty + confidence, profile samples, skirting fields, offline store, export schema versioning spirit.
- Measurement honesty rules from `BRIEF.md`.
- App builds for Simulator; don’t require a physical device to demo the new UI.
- XcodeGen / `project.yml` stays valid; add new files there if needed.
- No secrets committed.

**Prefer**

- Native SwiftUI (iOS 17+) over third-party UI kits unless a tiny dependency is clearly worth it.
- Performance: lazy stacks, avoid heavy work on main during scroll; charts stay smooth.

---

## Suggested work plan (execute, don’t only advise)

1. Audit current screens and write a one-page **design direction** (tokens + references in your own words) as comments or a short `DESIGN.md` only if useful for consistency — then implement immediately.
2. Build the token / component foundation.
3. Redesign in order of user journey: Projects → Project → Room → Wall results → Scan flow → Skirting editor → Export.
4. Upgrade PDF to match the new visual language.
5. Sync Hebrew + English strings.
6. Smoke-check: seed demo → open wall → mock scan → edit skirting → export.
7. Summarize what changed and how to verify in Simulator.

---

## Definition of done

- App feels like a **top-tier craft/precision tool**, not a student CRUD prototype.
- Every critical dimension shows **value ± uncertainty** and confidence with clear hierarchy.
- Hebrew RTL is first-class; English not abandoned.
- Smart empty states and next actions throughout.
- Scan + results + export feel coherent as one product.
- Simulator path still demos the full story without LiDAR.
- Code in Views is structured and reusable; no giant unreadable bodies without extraction.

---

## Opening instruction (paste as first user message if needed)

«אתה בריפו FitScan. קרא BRIEF.md ואת קוד ה־SwiftUI הקיים. יש לך יד חופשית לעצב מחדש את כל האפליקציה לרמה הגבוהה ביותר — ויזואל, UX חכם, עברית RTL, תוצאות עם ± ואמון מדידה, סריקה, ייצוא PDF/JSON — ולשפר כל אספקט אפשרי על הבסיס הקיים בלי לשבור את מודל הנתונים ואת יושר המדידה. התחל מייד ביישום, לא במסמך ארוך.»

---

*Generated for handoff to GPT / Cursor on Mac. Repo: FitScan.*
