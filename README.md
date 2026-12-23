# ClusterLens

**Ask a MongoDB collection a question from an iPhone or iPad.** See the proposed read, tap **Get answer**, then explore the result as a chart or inspect the original BSON values. ClusterLens is an independent SwiftUI developer preview by Aekam Dhillon.

<p align="center">
  <img src="docs/ask-question.png" alt="Reviewing a read-only MongoDB aggregation on iPhone" width="260">
  <img src="docs/ask-answer.png" alt="MongoDB result showing Mumbai with seven fictional orders" width="260">
</p>

## Try it without a database

Open `ios/ClusterLens.xcodeproj`, run the **ClusterLens** scheme in Simulator and select **Try Ask ClusterLens**. Choose **Which city has the most orders?** and tap **Get answer**. The demo uses 18 local fictional orders. [Walk through all five read types, schema discovery, safeguards and limitations](docs/ask-clusterlens.md).

For a connected read, open **Browse → database → collection → Ask ClusterLens**. Questions use local rules and, when available, Apple’s on-device language model for rephrasing. Voice requires on-device English recognition. No cloud AI key or gateway is needed. The approved read runs directly on the selected MongoDB server. Ask has no write permit and adds nothing to history. The manual editor retains its separate authentication and confirmation controls.

**Feedback for the author** · When reviewing a query on your phone, which fields or filters would you want to check before tapping Get answer?

## What it does

- Accepts typed and spoken questions for Find, Find One, Count, Distinct and a constrained set of aggregations
- Tracks field presence, nulls and differing types as pages arrive. Samples stay inside the current collection scan
- Looks for `updatedAt` and `createdAt` dates for newest-first browsing and remembers a sort override for each connection, database and collection
- Connects with `mongodb://` and `mongodb+srv://` connection strings
- Keeps multiple MongoDB sessions live and switches between them from one connection manager
- Saves each connection for future launches without sending it to a ClusterLens server
- Resolves Atlas DNS SRV and TXT records directly on iOS
- Browses databases and collections with bounded forward-only pages, selectable display columns, compact phone cards and a tablet table
- Runs `find`, `findOne`, aggregation, count, and distinct queries
- Preserves BSON types in canonical Extended JSON, including 64-bit integers, decimals, `$oid`, and `$date`
- Supports guarded insert, update, and delete operations
- Formats and copies results, with query timing and local history
- Stores every connection string in the non-synchronizing, this-device-only iOS Keychain
- Keeps query history scoped to the active connection
- Saves named find filters, column selections and `_id` ordering for reuse in the same connection and collection; loading fills the editor without running a query ([saved-query contract](docs/saved-queries.md))
- Requires Face ID or the device passcode before enabling writes

## Architecture

```mermaid
flowchart LR
    A["ClusterLens on iPhone"] --> J["Multi-session coordinator"]
    J -->|"DNS SRV + TXT"| B["System DNS resolver"]
    J -->|"Independent wire-protocol sessions + TLS"| C["MongoDB clusters"]
    D["Device-only iOS Keychain"] -->|"one URI per connection"| J
    E["SwiftUI"] --> F["Small C bridge"]
    F --> G["MongoDB C Driver 2.3.3"]
    G --> H["OpenSSL 3.6.3"]
    I["Mozilla CA trust store"] --> H
```

There is no web gateway, proxy, or Atlas Data API in the connection path. The repository includes prebuilt iOS XCFrameworks for the MongoDB C driver and OpenSSL so the Xcode project builds without an extra native toolchain step. TLS peers are verified against the bundled Mozilla CA store; certificate verification is never disabled.

## On-device connection storage

ClusterLens 0.3 keeps one independent native client per live connection. Switching the active cluster does not close the other sessions, so returning to an already-connected cluster is immediate.

