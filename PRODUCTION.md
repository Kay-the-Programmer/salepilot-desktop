# Shipping SalePilot POS (Windows)

A checklist + commands for building and distributing a production release.

## 1. Per-deployment config (`prod.json`)

All environment-specific values are compile-time `--dart-define`s. Copy the
template and fill in real values — `prod.json` is git-ignored:

```bash
cp prod.example.json prod.json
```

| key | what | notes |
|-----|------|-------|
| `API_BASE_URL` | backend base: `https://api.salepilot.space/api` | **required** — the default is `localhost` |
| `BILLING_URL` | web billing page opened from the subscription gate | required for the "Manage subscription" button |
| `GOOGLE_OAUTH_CLIENT_ID` / `_SECRET` | Desktop OAuth client (project `salepilot-ae09f`) | see `GOOGLE_SIGNIN_SETUP.md` |
| `FIREBASE_API_KEY` | Firebase Web API key | defaults to the project key; override only if it changes |

> The app also lets a user change the server URL at the login screen, and that
> choice now **persists** across restarts. Still set `API_BASE_URL` so fresh
> installs point at production out of the box.

## 2. Build prerequisites (one-time, per machine)

```powershell
flutter config --enable-native-assets   # required: transitive objective_c uses native assets
flutter pub get
```

## 3. Release build

```powershell
flutter build windows --release --dart-define-from-file=prod.json
```
Output: `build\windows\x64\runner\Release\salepilot_desktop.exe` (+ DLLs and
`data\` — ship the whole `Release` folder, not just the .exe).

## 4. Package as MSIX installer

`msix_config` is already in `pubspec.yaml`. Easiest path (release build + package
in one go, defines picked up from `prod.json` automatically):

```powershell
.\scripts\build_windows.ps1 -Msix -SkipTests
```

Or manually, after `flutter build windows --release --dart-define-from-file=prod.json`:

```powershell
dart run msix:create --build-windows false
```

### Code signing (required for real distribution)
Unsigned MSIX only installs on machines with **Developer Mode / sideloading**
enabled, and SmartScreen will warn. For real customers you need a code-signing
certificate. In `pubspec.yaml` → `msix_config` set:

```yaml
  publisher: 'CN=Your Company, O=Your Company, C=ZM'   # must match the cert
  certificate_path: path\to\cert.pfx
  certificate_password: <password>
```

Get a cert from a CA (DigiCert, Sectigo, etc.); an EV cert avoids SmartScreen
warnings entirely. Then `dart run msix:create` produces a signed package.

## 5. App metadata to review before shipping
- `pubspec.yaml` `version:` (currently `1.0.0+1`) and `msix_config.msix_version`.
- `msix_config.publisher_display_name` / `display_name`.
- Icon: `windows\runner\resources\app_icon.ico`.

## 6. Pre-ship verification (do this against the real backend)
- [ ] Sign in (email/password **and** Google) against the production backend.
- [ ] Make a sale **offline** (disconnect network) → reconnect → confirm it
      appears server-side exactly once (see idempotency note below).
- [ ] Create / edit / archive / delete a product offline → confirm it syncs.
- [ ] Receive shipment + stock adjustment + stock take → confirm server stock.
- [ ] Process a return.
- [ ] Subscription states: active (normal), past_due (banner), canceled (gate).
- [ ] Pull a fresh catalog while a write is queued → confirm local edits aren't lost.

## Backend idempotency (implemented — deploy required)
The app sends `X-Idempotency-Key` on every queued write. The backend now honors
it via `s-back/src/middleware/idempotency.middleware.ts` (mounted in `index.ts`
before the API routes), backed by an `idempotency_keys` table created on startup
by `init_db.ts`. A retried write replays the cached success response instead of
re-executing, so a sale/product can't be duplicated by an offline-queue replay.

**To activate:** rebuild + redeploy `s-back` (`npm run build`); the table is
auto-created on boot. No client change needed — the desktop already sends the
header and treats `429` (duplicate-in-progress) as retry-later.
