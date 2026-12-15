# Security model

ClusterLens connects an iPhone directly to MongoDB. That is convenient, but it places a database credential on the device and exposes the cluster endpoint to the phone's network. Treat the app as a developer/admin tool, not as a general consumer database client.

## Secrets

- Every complete MongoDB connection string is stored as a separate iOS Keychain item with this-device-only accessibility and synchronization explicitly disabled.
- Saved connection profiles contain only the friendly name, hostname, discovery type, and random connection ID—not usernames or passwords.
- The profile index and query history use complete file protection and are excluded from device backups.
- Connection strings are never added to query history or normal UI labels.
- `.env`, build products, Xcode user data, and local dependency build directories are excluded from source packages.

## Network protections

- Both connection-string schemes require TLS; explicit plaintext and certificate/hostname verification bypass options are rejected before connecting.
- SRV targets are accepted only when they remain inside the seed hostname's trusted parent domain.
- Atlas Network Access remains the network boundary. Allow only the IP ranges genuinely needed.
- Do not disable TLS or certificate validation in production.

## Ask ClusterLens

- Ask accepts no URI, raw query or arbitrary command. It binds the proposed read to one browse session and constructs an operation in Swift. Generated plans can only use find, findOne, countDocuments, distinct or a bounded grouping pipeline. Review the interpretation before running it.
- Apple’s local model can propose a paraphrase. It has no database tools. The mic requires on-device recognition. If either service is unavailable, use a supported typed question. ClusterLens has no cloud AI provider.
- Ask does not save audio, prompts, model suggestions or results to query history. The MongoDB server receives approved query values and may log them. The regular editor retains its existing history behavior.
- The collection sampler keeps bounded per-scan statistics and current-page text hints in memory. Only an explicitly chosen sort field path is saved in a separate protected file. Sampling does not prove that every document has the same structure.
- Ask never obtains a write permit. The manual editor’s existing unlock, confirmation and dispatch rules still apply.

## Query protections

- Regular collection browsing uses a read-only native cursor, keeps only one page of up to 20 documents, and closes on exit/background/cancellation/error. It never automatically replays a failed page request.
- Query-workbench find and aggregation output is capped at 100 documents. Individual BSON/JSON documents are capped at 1 MiB and retained cursor JSON at 4 MiB; these are not total process-memory limits.
- Aggregation rejects `$out` and `$merge` even when writes are unlocked. Update/delete require non-empty object filters.
- Read commands have server execution limits and connections have bounded network waits; read cancellation discards pending/late work but does not interrupt an active driver call.
- Write operations are hidden until device-owner authentication succeeds.
- Every write requires a separate confirmation bound to a captured query and connection. A one-shot permit is checked at native dispatch; relocking revokes permits not yet accepted for dispatch. It cannot undo a write already dispatched.
- Write access relocks when the app leaves the foreground or switches connections.
- MongoDB roles remain the final authorization boundary; biometrics do not add server-side permission.

## Recommended deployment

- Create a dedicated, least-privilege MongoDB user.
- Prefer read-only roles and a non-production cluster.
- Rotate every saved database password if the device is lost or compromised.
- Keep iOS, the MongoDB driver, and OpenSSL updated.
- Avoid `0.0.0.0/0` in the Atlas IP access list.
- Commission an external security review before handling production data.

## Reporting a vulnerability

Do not include connection strings, credentials, customer data, or live cluster hostnames in a public issue. Share a minimal reproduction with all sensitive values replaced.

See [production launch gates and verification limits](docs/production-foundation-audit.md) before relying on this developer MVP for production data.
