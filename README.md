<div align="center">

<img src="docs/images/app-icon.png" alt="Zeekr 7X Nordic App Icon" width="92" />

# Zeekr 7X · Nordic iOS Companion

**A Scandinavian-minimalist native SwiftUI companion app crafted for the 2025/2026 European Zeekr 7X Privilege AWD.**

[![iOS 17+](https://img.shields.io/badge/iOS-17.0%2B-0B0D0C?style=flat-square&logo=apple&logoColor=F4F6F5)](Zeekr7X.xcodeproj)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-Observation-1B5E42?style=flat-square&logo=swift&logoColor=white)](Zeekr7X/ViewModels/VehicleStore.swift)
[![Architecture](https://img.shields.io/badge/800V-EU%20Spec-34D399?style=flat-square&labelColor=141715)](Zeekr7X/Models/VehicleState.swift)
[![Themes](https://img.shields.io/badge/Themes-Nordic%20Night%20%26%20Frost-1A1E1C?style=flat-square)](Zeekr7X/Theme/NordicTheme.swift)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-34D399?style=flat-square&labelColor=141715)](Zeekr7X.xcodeproj)

[Highlights](#highlights) · [Trip Orchestrator](#trip-orchestrator--future-date-scheduled-trips) · [Studio Twin](#live-vehicle-state-studio-gallery) · [Themes](#adaptive-nordic-themes) · [Architecture](#architecture) · [Quick Start](#quick-start) · [Specifications](#2026-zeekr-7x-privilege-awd-eu-specs)

<br />

<img src="docs/images/hero-banner.png" alt="Zeekr 7X European Forest Green Metallic and Nordic iOS Companion App" width="100%" />

</div>

---

## Designed Like the Car It Controls

Built in pure SwiftUI with zero external package dependencies, **Zeekr 7X Nordic** pairs a tailored digital studio twin of the **European Forest Green Metallic 7X Privilege AWD** (contrasting gloss-black roof, clean EU front visor, 21-inch 5-petal alloys, orange 4-piston calipers, Charcoal Black Nappa interior) with real-time 800V telemetry, spatial climate control, and direct Zeekr EU TSP cloud connectivity.

<div align="center">
  <img src="docs/images/screens-showcase.png" alt="Zeekr 7X iOS Real App Screenshots: Nordic Night Front 3/4, Nordic Night Side Profile, Nordic Frost Front 3/4, Nordic Frost Side Profile" width="100%" />
</div>

---

## Highlights

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Full-Scene Studio Twin</h3>
      <p>Swipe across three studio camera angles (<strong>Front 3/4</strong>, <strong>Profile</strong>, <strong>Rear 3/4</strong>) backed by 22 theme-matched Light &amp; Dark high-resolution renders. Layers synced Matrix LED double-flash animations, glasshouse heating/cooling mist, 800V charge-port glow, and pulsing Sentry optical indicators.</p>
    </td>
    <td width="50%" valign="top">
      <h3>Spatial Nappa Cabin Climate</h3>
      <p>Interactive cabin control for 3-zone heat-pump preconditioning, 3-level front seat heating &amp; ventilation, heated steering wheel, rear seat warmth, and thermal spectrum targeting—plus one-tap <em>Defrost</em> and <em>Warm All</em> presets.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>800V Charging &amp; Telemetry</h3>
      <p>Monitor peak DC fast-charging up to <strong>420 kW</strong> and 3-phase <strong>22 kW AC</strong> sessions, set target charge limits, toggle <strong>3.3 kW V2L</strong> export, switch between dynamic and WLTP range, and queue <a href="#trip-orchestrator--future-date-scheduled-trips"><strong>Future-Date Scheduled Trips</strong></a> synced automatically in the background via the Trip Orchestrator &amp; <code>BGTaskScheduler</code>.</p>
    </td>
    <td width="50%" valign="top">
      <h3>Temperature-Driven Atmosphere</h3>
      <p>Subtle seasonal ambient particles (Winter snow crystals, Spring blossoms, Summer motes, Autumn leaves) automatically adapt to live exterior vehicle temperature and calendar date. Tap the exterior temperature badge to toggle the effect cleanly on or off.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Direct EU Cloud &amp; Offline Demo</h3>
      <p>Explore immediately with realistic offline telemetry out of the box, or connect directly to the <strong>Zeekr EU TSP Cloud</strong> (<code>eu-snc-tsp-api-gw.zeekrlife.com</code>) with HMAC-SHA256 request signing, encrypted Keychain persistence, and live HTTP diagnostics.</p>
    </td>
    <td width="50%" valign="top">
      <h3>Seamless Cold Launch &amp; 8pt Grid</h3>
      <p>Synchronized <code>UILaunchScreen</code> handoff into an edge-dissolved full-bleed <code>LaunchLoadingView</code> with vector Zeekr split-portal emblem, custom cubic-bezier motion curves (<code>NordicAnimation</code>), strict 8pt spacing, and tabular numeric typography.</p>
    </td>
  </tr>
</table>

---

## Trip Orchestrator & Future-Date Scheduled Trips

Zeekr's native EU TSP `/charge/setTravelPlan` endpoint only supports 7 recurring ISO weekday slots (`Mon–Sun`). The **Trip Orchestrator** bridges that hardware/cloud constraint so you can schedule unlimited specific calendar dates and weekly repeats with automatic rolling promotion to the vehicle.

<div align="center">
  <img src="docs/images/trip-orchestrator.png" alt="Zeekr 7X Trip Orchestrator and Future-Date Scheduled Trips UI and Rolling 7-Day Sync Pipeline" width="100%" />
</div>

| Stage / Capability | How It Works |
| :--- | :--- |
| **Unlimited Future-Date Queue** | Schedule specific future calendar dates and departure times (one-off or weekly repeating) in [`ChargingView.swift`](Zeekr7X/Views/Charging/ChargingView.swift), with granular Battery Preconditioning, Cabin Preconditioning (AC), and Steering Wheel Heating toggles plus a Master Switch. |
| **Rolling 6.5-Day Car Promotion** | [`VehicleStore.swift`](Zeekr7X/ViewModels/VehicleStore.swift) promotes trips within a 156-hour (6.5-day) window to **Armed on Car** (deduplicating the soonest departure per ISO weekday `1–7` so trips 7+ days out never collide early), keeping later trips **Queued** locally. |
| **Zero-Touch Background Sync** | [`Zeekr7XApp.swift`](Zeekr7X/App/Zeekr7XApp.swift) schedules `BGAppRefreshTask` (`*.tripSync`, ~4 h interval) to silently refresh expired EU TSP Keychain sessions and push `scheduleList` + `scheduledTime` to `/charge/setTravelPlan` only when the deterministic plan signature changes. |
| **Automatic Lifecycle Cleanup** | One-off trips auto-prune 15 minutes past departure (`FutureTripSchedule.isExpired` in [`VehicleState.swift`](Zeekr7X/Models/VehicleState.swift)), while weekly repeating trips roll forward automatically. |

---

## Adaptive Nordic Themes

Every screen, studio backdrop, and vehicle photograph automatically adapts between **Nordic Night** and **Nordic Frost**—honoring system appearance or manual selection in Settings without jarring harsh cutouts.

<div align="center">
  <img src="docs/images/themes-comparison.png" alt="Nordic Night Dark Mode vs Nordic Frost Light Mode Comparison" width="100%" />
</div>

| Token | Nordic Night (Dark) | Nordic Frost (Light) | Role |
| :--- | :--- | :--- | :--- |
| `bgPrimary` | `#0B0D0C` | `#F5F6F4` | Primary canvas & launch backdrop |
| `bgElevated` | `#141715` | `#FFFFFF` | Cards, panels, sheet surfaces |
| `bgSurface` | `#1A1E1C` | `#ECEFEA` | Quick actions & segmented controls |
| `accentPine` | `#34D399` | `#1B5E42` | Active telemetry, charging, selections |
| `textPrimary` | `#F4F6F5` | `#111614` | High-contrast tabular values & titles |

---

## Live Vehicle State Studio Gallery

`VehicleCameraAngle.resolvedStudioAssetName` automatically selects dedicated dark-studio (`zeekr7x-*-dark`) or transparent daylight-studio renders to reflect live vehicle hardware states across every angle.

<table>
  <tr>
    <td width="33.3%" align="center" valign="top">
      <img src="docs/images/state-hero-dark.png" alt="Standard Front 3/4 EU Studio" width="100%" />
      <br /><strong>EU Front 3/4 Studio</strong>
      <br /><sub>Clean gloss-black visor &amp; slim LED DRL</sub>
    </td>
    <td width="33.3%" align="center" valign="top">
      <img src="docs/images/state-frunk-open.png" alt="Front Trunk Open State" width="100%" />
      <br /><strong>42 L Frunk Open</strong>
      <br /><sub>Dual-strut open hood with cabin studio glow</sub>
    </td>
    <td width="33.3%" align="center" valign="top">
      <img src="docs/images/state-tailgate-open.png" alt="Power Tailgate Open State" width="100%" />
      <br /><strong>539 L Power Tailgate</strong>
      <br /><sub>Rear 3/4 view with elevated liftgate</sub>
    </td>
  </tr>
  <tr>
    <td width="33.3%" align="center" valign="top">
      <img src="docs/images/state-windows-vented.png" alt="Frameless Windows Vented Profile" width="100%" />
      <br /><strong>Windows Vented</strong>
      <br /><sub>Frameless side profile lowered for cabin vent</sub>
    </td>
    <td width="33.3%" align="center" valign="top">
      <img src="docs/images/state-charging.png" alt="800V DC Charging Rear 3/4" width="100%" />
      <br /><strong>800V DC Connected</strong>
      <br /><sub>Rear-left CCS2 plug with active port aura</sub>
    </td>
    <td width="33.3%" align="center" valign="top">
      <img src="docs/images/state-sunshade.png" alt="Panoramic Sunshade Closed" width="100%" />
      <br /><strong>Panoramic Sunshade</strong>
      <br /><sub>Acoustic opaque roof shade deployed</sub>
    </td>
  </tr>
</table>

---

## Architecture

State flows unidirectionally through `@Observable VehicleStore`, decoupling all SwiftUI views cleanly from the Demo Engine, Zeekr EU TSP client, and Trip Orchestrator.

<div align="center">
  <img src="docs/images/architecture-diagram.png" alt="Zeekr 7X iOS Unidirectional Architecture Diagram" width="100%" />
</div>

### Project Layout

```text
Zeekr7X/
├── App/
│   └── Zeekr7XApp.swift               # App entry point, BGTaskScheduler trip sync, macOS preview window
├── Models/
│   ├── VehicleState.swift             # Immutable vehicle snapshot, specs, doors, seats & telemetry helpers
│   ├── VehicleScheduling.swift        # FutureTripSchedule, Charging/Travel plans & TripOrchestrator
│   ├── VehicleStateMachine.swift      # Visual stage resolver, overlays, guards & state transitions
│   └── VehicleCommandReconciliation.swift # Domain serialization, convergence checks & rollback mapping
├── Theme/
│   └── NordicTheme.swift              # Nordic Night/Frost palettes, 8pt grid, motion curves, seasons
├── ViewModels/
│   └── VehicleStore.swift             # @Observable store, endpoint health, trip sync & command pipeline
├── Services/
│   ├── TSP/
│   │   ├── ZeekrTSPConfig.swift       # Connection profile (host allowlist), config, secrets & errors
│   │   ├── ZeekrTSPRequestSigning.swift # Host 1 HMAC, Host 2 AppSig, RSA (>=2048) & AES-128-CBC VIN
│   │   ├── ZeekrDiagnosticRedactor.swift # Privacy-hardened HTTP diagnostic redactor
│   │   ├── ZeekrTSPWireCodec.swift    # Command encoder & resilient CX1E-EU telemetry parser
│   │   ├── ZeekrEUTSPClient.swift     # Redirect-blocking EU TSP actor client
│   │   └── MockZeekrAPIClient.swift   # Stateful offline demo simulator
│   ├── ZeekrKeychainStore.swift       # Device-only Keychain persistence with Result APIs
│   ├── ProtectedLocalStore.swift      # Backup-excluded Application Support storage + hashed VIN keys
│   ├── DeviceAuthGate.swift           # Optional Face ID / Touch ID / Passcode gate for controls
│   ├── VehicleAutomation.swift        # Trusted zones, policies, geocoding & notifications
│   ├── AutoSentryCoordinator.swift    # Per-VIN serialized Shortcut auto-sentry coordinator
│   └── VehicleIntents.swift           # App Intents adapter for CarPlay/Bluetooth automations
├── Views/
│   ├── RootNavigationView.swift       # NavigationStack, adaptive LaunchLoadingView, toasts
│   ├── Home/                          # HomeView, swipeable 3-angle HeroStageView & VehicleAngleGeometry
│   ├── Controls/                      # Frunk, Tailgate, Windows, Sunshade, Matrix LEDs, Lock
│   ├── Climate/                       # Spatial Nappa cabin, ClimatePresentation & ThermalSpectrumSlider
│   ├── Charging/                      # 800V DC / 22 kW AC telemetry, ChargingPresentation & trips
│   ├── Location/                      # Map view, trusted zones & Sentry Mode 360° perimeter guard
│   ├── Settings/                      # Vehicle specs, theme switcher, biometric lock & EU Cloud diagnostics
│   └── Components/                    # Shared Nordic glyphs, scrub gesture, seasonal particles, nav headers
├── Config/
│   ├── Base.xcconfig                  # Shared safe build settings (no secrets)
│   ├── Debug.xcconfig                 # Includes optional local gitignored Secrets.xcconfig (Debug only)
│   ├── Release.xcconfig               # Excludes local Secrets.xcconfig
│   └── zeekr_secrets.json.template    # Optional Debug-only JSON key template (real secrets gitignored)
│   # Local templates (not shipped): Secrets.xcconfig.template, Local.xcconfig.template
└── Resources/
    └── Assets.xcassets                # Minimalist AppIcon, LaunchBackground, studio vehicle renders
```

---

## Quick Start

### Requirements

- **Xcode 16+** & **iOS 17.0+ SDK** (also supports Apple Silicon macOS desktop preview via `Zeekr7XApp`)
- **Zero third-party packages** — open and run directly in Xcode

### 1. Instant Demo Mode (Zero Setup)

```bash
git clone https://github.com/velusgautam/zeekr-7x-ios-app.git
cd zeekr-7x-ios-app
open Zeekr7X.xcodeproj
```

Select any iOS Simulator (e.g. **iPhone 16 Pro**) and press `Cmd + R`. The app launches immediately in **Demo Mode** with realistic telemetry, interactive controls, seasonal particles, and theme switching.

### 2. Live Zeekr EU Cloud Mode

> [!IMPORTANT]
> **Use a dedicated secondary shared Zeekr account.** Zeekr's EU cloud enforces single-session logins per account—share your car in the official Zeekr app to a secondary email used **only** by this app (not shared with Home Assistant or other integrations) to prevent repeated sign-outs.

> [!WARNING]
> **Never share a Debug build created with real keys.** Enter your extracted signing keys directly in **Settings → EU Cloud** (stored in device-only iOS Keychain). `Secrets.xcconfig` and `zeekr_secrets.json` are excluded from Release builds and used only for local Debug development (note: Debug auto-import reads `zeekr_secrets.json` or Xcode scheme `ZEEKR_*` environment variables).

1. Open **Settings → EU Cloud** in the app and enter your secondary EU account credentials, VIN, and locally extracted EU HMAC signing material (`hmac_access_key`, `hmac_secret_key`, `prod_secret`, `password_public_key`, `vin_key`, `vin_iv`) from [`Wysie/zeekr_key_extractor`](https://github.com/Wysie/zeekr_key_extractor).
2. *(Optional, Debug-only)* Copy the template config files (both destination paths are `.gitignore`d and must **never** be committed):
   ```bash
   cp Zeekr7X/Config/Secrets.xcconfig.template Zeekr7X/Config/Secrets.xcconfig
   cp Zeekr7X/Config/zeekr_secrets.json.template Zeekr7X/Config/zeekr_secrets.json
   ```

---

## 2026 Zeekr 7X Privilege AWD (EU) Specs

| System | Specification |
| :--- | :--- |
| **Battery & Architecture** | 100 kWh gross NMC (94 kWh usable) · 800V electrical platform |
| **WLTP Range & Efficiency** | 543 km WLTP · 19.9 kWh / 100 km |
| **DC & AC Charging** | Up to **420 kW DC** (10–80% in ~16 min) · **22 kW 3-phase AC** (5.5 h) · **3.3 kW V2L** |
| **Powertrain** | Dual-motor AWD · 475 kW (639 hk) · 710 Nm · 0–100 km/h in 3.8 s |
| **Chassis & Clearance** | Active Air Suspension + CDC · 265/40R21 wheels · 172 mm min clearance |
| **Cargo & Dimensions** | 4,787 mm length · 2,900 mm wheelbase · 539 L rear + 42 L frunk · 2,000 kg braked tow |

---

## Acknowledgments & Disclaimer

- Community protocol insights inspired by [`Fryyyyy/zeekr_ev_api`](https://github.com/Fryyyyy/zeekr_ev_api), [`borconi/openzeekr`](https://github.com/borconi/openzeekr), and [`Wysie/zeekr_key_extractor`](https://github.com/Wysie/zeekr_key_extractor).
- **Digital Key:** Native offline ultra-wideband / NFC vehicle key access on Zeekr OS 2.1+ is handled directly via **Apple Wallet**; this companion focuses exclusively on remote telemetry, cabin conditioning, charging, and studio visualization.
- **Disclaimer:** Independent open-source companion app created for personal enthusiast use. Not affiliated with, endorsed by, or sponsored by Zeekr Intelligent Technology Holding Limited. All product names, trademarks, and vehicle designs belong to their respective owners.
