import XCTest
#if SWIFT_PACKAGE
@testable import ClusterLensCore
#else
@testable import ClusterLens
#endif

final class FindPlanTests: XCTestCase {
    func testClassicPlanReportsOnlyWinningStagesAndPreservesRawFieldOrder() throws {
        let json = #"""
        {"winningPlan":{"stage":"FETCH","filter":{"stage":"NOT_A_STAGE"},"inputStage":{"stage":"IXSCAN","indexName":"za","keyPattern":{"z":1,"a":-1}}},"rejectedPlans":[{"stage":"COLLSCAN"}]}
        """#
        let plan = try FindPlan(plannerJSON: json)
        XCTAssertEqual(plan.stages.map(\.name), ["FETCH", "IXSCAN"])
        XCTAssertEqual(plan.stages.map(\.depth), [0, 1])
        XCTAssertEqual(plan.stages.last?.index, "za")
        XCTAssertEqual(plan.rawJSON, json)
        XCTAssertFalse(plan.summaryTruncated)
    }

    func testShardedAndSlotBasedWinningPlans() throws {
        let plan = try FindPlan(plannerJSON: #"""
        {"winningPlan":{"stage":"SHARD_MERGE","shards":[
          {"shardName":"a","winningPlan":{"queryPlan":{"stage":"OR","inputStages":[{"stage":"IXSCAN","indexName":"status_1"},{"stage":"IXSCAN","indexName":"time_1"}]},"slotBasedPlan":{"stage":"internal"}},"rejectedPlans":[{"stage":"discard"}]},
          {"shardName":"b","winningPlan":{"stage":"COLLSCAN"}}
        ]}}
        """#)
        XCTAssertEqual(plan.stages.map(\.name), ["SHARD_MERGE", "OR", "IXSCAN", "IXSCAN", "COLLSCAN"])
        XCTAssertEqual(plan.stages.map(\.shard), [nil, "a", "a", "a", "b"])
        XCTAssertEqual(plan.stages.compactMap(\.index), ["status_1", "time_1"])
    }

    func testUnknownAndLargePlansRetainRawDetails() throws {
        let unknown = #"{"winningPlan":{"futureFormat":"example"}}"#
        let plan = try FindPlan(plannerJSON: unknown)
        XCTAssertTrue(plan.stages.isEmpty)
        XCTAssertEqual(plan.rawJSON, unknown)
        XCTAssertThrowsError(try FindPlan(plannerJSON: "null"))
        let children = Array(repeating: #"{"stage":"IXSCAN"}"#, count: 75)
        let json = #"{"winningPlan":{"stage":"OR","inputStages":["# + children.joined(separator: ",") + "]}}"
        let large = try FindPlan(plannerJSON: json)
        XCTAssertEqual(large.stages.count, 64)
        XCTAssertTrue(large.summaryTruncated)
        XCTAssertEqual(large.rawJSON, json)
    }

    func testCollectionScanAndAnExplicitBlockingSort() throws {
        let plan = try FindPlan(plannerJSON: #"{"winningPlan":{"stage":"SORT","inputStage":{"stage":"COLLSCAN","filter":{"stage":"IXSCAN","indexName":"unrelated"}}},"rejectedPlans":[{"stage":"IXSCAN"}]}"#)
        XCTAssertEqual(plan.reading.headline, "Scans the collection")
        XCTAssertTrue(plan.reading.blockingSort)
        XCTAssertFalse(plan.reading.partial)
        XCTAssertTrue(plan.reading.indexNames.isEmpty)
    }

    func testIndexNamesComeOnlyFromRecognizedWinningReads() throws {
        let plan = try FindPlan(plannerJSON: #"{"winningPlan":{"queryPlan":{"stage":"SORT_MERGE","inputStages":[{"stage":"IXSCAN","indexName":"order_status"},{"stage":"IXSCAN","indexName":"order_status"},{"stage":"EXPRESS_IXSCAN","indexName":"order_id"}]},"slotBasedPlan":{"stage":"SORT"}},"rejectedPlans":[{"stage":"SORT","indexName":"other"}]}"#)
        XCTAssertEqual(plan.reading.headline, "Uses indexes")
        XCTAssertEqual(plan.reading.indexNames, ["order_status", "order_id"])
        XCTAssertFalse(plan.reading.blockingSort)
        XCTAssertFalse(plan.reading.partial)
    }

    func testMixedShardAccessAndUnknownBranches() throws {
        let shards = #"{"winningPlan":{"stage":"SHARD_MERGE","shards":[{"shardName":"one","winningPlan":{"stage":"COLLSCAN"}},{"shardName":"two","winningPlan":{"stage":"CLUSTERED_IXSCAN"}}]}}"#
        let mixed = try FindPlan(plannerJSON: shards)
        XCTAssertEqual(mixed.reading.headline, "Combines collection and index scans")
        XCTAssertFalse(mixed.reading.partial)
        XCTAssertTrue(mixed.reading.indexNames.isEmpty)
        for replacement in [#"{"stage":"FUTURE_IXSCAN","indexName":"unrecognized"}"#, "null"] {
            let partial = try FindPlan(plannerJSON: shards.replacingOccurrences(of: #"{"stage":"CLUSTERED_IXSCAN"}"#, with: replacement))
            XCTAssertEqual(partial.reading.headline, "Part of the plan is unclear")
            XCTAssertEqual(partial.reading.access, .collection)
            XCTAssertTrue(partial.reading.indexNames.isEmpty)
        }
    }

    func testUnknownShapesAreDistinctFromEarlyExit() throws {
        for raw in [#"{"winningPlan":{"future":{"stage":"IXSCAN"}}}"#,
                    #"{"winningPlan":{"stage":"FUTURE_SCAN","indexName":"notEvidence"}}"#,
                    #"{"winningPlan":{"stage":"FETCH","inputStages":"unrecognized"}}"#,
                    #"{"winningPlan":{"stage":"FETCH"}}"#] {
            let plan = try FindPlan(plannerJSON: raw)
            XCTAssertEqual(plan.reading.headline, "Access method unclear")
            XCTAssertFalse(plan.reading.blockingSort)
        }
        let eof = try FindPlan(plannerJSON: #"{"winningPlan":{"stage":"EOF"}}"#)
        XCTAssertEqual(eof.reading.access, .empty)
        XCTAssertFalse(eof.reading.partial)
    }

    func testTruncatedSummaryDoesNotClassifyTheWholePlan() throws {
        let branches = Array(repeating: #"{"stage":"IXSCAN","indexName":"one"}"#, count: 64) + [#"{"stage":"COLLSCAN"}"#]
        let plan = try FindPlan(plannerJSON: #"{"winningPlan":{"stage":"OR","inputStages":["# + branches.joined(separator: ",") + "]}}")
        XCTAssertEqual(plan.reading.headline, "Part of the plan is unclear")
        XCTAssertEqual(plan.reading.indexNames, ["one"])
        XCTAssertTrue(plan.reading.partial)
    }

    #if !SWIFT_PACKAGE && DEBUG
    @MainActor
    func testExplainKeepsPreviewCursorAndRejectsAStaleConnection() async throws {
        let model = AppModel(syntheticUI: true)
        await model.bootstrap()
        let connection = try XCTUnwrap(model.activeProfileID)
        let context = FindPresetContext(connectionID: connection, database: "fixture_store", collection: "orders")
        let query = try FindQuery(rawFilter: "{}")
        let session = try model.prepareBrowsing(database: context.database, collection: context.collection, query: query)
        let first = try await model.loadBrowsePage(session, start: true)
        XCTAssertTrue(first.hasMore)
        let result = try await model.explainFind(FindPlanRequest(context: context, query: query))
        XCTAssertEqual(result.stages.last?.index, "_id_")
        let next = try await model.loadBrowsePage(session, start: false)
        XCTAssertNotEqual(first.documents.first, next.documents.first)
        await model.closeBrowsing(session)
        let stale = FindPresetContext(connectionID: UUID(), database: context.database, collection: context.collection)
        do {
            _ = try await model.explainFind(FindPlanRequest(context: stale, query: query))
            XCTFail("An Explain request must stay with its connection")
        } catch ClientError.notConnected { }
    }
    #endif
}
