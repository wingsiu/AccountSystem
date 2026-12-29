# AccountSystem — Ark Admin (iOS)

SwiftUI admin app for fingerprint train + payment-photo match.

## Features

1. **Train** — Suggested students needing payee fingerprints. Select one, then add **several** payment screenshots (Photos picker or WhatsApp Share → Ark Admin) until the app says **Enough** (≥2 payee names + ≥3 tokens, or ≥3 photos with a payee).
2. **Match** — Pick a payment photo, Vision OCR + server match → select invoices → confirm pay + attach photo.
3. **Bank rule** — Ark Education / known company FPS → `bank=0`; PayMe / personal / other → `bank=1` (overridable).

## Setup

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. Signing defaults to the personal team in `Config/Signing.xcconfig` (`986P48D4V4`). Override in gitignored `Config/Signing.local.xcconfig` if needed.
3. Generate and open:
   ```bash
   cd frontend-ios
   xcodegen generate
   open ArkAdmin.xcodeproj
   ```
4. In Xcode: enable App Group `group.com.alpha.arkadmin` for both targets (Capabilities).
5. Run on a device (Share Extension needs a real device for WhatsApp).

## API (NAS)

Default bases: `http://192.168.0.109:8090` (LAN) / `http://ans4u.myds.me:8090` (remote).

New endpoints:

- `GET /api/v1/payer-fingerprints/suggest`
- `POST /api/v1/payer-fingerprints/parse-photo` (multipart `ocr_text`)
- `POST /api/v1/payments/match-photo`
- Existing: `POST /payer-fingerprints/learn`, `POST /payments/batch-update`, receipt-photo upload

Login: `POST /api/v1/auth/login` → JWT Bearer.
