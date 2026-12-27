# Zeekr 7X iOS Backlog

Future feature ideas and enhancements tracked for upcoming releases.

## Security & Access

- **Local PIN / Biometric (Face ID & Touch ID) Protection for Closures**
  - Add an optional app-level PIN and/or `LocalAuthentication` (Face ID / Touch ID) prompt before opening the **Frunk**, **Power Tailgate**, and **Charge Port**.
  - Store a salted SHA-256 hash of the PIN in iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), with per-closure toggles in Settings (since the EU TSP cloud APIs themselves do not require a PIN for `RDU`, `RDU_2`, or `RDO`).
  - Include brute-force lockout protection and a reusable root-level Nordic PIN keypad sheet.

## Charging & Live Activities

- **Charging Live Activity (`ActivityKit`)**
  - Add a Lock Screen and Dynamic Island Live Activity displaying SoC %, charge power (kW), ETA to target, and kWh added.
  - Keep the Live Activity identifier strictly separate from alert notification identifiers so alert notifications are never silently downgraded.
- **Persistent Charging-Session Tracking**
  - Persist charging session start SoC % and kWh in `ProtectedLocalStore` so app relaunches mid-session preserve accurate "kWh added" totals.
  - Add a short grace timer before declaring a session ended to absorb transient `chargerState` / `isCharging` flicker.

## Scheduling & Automation

- **App-Side Dated Climate Start Safety Net**
  - Maintain a secondary local/shortcut-triggered dated climate start queue alongside `/charge/setTravelPlan` (at most 12 entries, >= 15 minutes apart, per-entry target temperature, dropping missed starts instead of firing late).
- **Unconfirmed Trip Notification Reminder**
  - Send a local notification ("Open Zeekr 7X to arm tomorrow's trip") when a scheduled trip under 24 hours away has not yet been confirmed on the vehicle.
