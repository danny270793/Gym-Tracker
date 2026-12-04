# Gym Tracker — SwiftUI (iOS 26, Liquid Glass)

Native port of the [Flutter app](../flutter). Same Supabase project, same
`gym_` tables, RPCs and offline cache layout, so both apps can be used side by
side with the same account.

Requires **Xcode 26** and the **iOS 26 simulator/SDK**.

## Quick start

```sh
cp swift/GymConfig.example.plist swift/GymTracker/Resources/GymConfig.plist   # then fill in real values
open swift/GymTracker.xcodeproj
```

The values are the same as the Flutter `.env.json` (`SUPABASE_URL`,
`SUPABASE_ANON_KEY`). Without the file the app shows a "not configured" screen.
The `gym_` migration has to be applied to that project first (supabase repo).

## Offline sync (device copy)

The app is local-first. After the first successful download, every screen reads a copy kept
on the device (`Application Support/gym_local/<userId>/ledger.json`, written atomically), and every
change is applied to that copy first and queued as ONE action: a routine or a workout travels
with its exercises and sets, a nutrition or sleep entry is one row. The queue is sent when the
device is online (at start, when the connection returns, after each change, on pull to refresh) to
the RPC `gym_apply_action` in the supabase repo, which applies the whole action in a transaction and
remembers its id, so a resend writes nothing twice.

- Edits send only the changed columns: two devices editing different fields keep both; the same
  field is last write wins.
- The only conflict is editing something that was deleted on another device. A banner and the
  Sync screen then offer "Keep mine" (brings it back) or "Use the other version".
- Sign-out warns about unsent changes and erases this user's copy.
- Photos need a connection (storage has no queue). Without the new RPC on the server, sync fails
  and changes stay queued, so apply the `gym_apply_action` migration first.

Pure logic is in `GymCore/Offline` (`LocalLedger`, `LedgerAction`) and the engine in
`GymData/Offline` (`LedgerSync`, `LedgerBuilders`, `DeviceLedger`). The old direct path stays when no
copy is attached.

## Behind a corporate network

If sign-in fails with `NSURLErrorDomain -1200` / `-9802`, a corporate network
service is inspecting TLS and the simulator doesn't trust its root CA. Each
simulator has its own trust store, separate from the Mac's. Trust the CA in
the booted simulator (or pass `all`):

```sh
swift/scripts/trust_dev_proxy_cert.sh path/to/corporate_root_ca.pem
swift/scripts/trust_dev_proxy_cert.sh path/to/corporate_root_ca.pem all
```

Keep the certificate out of git (`*.pem` is ignored). The app needs no code
change.

## Layout

| Path | What |
|---|---|
| `Packages/GymCore/Sources/GymCore` | Entities, Monday-based weeks, lb/kg conversion, dashboard stats, exercise progress and workout building. No I/O. |
| `Packages/GymCore/Sources/GymData` | Supabase repository (`gym_*` tables), offline JSON cache, legacy device-data upload, and the device copy with its sync queue (`Offline/`). |
| `Packages/GymCore/Tests` | Swift Testing suites; the Flutter `test/` cases are ported here. |
| `GymTracker/App` | App entry, session model, preferences (language, theme, Face ID, weight unit), tab shell. |
| `GymTracker/Features` | Dashboard, workouts, plan, exercises, settings. |
| `GymTracker/Components` | Labels, dates, linked lb/kg fields. |
| `GymTracker/Resources` | Assets and `Localizable.xcstrings` (English and Spanish). |

The project uses a synchronized folder, so new files under `GymTracker/` are
picked up by Xcode automatically.

## Tests

```sh
cd swift/Packages/GymCore && swift test
```

## Strings

`Localizable.xcstrings` is generated from the Flutter `.arb` files (same keys,
ICU plurals become `key#one` variants) plus `scripts/swift_only_strings.json`.
After changing either:

```sh
python3 -I swift/scripts/arb_to_xcstrings.py
```

## Design (Liquid Glass)

The Flutter bottom bar becomes a floating glass tab bar that minimizes on scroll:

- **Dashboard** — this week vs last week, 8-week volume and reps, sets and reps per muscle, strength trends, personal records.
- **Workouts** — today's plan, history, and the logging screen (check sets, edit reps and load, add exercises). Changes save automatically.
- **Plan** — assign a routine to each weekday, edit routines.
- **Exercises** — library with muscles, equipment, load type (weight or stack discs) and reference photos.

Settings (email, password, Face ID, language, theme, lb/kg) opens from the toolbar. Loads are stored in pounds; disc exercises stay a plain count and stay out of the pound volume. Glass is used on the tab bar and sign-in controls, not on list content.
