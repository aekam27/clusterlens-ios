# Remembered display columns

The previous selected-field workspace kept choices only while its view remained
alive. Returning to a collection required selecting them again. Browse and
Filter & export now share a local preference keyed by connection UUID, database
and collection. Explicit choices keep their order, even when a field is missing
from a later page. Reset display columns removes the override; automatic page
suggestions resume.

This does not load or run a saved query, change projection/export settings,
restart a cursor, or persist any result rows. The existing explicit action to
copy display columns into the query/export editor remains separate.

The `result-columns.json` file contains namespace names and ordered column paths
only. Storage follows the existing local preferences convention: atomic writes,
complete file protection on iOS and a directory excluded from backups. A maximum
of 100 scoped collections, eight paths per selection and a 1 MiB file bounds
storage. Connection removal removes only that connection's preferences. No
credentials, connection URI, result data or filter values are stored here.

A failed write preserves the prior saved selection and displays an error above
the results. Retry reloads storage; the user can then make the change again.
Unreadable, corrupt, unsupported-version and unknown-field files are preserved;
mutations remain blocked until a successful reload. The last valid in-memory
snapshot remains available. Failed cleanup does not undo credential removal and
reports the preserved preference file.

## Verification

This local checkpoint passes 54 offline core tests, 67 hosted iOS unit tests,
and both actual-app UI workflows on iPhone and iPad simulators. Core and hosted
counts overlap. The unsigned ARM64 Release simulator build succeeds.

`ResultColumnStoreTests` uses isolated temporary files or memory-only stores.
Coverage includes ordered reopen/reset, connection/database/collection isolation,
connection cleanup, failed atomic replacement, last-good-snapshot preservation,
invalid/future/duplicate-key files and storage bounds. Hosted model tests recreate
AppModel with the same fictional connection UUID and disk-backed store, reject a
stale connection context, preserve cursor continuation, and confirm no query
history or write unlock occurs.

`ResultsWorkflowTests` opens the actual app with `--synthetic-ui`, changes columns,
leaves and reopens the collection, checks the remembered fields, resets and reopens
again. Synthetic UI preferences remain memory-only and are labeled accordingly;
app-restart persistence is verified using isolated store/model recreation. No
personal app storage, Keychain, live MongoDB or physical device was used. Existing
file-protection attributes cannot be established by the simulator; the physical
assertion remains conditional for a future authorized device test.
