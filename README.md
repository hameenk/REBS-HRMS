# REBS HRMS — Offline-Capable Employee Workspace

An offline-first Flutter application for **REBS HRMS** enabling employees to view their attendance dashboard, perform geofenced check-in/check-out (online or offline), synchronize pending events reliably, and apply for leave.

---

## 1. Architecture

The codebase separates presentation, state management, domain rules, persistence, and network/device I/O:

- **`lib/core/` (Domain, Persistence & Business Rules)**
  - `models.dart`: Immutable/serializable models (`Employee`, `AttendanceEvent`, `DayRecord`, `LeaveRequest`, `AppData`).
  - `rules.dart`: Pure functions for company timezone conversion, Haversine geofence distance (`200 m`), check-in/check-out validation, leave calendar-day calculation, and overlap/balance validation.
  - `store.dart`: `Store` abstraction with `FileStore` (atomic temp-file write + rename JSON persistence) and `MemoryStore` for tests.
  - `api.dart`: `Api` contract and typed exceptions (`ApiUnavailable` for transient/timeout failures vs `ApiRejected` for deterministic 409/422 rejections).
  - `repository.dart`: Coordinates write-ahead local persistence, ordered pending-event sync (`_drain()`), cache refresh, and idempotent leave submission.
- **`lib/data/` (Platform & HTTP Implementations)**
  - `http_api.dart`: `dart:io` `HttpClient` implementation with configurable `timeout` (8s) and `Idempotency-Key` header.
  - `device_location.dart`: `DeviceLocation` (via `geolocator`) + `ConfigurableLocationService` for reviewer GPS simulation.
- **`lib/app_controller.dart` (State Management)**
  - `AppController` (`ChangeNotifier`) exposes loading, refreshing, punching, offline, and error states to the UI without embedding business logic in widgets.
- **`lib/ui/` (Presentation)**
  - `app.dart`: App shell, connectivity/sync banners, reviewer location-simulator menu, and bottom navigation (`Attendance`, `Leave`).
  - `dashboard.dart`: Employee profile, today's status (`Not Checked In`, `Checked In`, `Checked Out`), live elapsed duration, leave balance, latest 5 attendance records, and local device sync log (`Pending sync`, `Synced`, `Rejected`).
  - `leave.dart`: Leave request form (`Casual` / `Sick`, start/end dates, reason), offline guard, and request history with `Pending` / `Approved` / `Rejected` statuses.
- **`mock_server/server.dart`**
  - Standalone Dart HTTP server implementing all endpoints, server-side validation, idempotency deduplication, and repeatable failure scenarios.

### State Management & Dependency Choices
- **State management (`ChangeNotifier` + `ListenableBuilder`)**: Chosen over heavier frameworks (BLoC/Riverpod) because the app has a single employee workspace and two screens. It keeps dependencies minimal, is trivial to test, and avoids boilerplate.
- **Dependencies**:
  - `geolocator`: Cross-platform GPS coordinates, permission handling, and opening app/location settings.
  - `connectivity_plus`: Detects network loss/recovery to trigger automatic sync.
  - `path_provider`: Resolves the OS application support directory for `workspace.json`.
  - `dart:io` `HttpClient`: Used directly in `HttpApi` to avoid extra HTTP package overhead while supporting strict timeouts and `Idempotency-Key` headers.

---

## 2. Event Identity, Idempotency & Offline Sync

1. **Write-Ahead Local Persistence**: Before any network request, `Repository.record()` validates attendance and geofence rules, generates a client-side UUID v4 (`newId()`), appends the `AttendanceEvent` with `SyncStatus.pending`, and atomically persists `workspace.json` (`FileStore`).
2. **Preserved Ordering**: `AppData.events` preserves creation order. `Repository._drain()` sends the oldest `pending` event first and stops immediately on `ApiUnavailable` (network down or timeout) so a check-out can never overtake an unsynced check-in.
3. **Timeout & Retry Idempotency**: Every `POST /attendance/events` request carries the immutable event `id` in both the JSON body and the `Idempotency-Key` header.
   - If the server accepts the event but the response times out (`timeout_after_accept` scenario), the client receives `ApiUnavailable` and keeps the event `pending`.
   - On retry, the same `id` is sent; the server's idempotency store returns the original `201` response without creating a duplicate record, and the client marks it `Synced`.
   - If the server deterministically rejects the event (`409` duplicate or `422` validation), the client marks it `Rejected` with the server's reason.
4. **Leave Submission Idempotency**: `Repository.submitLeave()` reuses the same generated `id` if the user retries the exact same form after an `ApiUnavailable` error.

