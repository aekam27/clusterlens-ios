# ClusterLens

**Ask a MongoDB collection a question from a Mac, iPhone or iPad.** See the proposed read, tap **Get answer**, then explore the result as a chart or inspect the original BSON values. ClusterLens is an independent SwiftUI developer preview by Aekam Dhillon.

[**Download the Apple silicon Mac app**](https://github.com/aekam27/clusterlens-ios/releases/download/v0.4.0/ClusterLens-0.4.0-macOS-arm64.dmg) · [Release notes and checksum](https://github.com/aekam27/clusterlens-ios/releases/tag/v0.4.0) · [Verification](docs/verification-0.4.md)

**Mac requirements** · Apple silicon and macOS 14 or later. Drag ClusterLens to Applications. This sandboxed preview is ad-hoc signed and has no Apple notarization. macOS may block a downloaded copy. You can also build it from source with your signing team. The download keeps connections, history, saved queries and display preferences in memory until you quit. Files you explicitly export remain where you save them.

<p align="center">
  <img src="docs/ask-examples.png" alt="Sample questions labeled with all five read types on iPhone" width="232">
  <img src="docs/ask-question.png" alt="Reviewing a read-only MongoDB aggregation on iPhone" width="232">
  <img src="docs/ask-answer.png" alt="MongoDB result showing Mumbai with seven fictional orders" width="232">
</p>

## Try it without a database

Open the Mac app or run the **ClusterLens** scheme from `ios/ClusterLens.xcodeproj` in Simulator. Select **Try Ask ClusterLens**. Choose **Which city has the most orders?** and tap **Get answer**. The demo uses 18 local fictional orders. [Walk through all five read types, schema discovery, safeguards and limitations](docs/ask-clusterlens.md).

For a connected read, open **Browse → database → collection → Ask ClusterLens**. Questions use local rules and, when available, Apple’s on-device language model for rephrasing. Voice requires on-device English recognition. No cloud AI key or gateway is needed. The approved read runs directly on the selected MongoDB server. Ask has no write permit and adds nothing to history. The manual editor retains its separate authentication and confirmation controls.

| Try this with the sample orders | Reviewed read | Result |
| --- | --- | --- |
| Which city has the most orders? | `aggregate` | Mumbai leads with 7 |
| How many orders are paid? | `countDocuments` | 10 |
| What’s the biggest order? | `findOne` | Order 1012 totals 2,150 |
| Show 3 paid orders over 500 | `find` | Orders 1016, 1012 and 1010 |
| What are the different cities? | `distinct` | Delhi, Jaipur, Kochi, Mumbai and Pune |

## What it does

- Accepts typed and spoken questions for Find, Find One, Count, Distinct and a constrained set of aggregations
- Tracks field presence, nulls and differing types as pages arrive. Samples stay inside the current collection scan
- Looks for `updatedAt` and `createdAt` dates for newest-first browsing and remembers a sort override for each connection, database and collection
- Connects with `mongodb://` and `mongodb+srv://` connection strings
- Keeps multiple MongoDB sessions live and switches between them from one connection manager
- Resolves Atlas DNS SRV and TXT records on the device
- Browses databases and collections with bounded forward-only pages, selectable display columns, compact phone cards and a table for wider screens
- Includes a typed filter builder, raw Extended JSON filters, query plans and [bounded JSON and CSV export](docs/query-export-collections.md)
- Runs `find`, `findOne`, aggregation, count, and distinct queries
- Preserves BSON types in canonical Extended JSON, including 64-bit integers, decimals, `$oid`, and `$date`
- Supports guarded insert, update, and delete operations
- Formats and copies results, with query timing and local history
- Uses device-only Keychain storage on iOS and in provisioned builds. The portable Mac download keeps credentials in memory
- Keeps query history scoped to the active connection
- Saves named find filters, column selections and `_id` ordering for reuse in the same connection and collection. Loading fills the editor without running a query ([saved-query contract](docs/saved-queries.md))
- Requires device owner authentication before enabling manual writes

## Architecture

```mermaid
flowchart LR
    A["ClusterLens"] --> J["Multi-session coordinator"]
    J -->|"DNS SRV + TXT"| B["System DNS resolver"]
    J -->|"Independent wire-protocol sessions + TLS"| C["MongoDB clusters"]
    D["Keychain or temporary session memory"] -->|"one URI per connection"| J
    E["SwiftUI"] --> F["Small C bridge"]
    F --> G["MongoDB C Driver 2.3.3"]
    G --> H["OpenSSL 3.6.3"]
    I["Mozilla CA trust store"] --> H
```

There is no web gateway, proxy, or Atlas Data API in the connection path. The repository includes prebuilt arm64 XCFrameworks for iOS, iOS Simulator and Mac Catalyst for the MongoDB C driver and OpenSSL so the Xcode project builds without an extra native toolchain step. TLS peers are verified against the bundled Mozilla CA store; certificate verification is never disabled.

## On-device connection storage

ClusterLens 0.4 keeps one independent native client per live connection. Switching the active cluster does not close the other sessions, so returning to an already-connected cluster is immediate.

The portable Mac app clears its connection list when you quit. Disconnect keeps the profile available for reconnecting within that session. Remove deletes it from the session.

On iOS and in provisioned builds, each complete URI is stored under a separate random connection ID in the Keychain with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` and Keychain synchronization disabled. The local profile index contains only the friendly name, hostname, SRV flag, and active ID. On iOS the index and query history use complete file protection and are excluded from device backups. ClusterLens has no account system, analytics backend, sync service, gateway, or connection-string API.

## Before connecting

1. In MongoDB Atlas, create a dedicated database user. Start with read-only access to only the databases you need.
2. In **Security → Network Access**, add the public IP currently used by your device. Wi-Fi and cellular networks can have different, changing public IPs.
3. Copy the driver connection string from Atlas and replace the username and password placeholders.
4. Percent-encode reserved characters in usernames and passwords. For example, `@` becomes `%40` and `:` becomes `%3A`.

Avoid allowing `0.0.0.0/0` for normal use. It is convenient during a short test, but it exposes the cluster endpoint to connection attempts from the entire internet.

## Build from source

Use Xcode 26 or newer on an Apple silicon Mac. The project targets iOS and iPadOS 17 or later and Mac Catalyst 17 or later. The 0.4.0 checks used Xcode 27.

1. Open `ios/ClusterLens.xcodeproj` and select **ClusterLens**.
2. Choose an iPhone or iPad Simulator, a physical device, or **My Mac (Mac Catalyst)**. For a physical device or Keychain-enabled Mac build, select your development team and a bundle identifier it can provision.
3. Run the app. Use the connection card or server icon in Browse to switch, reconnect, disconnect or remove a profile.

Build the standalone Mac disk image locally without a development account using `python3 scripts/package-mac.py`. It writes the DMG and checksum to `.native-build/dist/`. The script checks a copy after ejecting the image. [Build and test instructions](docs/verification-0.4.md) include the optional driver rebuild and isolated database fixture.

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

- **A gateway URL was supplied.** ClusterLens expects a MongoDB connection string.
- **Atlas Network Access does not include your current public IP.** Add the IP used by the active Wi-Fi or cellular network.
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

With persistent storage, only the active profile reconnects at launch. Other profiles reconnect when selected. Already live sessions remain open when switching. Both connection-string schemes require TLS with certificate and hostname verification.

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

Ask only produces reads. The manual editor checks three conditions before dispatching a write.

1. The MongoDB user must have permission for the operation.
2. The device owner must authenticate to unlock writes.
3. The user must confirm the operation, input and connection for this request.

The native client checks a single-use permit at dispatch. Relocking revokes queued writes. A write already sent may still finish. Switching connections or leaving the foreground relocks writes. Updates and deletes require a nonempty filter. Use a specific `_id` whenever possible. Aggregations are read-only.

## Verification

See [the 0.4.0 test record](docs/verification-0.4.md) for the tested platforms, results and commands. Run `swift test` on macOS for the offline core suite. Run the **ClusterLens** scheme’s unit and UI tests in Xcode for platform behavior. The two suites overlap. See [the Ask verification record](docs/ask-clusterlens.md#review-status) for coverage and remaining device checks. Earlier milestones have separate [build and runtime notes](docs/build-runtime-validation.md).

The Ask demo uses sample data only. Test real connections with a dedicated read-only account on a non-production database.

## Product direction

The goal is comprehensive MongoDB workflows with Compass-level usefulness and ease of use across devices, plus separately authorized Atlas capabilities. The current developer preview covers a subset of that goal. See the [source-verified feature matrix and phased roadmap](docs/compass-atlas-roadmap.md) for implemented, partial, planned and gated workflows.

## Important status

This developer preview uses a cross-compiled MongoDB C driver and a small compatibility patch. Test with fictional data and a read-only role. Physical-device testing, TestFlight distribution, privacy and security reviews, dependency maintenance and App Store review remain separate work.

## Dependencies and licenses

- MongoDB C Driver 2.3.3 — Apache License 2.0
- OpenSSL 3.6.3 XCFramework from `krzyzanowskim/OpenSSL-Package` — Apache License 2.0
- Mozilla CA certificate bundle distributed by curl — Mozilla Public License 2.0
- SwiftUI, Speech, AVFoundation, Foundation Models, LocalAuthentication, Security and DNS-SD — Apple platform frameworks

See `THIRD_PARTY_NOTICES.md` and the vendored license files for details.