Each complete URI is stored under a separate random connection ID in the iOS Keychain with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` and Keychain synchronization disabled. The local profile index contains only the friendly name, hostname, SRV flag, and active ID. That index and query history use complete file protection and are excluded from device backups. ClusterLens has no account system, analytics backend, sync service, gateway, or connection-string API.

## Before connecting

1. In MongoDB Atlas, create a dedicated database user. Start with read-only access to only the databases you need.
2. In **Security → Network Access**, add the public IP currently used by the iPhone. Wi-Fi and cellular networks can have different, changing public IPs.
3. Copy the driver connection string from Atlas and replace the username and password placeholders.
4. Percent-encode reserved characters in usernames and passwords. For example, `@` becomes `%40` and `:` becomes `%3A`.

Avoid allowing `0.0.0.0/0` for normal use. It is convenient during a short test, but it exposes the cluster endpoint to connection attempts from the entire internet.

## Run the app

Requirements:

- macOS with Xcode 26 or newer. This preview was built with Xcode 27
- iOS 17 or newer
- An Apple development team for installation on a physical iPhone

The generated Xcode project is included. Open `ios/ClusterLens.xcodeproj`, select your development team, choose an iPhone or Simulator, and run. Tap the connection card or server icon in Browse to add, switch, reconnect, disconnect, or remove saved connections.

To regenerate the project after editing `project.yml`:

```bash
brew install xcodegen
cd ios
xcodegen generate
open ClusterLens.xcodeproj
```

On the first screen, enter a friendly name and the complete connection string:

```text
mongodb+srv://username:password@cluster0.example.mongodb.net/?retryWrites=true&w=majority
```

## Why a connection string may fail

The most common causes are:

- **The previous app build expected a gateway URL.** Version 0.2 connects directly and accepts MongoDB connection strings.
- **Atlas Network Access does not include the iPhone's current public IP.** Add the IP used by the active Wi-Fi or cellular network.
- **The password contains reserved characters.** Percent-encode characters such as `@`, `:`, `/`, `?`, `#`, `[`, and `]`.
- **The database user or authentication database is wrong.** Verify the username, password, roles, and `authSource`.
- **The network blocks DNS SRV queries.** Try another network or use the standard multi-host `mongodb://` string provided by your cluster administrator.
- **The cluster is paused or TLS settings are incompatible.** Resume the Atlas cluster and keep TLS enabled.

The app converts driver failures into focused hints for authentication, DNS discovery, and Atlas IP allowlisting.

## Query examples

Find recent documents:

```json
{
  "filter": { "status": "active" },
  "projection": { "name": 1, "createdAt": 1 },
  "sort": { "createdAt": -1 },
  "limit": 50
}
```

Find by ObjectId:

```json
{
  "filter": {
    "_id": { "$oid": "507f1f77bcf86cd799439011" }
  }
}
```

Run an aggregation:

```json
{
  "pipeline": [
    { "$match": { "status": "active" } },
    { "$group": { "_id": "$plan", "customers": { "$sum": 1 } } },
    { "$sort": { "customers": -1 } }
  ]
}
```

Find and aggregation previews are capped at 100 documents in the native bridge. A document must fit within 1 MiB in both BSON and serialized JSON, and cursor output must fit within 4 MiB of JSON. Oversized previews fail with guidance to reduce the limit or use a projection. These are retained preview limits, not a guarantee about total app or server memory. Query input is limited to 256 KiB.

Read commands use a 10-second server execution limit. Connection selection, connection establishment, and socket waits have separate ceilings of 12, 10, and 15 seconds. These limits do not form one total deadline or guarantee immediate cancellation. Cancel read prevents queued work and discards late results; an in-flight native call must return or time out first. Aggregations cannot use `$out` or `$merge`, and do not enable disk spill.

Only the active saved profile reconnects on launch; other profiles reconnect when selected. Already live sessions remain open when switching. Both connection-string schemes require TLS and certificate/hostname verification; disabling TLS or verification is rejected.

### Paged collection browsing

