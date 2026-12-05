# Architecture

    Cellular network ── Samsung S23 FE (Gateway)                    iPhone (Companion)
                        SmsReceiver / CallReceiver                  SwiftUI screens
                        Hub ── SqlStore (SQLite event log)          AppModel ── Storage (JSON + Keychain)
                        DpbServer  :47800  <── Wi-Fi, TCP ────────  GatewayLink (Network.framework)
                        NsdManager _dpb._tcp ── Bonjour ──────────  NWBrowser
                        BlePoke (GATT peripheral) ── BLE alerts ──  BleAlerts (central, background mode)

- The gateway is the source of truth. Every SMS and call change is stored with an increasing sequence number before it is sent.
- The iPhone asks for everything after its last sequence number, so nothing depends on being online at the right moment.
- `android/core` has no Android imports and is tested on the JVM. `android/app/src` holds the platform code.

## Deviations from the requested stack, and why
| Requested | Used | Reason |
|---|---|---|
| Jetpack Compose | Native Views | Google Maven was not reachable from the build machine |
| Room | SQLiteOpenHelper | same |
| Coroutines | Threads and one executor | same (no extra libraries) |
| OkHttp WebSocket | Length-prefixed encrypted frames over TCP | No dependency on either platform, encryption built in |
| Android Studio / Gradle | `android/build.sh` (aapt2, kotlinc, dx, apksigner) | Android Gradle Plugin was not reachable |
| compileSdk current | compileSdk 23 stubs, targetSdk 33, minSdk 28 | Only API 23 stubs available; newer calls use reflection (`Compat.kt`) |

If the project is later moved to a Gradle build with current SDK, `core` carries over unchanged.
