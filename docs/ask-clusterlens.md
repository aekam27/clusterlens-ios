# Ask ClusterLens

Ask a question about one open MongoDB collection. Review the proposed read and tap **Get answer**. The answer comes from query results and includes a chart for grouped data. Expand the MongoDB row for the operation and its input. Inspect the result for the original Extended JSON.

## Try it in a minute

1. Launch the [standalone Mac preview](https://github.com/aekam27/clusterlens-ios/releases/tag/v0.4.0) or open the included Xcode project with Xcode 26 or newer. In Xcode, select **ClusterLens** and run on an iPhone or iPad simulator with iOS 17 or newer. Xcode 27 was used for verification.
2. Select **Try Ask ClusterLens** on setup, or **Try Ask with sample orders** in Browse. The example has 18 fictional orders and needs no account.
3. Tap **Which city has the most orders?** and expand **MongoDB · aggregate**. Check the grouping field, collapse the query and tap **Get answer**. Mumbai leads with seven orders.
4. Tap the new-question icon. Type **How many paid orders are over 500?** and tap **Get answer**. Seven orders match.
5. Try **Delete all orders** and tap **Check question**. Ask refuses to run it.
6. For a live read, connect to your own test database with a read-only database user. Open a database and a regular collection. Select **Ask ClusterLens** above the documents. Try **Explore fields** to see the available fields and choose a starting question.

The sample evaluates only its own fixed rows in memory. A connected read uses the selected MongoDB session and can match documents outside the sample. Ask does not send database credentials, result rows or prompts to a cloud AI service.

## Supported questions

| Question about the sample | Operation | Answer |
| --- | --- | --- |
| Show 3 paid orders over 500 | `find` | Orders 1016, 1012 and 1010 |
| What is the biggest order? | `findOne` | Order 1012 with a total of 2,150 |
| How many orders are paid? | `countDocuments` | 10 orders |
| What are the different cities? | `distinct` | Delhi, Jaipur, Kochi, Mumbai and Pune |
| Which city has the most orders? | `aggregate` | Mumbai, with 7 orders |
| Average total by city | `aggregate` | Ranked averages for five cities |
| Sum total where city is Pune | `aggregate` | 3,690 |

The local parser accepts English questions with up to six simple comparisons. Use equality, above, below, at least, at most, and either **and** or **or** within a question. Use quotes for exact multiword text. Supports scalar text, numbers, booleans, BSON dates, simple nested field paths, rolling days, sorting, counts, sums, averages, minimums, maximums and a single group key. A question can be edited before it runs. Numeric comparisons use integers or Decimal128 literals. A day in a rolling window is 24 hours.

Ask covers the five read operations in the manual workbench. Arbitrary pipelines, cross-collection joins, shell commands, writes and server-side scripts are outside its grammar. It cannot infer business definitions like profit or customer churn. Use a precise field or the manual workbench for unsupported questions.

## Different schemas in each collection

Each browse session has an independent field list keyed to the connection ID, database, collection and a fresh scan ID. The sampler examines each accepted page of up to 20 documents. Field paths, observed types, occurrences and null counts accumulate in memory. It keeps up to 96 paths at four levels, examining up to 160 keys per document. Short text hints used for spelling and case come only from the current page. Earlier pages are released. Restarting the scan, switching sort or leaving the collection discards the sample.

**Explore fields** shows which fields appeared in the sampled documents. Observing a number and text at the same path makes that path unavailable to Ask. An object that later becomes an array also removes its descendants from the supported list. Arrays, ObjectIds, complex BSON values and unrecognized paths remain inspectable in Browse. Previously unseen keys or different types can still exist outside the observed pages. A small sample cannot establish an entire collection's schema. The database controls matching, comparison, collation and grouping.

**Automatic** uses an initial page of up to 20 documents in descending `_id` order to look for a top-level BSON date. Automatic mode prefers `updatedAt`, then `createdAt`, including snake case. It ignores unrelated dates and skips fields with conflicting types. If a timestamp qualifies, the app discards the probe, opens a fresh server cursor sorted by that date with descending `_id` breaking ties, and samples only the resulting pages. When there is no suitable timestamp, Browse uses the initial page. If the automatic date sort fails to start, the app reports it and retries once by `_id`. Large collections can benefit from an index matching the selected sort.

When a date is available, tap **ID order** or **Newest first** to pick an observed BSON date field, `_id` or **Automatic**. The choice applies to this connection, database and collection. Only explicit choices are saved. **Restart** refreshes the sample and runs detection again in automatic mode. The separate Filter & export screen starts with descending `_id` and honors saved sorts.

### What if a collection uses custom IDs and has no timestamps?

For example, a package with ID `A-10` may have arrived after `Z-90`. Descending ID order puts `Z-90` first. A larger ID alone tells us nothing about when the record was added or updated.

- Browse labels this **ID order**. It keeps reading pages and discovering fields. If the next page introduces a new field, it appears in the sample. A sample can miss fields that only appear on other pages.
- Ask can still show documents, count, filter and group them. It explains when it cannot answer “Show the latest 5 orders” and offers an ordinary read instead of guessing. It does not substitute MongoDB storage order.
- If your own `sequence` field reliably increases as records arrive, ask **Show 5 orders sorted by sequence descending**. This sorts by the field you named. If another date such as `receivedOn` means arrival time, choose that date in Browse. Ask uses it for subsequent questions about recency.
- If every sampled ID is a BSON ObjectId, Ask can offer approximate creation order and labels it as such. A string that looks like an ObjectId is still a string. Updates, clock differences, absent fields and same-second inserts limit what ordering can tell us. A question about the past seven days requires a date.

### What changed across three pages

In a test of `warehouse.orders`, the 43 fictional packages had decreasing update dates as their numeric IDs increased. On iPad, Automatic put Package 1 first by `updatedAt` and found `freshCode` and `tracking.zone`, present on just one package. Descending `_id` put Package 43 first. By page three, Ask had seen both numbers and text in `quantity`, so it kept that field available for inspection and removed it from calculations. The `city` field in the separate `store.orders` sample never appeared here.

<p align="center">
  <img src="ask-newest.png" alt="Package 1 appears first by update date on iPad" width="340">
  <img src="ask-fields.png" alt="The iPad field list reports two rare paths and a mixed quantity field after three pages" width="340">
</p>

## How a question becomes a read

- A local grammar parses common questions. For unsupported phrasing on eligible devices, [Apple’s SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) can propose a short English rewrite using the question and up to 60 available field names and types. No tools, database access or remote model fallback are configured. This path requires iOS or iPadOS 26 or newer with a ready model. The app reparses and checks each suggestion and shows it before a separate confirmation tap. Check the suggested interpretation carefully. A model can misunderstand a question.
- The mic requires permission, an available English recognizer and [on-device speech support](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition). It sets [requiresOnDeviceRecognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) and never falls back to server recognition. Only a final transcript fills the editor. Typing works independently.
- Swift constructs a typed read plan. Neither user text nor a model response is executed as MongoDB code. A generated aggregation can only contain a match, group, sort and limit. The existing [aggregation protections](https://www.mongodb.com/docs/manual/aggregation/) additionally reject output stages. Ask cannot request a write permit, even when the manual editor is unlocked.
- Before dispatch, the app verifies the session, connection, database and collection. It checks the client again on completion and discards cancelled or stale results. Ask adds no history entries. Approved filter values reach the target database and can appear in database logs. Normal device keyboard and OS privacy settings still apply.
- Finds return at most 50 rows. Grouped summaries show up to 20 groups. Distinct displays the first 40 returned values with access to the full bounded result. The bridge applies a 10-second server limit, a 1 MiB document limit and a 4 MiB retained cursor JSON budget. Counts, sorts, distinct and group operations can examine many records. A result limit does not cap server work.

Further reading includes [ObjectId ordering](https://www.mongodb.com/docs/manual/reference/bson-types/#objectid), [storage order limitations](https://www.mongodb.com/docs/manual/reference/method/cursor.sort/#return-in-natural-order) and [consistent sorting with a unique tie-breaker](https://www.mongodb.com/docs/manual/reference/method/cursor.sort/#sort-consistency).

## Review status

[ClusterLens 0.4.0 verification](verification-0.4.md) covers all five approved reads, offline and with a disposable MongoDB instance.

This independent developer preview is intended for technical feedback with fictional data. The iPhone and iPad simulator checks use the actual app. A separate test copy trusted a temporary local certificate to run the native driver against a disposable MongoDB 8.0.12 instance over TLS with the read role. The test certificate and connection details are excluded from this distribution.

Physical microphone capture and on-device model generation still need verification on an eligible iPhone. The simulators could run the local rules and database flows. They lacked the speech and language assets needed to verify live inference. TestFlight validation, Atlas deployment testing and an independent security review remain open.
