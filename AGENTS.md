# AGENTS.md

SpektoWatch2 is a native Swift/SwiftUI/Metal/Accelerate acoustic measurement app for iOS and watchOS.

## Targets & Layout

- `SpektoWatch2/` — iOS app (audio capture/DSP, Home Screen dashboard, Metal spectrogram, recordings/exporters, Audio Editor).
- `SpektoWatch Watch App/` — watchOS companion + standalone recorder.
- `SpektoWatch2Widget/` — iOS Live Activity extension.
- `SpektoWatch Complications/` — watchOS WidgetKit complications.
- `Shared/` — DSP, `.spekto` v2/v3 measurement I/O, and WatchConnectivity models shared across targets.
- `SpektoWatch2Tests/`, `SpektoWatchTests/`, `SpektoWatch2UITests/` — automated tests.

## Build & Test Commands (macOS / Xcode)

```sh
# Full iOS unit + UI suite
xcodebuild test -project SpektoWatch2.xcodeproj -scheme SpektoWatch2 -testPlan spekto-watch2 -destination 'platform=iOS Simulator,name=iPhone 16'

# Watch unit suite
xcodebuild test -project SpektoWatch2.xcodeproj -scheme SpektoWatchTests -testPlan watch-tests -destination 'platform=watchOS Simulator,name=Apple Watch Series 10 (46mm)'

# PDF snapshot baselines (set RECORD_SNAPSHOTS=YES or use ./scripts/record-snapshots.sh to update)
xcodebuild test -project SpektoWatch2.xcodeproj -scheme SpektoWatch2 -testPlan snapshots -destination 'platform=iOS Simulator,name=iPhone 16'

# Quick smoke subset (iOS + Watch)
./run_tests.sh
```

See `docs/test-plans/README.md` for UI screenshot capture (`scripts/capture-screenshots.py`) and the manual hardware test matrix (`docs/test-plans/manual-test-matrix.md`).

## Hard Invariants

- **Stay 100% native** (Swift / SwiftUI / Metal / Accelerate / AVFoundation).
- **Real-time audio safety:** Never use `NSLock`, file I/O, heap allocations, or `Logger` on audio render callbacks; use `OSAllocatedUnfairLock` and preallocated scratch buffers.
- **WatchConnectivity:** Stream only compact, typed processed frames live; never stream raw audio over `WCSession`. Standalone watch recordings sync after stop via `WCSession.transferFile`.
- **Persistence & file formats:** Preserve `.spekto` v2/v3 reader compatibility (`Shared/MeasurementDataReader.swift`), never overwrite saved user data after a decode failure, and route `UserDefaults`/App Group keys through `Shared/PersistenceKeys.swift`.
- **Conventions:** Use English for code identifiers, put user-visible strings in `SpektoWatch2/Localizable.xcstrings`, and keep shared frequency-band constants in `Shared/SpectrumBandAggregator.swift`.