Open a regular collection from Browse. Automatic order checks a page of up to 20 documents for a usable `updatedAt` or `createdAt` BSON date. If found, Browse replaces this probe with a fresh cursor sorted by that date, newest first. Descending `_id` breaks ties and serves as the fallback. If records have custom IDs and no trustworthy timestamp, Browse shows **ID order**. Ask explains that it cannot infer which record is newest. [See how custom IDs and fields like sequence work](docs/ask-clusterlens.md#what-if-a-collection-uses-custom-ids-and-has-no-timestamps). A BSON ObjectId approximates creation time and does not track later updates. When dates are available, tap the sort label to choose a date, force descending `_id`, or return to automatic detection. Tap **Next page** to advance, **Restart** to begin a new scan, or **Query** for filters/projections and other operations. Views and other collection types continue to open the query workbench.

Each page holds at most 20 documents and 4 MiB of serialized document JSON. The previous page is released before loading the next one; there is no growing result array, deep `skip`, or client-side range boundary. One validated lookahead document determines whether another page exists. Phone records show selected fields in compact cards; regular-width iPad layouts use a horizontally scrollable table. **Columns** chooses up to eight fields without running a query. Choices are remembered per connection/database/collection across navigation and app restarts, and shared with Filter & export. **Reset display columns** removes the saved override. Tap a value or record to inspect nested objects and arrays. Missing fields and null values have distinct labels, and canonical BSON numeric types retain their exact text. **Copy complete Extended JSON** copies the entire selected value explicitly. See [results workspace scope and verification](docs/results-workspace.md).

The cursor closes on exhaustion, errors, cancellation, leaving the browser, backgrounding, or disconnect. Cancellation is cooperative: active I/O must return or time out. When automatic date sorting fails to start, Browse retries once in descending `_id` order. Other failures and expired cursors require Restart. This live scan is not a snapshot. Concurrent changes may produce omissions/repeats; `_id` ties across shards have server-defined tie ordering. Driver receive buffers, decoded Swift values, and temporary formatting allocations are outside the JSON byte budget. See [resource limits and validation gates](docs/production-foundation-audit.md#third-local-checkpoint--paged-collection-browsing).

In **Filter & export**, tap **Explain query plan** to inspect the current filter, selected fields and `_id` ordering. ClusterLens requests `queryPlanner` with a 10-second server limit. The card explains collection scans, index reads, mixed branches and explicit blocking sorts. It flags unrecognized or incomplete shapes and lists the underlying winning stages. **Raw planner JSON** preserves BSON field order, and you can continue an open preview after closing the plan.

### Exact numeric values

Native results use canonical Extended JSON, so BSON numeric types survive display, copying, and reuse:

```json
{ "_id": { "$numberLong": "9007199254740993" }, "amount": { "$numberDecimal": "1234567890.123456789012345678901234" } }
```

Plain integer input within the signed 64-bit range stays exact. For explicit doubles/decimals, or numbers outside the supported plain-number range, use `$numberDouble`/`$numberDecimal`. This also preserves numeric types that plain JSON cannot distinguish. Counts are returned as `$numberLong` values.

## Write safety

Write operations require all of the following:

1. the MongoDB user has the required write role;
2. writes are unlocked with Face ID or the device passcode;
3. the individual query is confirmed in the app against a captured operation, input, and connection.

Write authorization is rechecked at native dispatch. Relocking revokes queued writes; a write already accepted for dispatch may still complete. Writes relock whenever the app leaves the foreground. Update and delete require a non-empty filter; prefer a specific `_id`. Aggregation is always read-only in ClusterLens. Use a read-only MongoDB user unless mobile writes are genuinely needed.

## Verification

Run `swift test` on macOS for the offline core suite. Run the **ClusterLens** scheme’s unit and UI tests in Xcode for platform behavior. The two suites overlap. See [the Ask verification record](docs/ask-clusterlens.md#review-status) for coverage and remaining device checks. Earlier milestones have separate [build and runtime notes](docs/build-runtime-validation.md).

The Ask demo uses sample data only. Test real connections with a dedicated read-only account on a non-production database.

## Product direction

The goal is comprehensive MongoDB workflows with Compass-level usefulness and ease of use on iPhone/iPad, plus separately authorized Atlas capabilities. The current developer MVP is a foundation, not feature parity. See the [source-verified feature matrix and phased roadmap](docs/compass-atlas-roadmap.md) for implemented, partial, planned and gated workflows.

## Important status

This is a developer MVP, not an App Store release. MongoDB does not publish an official Swift driver for iOS; this project cross-compiles the current MongoDB C driver and adds an iOS-specific compatibility layer. Before production use, complete a privacy review, external security review, TestFlight testing, dependency update process, and App Store policy review.

## Dependencies and licenses

- MongoDB C Driver 2.3.3 — Apache License 2.0
- OpenSSL 3.6.3 XCFramework from `krzyzanowskim/OpenSSL-Package` — Apache License 2.0
- Mozilla CA certificate bundle distributed by curl — Mozilla Public License 2.0
- SwiftUI, Speech, AVFoundation, Foundation Models, LocalAuthentication, Security and DNS-SD — Apple platform frameworks

See `THIRD_PARTY_NOTICES.md` and the vendored license files for details.

### Query, export and collection tools (foundation review branch)

The collection browser now links to a typed filter builder and raw Extended JSON filters, selectable columns, bounded JSON/CSV export with a chosen row limit, and guarded collection creation/removal. See [behavior, limits, validation and QA handoff](docs/query-export-collections.md). Selected synthetic UI workflows have been verified on iPhone/iPad simulators; complete accessibility and real transport checks remain open. An authorized physical-device update was installed and launched, without real database actions.
