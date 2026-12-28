# ClusterLens 0.4.0 verification

Build 2 targets Apple silicon Macs, iPhones and iPads. The verification host used Xcode 27.0 on an Apple silicon Mac. These checks used fictional records throughout.

## Read results

The six examples in **Try Ask ClusterLens** use 18 fictional orders. The Mac interface was exercised with each of the five read types. The iPhone and iPad UI tests also check that choosing a prompt only prepares a review and that a repeated choice clears the old result.

| Reviewed operation | Expected answer | Extra check |
| --- | --- | --- |
| Aggregate | Mumbai leads with 7 orders | The remaining counts are Pune 5, Delhi 3, Jaipur 2 and Kochi 1 |
| Count | 10 paid orders | 7 paid orders exceed 500 |
| Find One | Order 1012 totals 2,150 | The inspector shows the ID and total |
| Find | 3 paid orders over 500 | Descending IDs are 1016, 1012 and 1010 |
| Distinct | 5 cities | Delhi, Jaipur, Kochi, Mumbai and Pune |

The native client matched the sample evaluator on ten questions, including grouped averages, a sum of 3,690 for Pune, an empty result and a compound filter. The checks compared the proposed operation, query input and returned values. Ask left history empty and rejected a read tied to an earlier connection.

## Test record

- **Swift Package Manager** ran 81 tests. These overlap the Xcode suite.
- **iPhone 17 and iPad Pro 11-inch simulators** ran the app on iOS 27. Each passed 97 unit tests and 8 UI tests with no skips. The UI tests cover all five read types, query inspection, field suggestions, write refusal, timestamp ambiguity, paging, column persistence, nested values and the raw winning plan.
- **Native checks** covered 11 C bridge safety groups under AddressSanitizer and UndefinedBehaviorSanitizer, exact number round trips, page boundaries and write permit revocation. The standalone foundation checks also traversed 1,000 synthetic pages with one retained page at a time.
- **Device build** produced an unsigned arm64 Release archive for both device families. It contained the expected OpenSSL framework and the bundled certificate store. Installation on hardware needs a signed build.
- **Mac build** passed strict code signature and disk image verification. A copy ran all six sample prompts and refused a write after the volume was ejected. The public app uses the sandbox and has no personal provisioning profile.
- **Database** used MongoDB 8.0.12, TLS and separate roles on the loopback interface. The production certificate store refused the temporary certificate. The fixture client used an isolated trust bundle. Checks covered connection discovery, all five Ask reads, 41 ordered documents across three pages, Explain, bounded CSV and JSON exports, disconnect, reconnect and removal. The original 18 orders stayed unchanged.
- **Manual write dispatch** used a different scratch database and a new collection. A test authorization exercised create, insert, update, delete and drop through the Swift client and native bridge. Missing and previously consumed permits failed for each operation. This test starts below the system authentication prompt.

An earlier iPad run stopped responding when opening **Filter & export**. After restarting the simulator, the complete suite passed, including the winning index, raw JSON and sort setting checks. The initial stall’s cause was not established.

## Reproduce the checks

Use the Xcode developer directory for the shell session. The checked-in XCFrameworks support arm64 and require no separate compiler setup to build the app.

```bash
swift test
scripts/test-foundation.sh
python3 scripts/package-mac.py
```

The package script builds the session-only Mac app and signs it ad hoc. It writes a verified image and checksum under `.native-build/dist`. Use `--check-only` to skip DMG creation. The copied app can run a network-free diagnostic.

```bash
/Applications/ClusterLens.app/Contents/MacOS/ClusterLens --self-test
```

Run the **ClusterLens** test action in Xcode once on each simulator. Use a fresh simulator for each device family. In the shell, substitute an available simulator ID from `xcrun simctl list devices available` for `SIMULATOR_ID`.

```bash
xcodebuild -project ios/ClusterLens.xcodeproj -scheme ClusterLens \
  -configuration Debug -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
  -parallel-testing-enabled NO test

xcodebuild -project ios/ClusterLens.xcodeproj -scheme ClusterLens \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath .native-build/ClusterLens.xcarchive CODE_SIGNING_ALLOWED=NO archive
```

### Native libraries

The default app build uses the included frameworks. To regenerate them, install CMake and run `scripts/build-native-driver.sh`. The script checks the MongoDB C Driver 2.3.3 commit and OpenSSL archive checksum. It applies the iOS compatibility patch and builds device, Simulator and Mac Catalyst libraries. Use `--catalyst-only` to reuse the checked-in iOS libraries. A full rebuild replaces both vendored XCFrameworks.

Run the following after preparing the driver sources. For an existing driver checkout, set `CLUSTERLENS_DRIVER_SOURCE` to the patched driver source directory.

```bash
scripts/test-foundation.sh
scripts/test-native-safety.sh
scripts/test-numeric-roundtrip.sh
scripts/test-pagination.sh
```

### Local integration test

Use a local MongoDB 8 server executable with TLS support, Python 3, OpenSSL and PyMongo 4. The script launches its own instance on a random port at 127.0.0.1. It takes no cluster URI or existing credentials. The server data, test certificate, generated credentials and test executable live in a temporary directory. Its cleanup stops that server and discards the directory. The credentials are passed to the test executable through standard input.

```bash
python3 -m venv .native-build/fixture-env
.native-build/fixture-env/bin/python -m pip install 'pymongo>=4.9,<5'
MONGOD="$(command -v mongod)" .native-build/fixture-env/bin/python scripts/test-loopback.py
```

The Swift harness lives under `tests/loopback` and links the app’s Mac driver and OpenSSL. No test CA, account, server, or integration entry point ships in the app.

## Remaining validation

The public Mac preview keeps credentials, query history, presets and preferences in memory until quit. It is ad-hoc signed and unnotarized. macOS may block a downloaded copy. Code signing with an Apple development team and a compatible provisioning profile is required to exercise persistent Keychain storage on Mac.

A physical iPhone or iPad still needs testing for installation and upgrades, microphone capture, on-device speech and language model availability, device owner authentication and relocking. A remote Atlas connection, TestFlight, Apple notarization and an independent security review were outside this pass. Use a dedicated test database and a read-only user when evaluating the preview.
