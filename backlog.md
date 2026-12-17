# Zeekr 7X iOS Backlog

Future feature ideas and enhancements tracked for upcoming releases.

## Security & Access

- **Local PIN / Biometric (Face ID & Touch ID) Protection for Closures**
  - Add an optional app-level PIN and/or `LocalAuthentication` (Face ID / Touch ID) prompt before opening the **Frunk**, **Power Tailgate**, and **Charge Port**.
  - Store a salted SHA-256 hash of the PIN in iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), with per-closure toggles in Settings (since the EU TSP cloud APIs themselves do not require a PIN for `RDU`, `RDU_2`, or `RDO`).
  - Include brute-force lockout protection and a reusable root-level Nordic PIN keypad sheet.