---

## 3. Production Server Checks

Device-side validation improves UX, but a production server **must** repeat and enforce:
1. **Authentication & Authorization**: Verify the employee identity from a signed token rather than trusting client IDs.
2. **Authoritative Server Time & Timezone**: Never trust device clocks blindly; validate `occurredAt` against server UTC time and the company timezone (rejecting future timestamps or stale replays).
3. **Geofence & Location Integrity**: Recompute Haversine distance against stored office coordinates on the server, check GPS accuracy thresholds, and apply anti-spoofing heuristics.
4. **Attendance State Machine**: Enforce one check-in per working day, check-out only after check-in, and `checkOut >= checkIn` atomically in a database transaction.
5. **Leave Policy & Balance**: Re-validate date ranges, minimum reason length, remaining leave balance (with row-level locking), and overlapping `Pending`/`Approved` requests.

---

## 4. Setup & Running

### 1. Start the Mock HTTP API Server
From the project root:
```bash
dart run mock_server/server.dart
```
- Listens on `http://0.0.0.0:8080` (Android emulator reaches it at `http://10.0.2.2:8080`).
- Optional flags: `--port=8080`, `--scenario=success`.
- Optional environment variables for office config: `OFFICE_LAT`, `OFFICE_LNG`, `OFFICE_RADIUS_M`, `UTC_OFFSET_MIN`.

### 2. Run the Flutter App
```bash
flutter pub get
flutter run
```
To point to a custom host (e.g. a physical device on the same Wi-Fi):
```bash
flutter run --dart-define=API_URL=http://<YOUR_LAN_IP>:8080
```

### 3. Simulating Locations (for Reviewers)
In the app's top-right **AppBar**, tap the location icon (`Icons.my_location`) to switch between:
- **Use real GPS** (default)
- **Simulate: In office** (places device at configured `officeLat, officeLng`)
- **Simulate: Outside office (>200 m)** (places device ~500 m north of the office to trigger the geofence error)

You can also set the initial mode at build/run time:
```bash
flutter run --dart-define=MOCK_LOCATION=in_office
```

### 4. Switching Mock API Scenarios
Switch server behavior at runtime without restarting:
```bash
# Normal responses
curl -X POST http://localhost:8080/_scenario -H "Content-Type: application/json" -d '{"scenario":"success"}'

# 3s slow response
curl -X POST http://localhost:8080/_scenario -H "Content-Type: application/json" -d '{"scenario":"slow"}'

# Client timeout (12s delay)
curl -X POST http://localhost:8080/_scenario -H "Content-Type: application/json" -d '{"scenario":"timeout"}'

# Server accepts event, then times out (tests idempotent retry)
curl -X POST http://localhost:8080/_scenario -H "Content-Type: application/json" -d '{"scenario":"timeout_after_accept"}'

# HTTP 500 server error
curl -X POST http://localhost:8080/_scenario -H "Content-Type: application/json" -d '{"scenario":"server_error"}'

# HTTP 409 duplicate attendance conflict
curl -X POST http://localhost:8080/_scenario -H "Content-Type: application/json" -d '{"scenario":"duplicate_conflict"}'

# HTTP 422 leave validation rejection
curl -X POST http://localhost:8080/_scenario -H "Content-Type: application/json" -d '{"scenario":"leave_rejected"}'

# Reset server state
curl -X POST http://localhost:8080/_reset
```

---

## 5. Tests & Debug APK

Run all unit and widget tests:
```bash
flutter test
```

Build installable debug APK:
```bash
flutter build apk --debug
```
Output APK: `build/app/outputs/flutter-apk/app-debug.apk`.

---

## 6. Assumptions, Limitations & Disclosure

- **Assumptions**: Single preconfigured employee (login out of scope); one attendance session per working day; no overnight shifts; fixed UTC offset company timezone; all calendar days count as leave days.
- **Completed Features**: Employee dashboard (loading/empty/error/offline states), geofenced check-in/out with permission & settings handling, location simulator, write-ahead offline storage (`FileStore`), ordered sync & automatic connectivity-triggered retry, idempotency on timeout, leave application with client + server validation, mock HTTP server with repeatable scenarios, and automated unit/widget tests.
- **Limitations**: Background sync while the app is terminated is out of scope; the mock server stores state in memory (resets on restart).
- **AI Disclosure**: AI coding assistance was used to scaffold/complete the mock HTTP server, reviewer location simulation, automated tests, and documentation. All code has been reviewed and verified against `flutter analyze` and `flutter test`.
