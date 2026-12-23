import XCTest
#if SWIFT_PACKAGE
@testable import ClusterLensCore
#else
@testable import ClusterLens
#endif

final class ResultColumnStoreTests: XCTestCase {
    private func context(connection: UUID = UUID(), database: String = "fictional", collection: String = "orders") -> FindPresetContext {
        FindPresetContext(connectionID: connection, database: database, collection: collection)
    }
    private func file() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ClusterLensColumns-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("columns.json")
    }

    func testSelectionOrderSurvivesReopenAndResetRestoresAutomaticColumns() throws {
        let url = try file(), scope = context()
        let store = ResultColumnStore(fileURL: url); try store.load()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let fields = ["customer.city", "item", "quantity", "missingFromThisPage"]
        try store.set(fields, in: scope)
        let reopened = ResultColumnStore(fileURL: url); try reopened.load()
        XCTAssertEqual(reopened.fields(in: scope), fields)
        try reopened.set([], in: scope)
        let reset = ResultColumnStore(fileURL: url); try reset.load()
        XCTAssertTrue(reset.fields(in: scope).isEmpty)
        XCTAssertTrue(reset.preferences.isEmpty)
        XCTAssertEqual(try url.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #if os(iOS) && !targetEnvironment(simulator)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.protectionKey] as? FileProtectionType, .complete)
        #endif
    }

    func testContextIsolationAndRemovingOnlyOneConnectionsPreferences() throws {
        let url = try file(), scope = context()
        let other = context(), database = context(connection: scope.connectionID, database: "other"), collection = context(connection: scope.connectionID, collection: "other")
        let store = ResultColumnStore(fileURL: url); try store.load()
        try store.set(["item"], in: scope)
        for alternate in [other, database, collection] { XCTAssertTrue(store.fields(in: alternate).isEmpty) }
        try store.set(["quantity"], in: other)
        try store.set(["status"], in: database)
        try store.set(["tags"], in: collection)
        try store.set([], in: scope)
        XCTAssertEqual(store.fields(in: other), ["quantity"])
        XCTAssertEqual(store.fields(in: database), ["status"])
        XCTAssertEqual(store.fields(in: collection), ["tags"])
        try store.removeConnection(scope.connectionID)
        let reopened = ResultColumnStore(fileURL: url); try reopened.load()
        XCTAssertEqual(reopened.preferences, [ResultColumnPreference(context: other, fields: ["quantity"])])
    }

    func testFailedWriteKeepsPreviousMemoryAndDiskSelection() throws {
        let url = try file(), scope = context()
        let store = ResultColumnStore(fileURL: url); try store.load()
        try store.set(["item"], in: scope)
        let original = try Data(contentsOf: url)
        let backup = url.deletingLastPathComponent().appendingPathComponent("preserved.json")
        try FileManager.default.moveItem(at: url, to: backup)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.set(["status"], in: scope)) { error in
            XCTAssertTrue(error.localizedDescription.contains("previous selection is unchanged"))
        }
        XCTAssertEqual(store.fields(in: scope), ["item"])
        XCTAssertEqual(try Data(contentsOf: backup), original)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: backup, to: url)
        let reopened = ResultColumnStore(fileURL: url); try reopened.load()
        XCTAssertEqual(reopened.fields(in: scope), ["item"])
        try store.set(["status"], in: scope)
        XCTAssertEqual(store.fields(in: scope), ["status"])
    }

    func testCorruptFutureUnknownAndDuplicateKeysBlockWritesAndPreserveSnapshot() throws {
        let url = try file(), scope = context()
        let store = ResultColumnStore(fileURL: url); try store.load()
        try store.set(["item"], in: scope)
        for source in ["{bad", "", "{\"schemaVersion\":99,\"preferences\":[]}",
                       "{\"schemaVersion\":1,\"schemaVersion\":1,\"preferences\":[]}",
                       "{\"schemaVersion\":1,\"preferences\":[],\"future\":true}"] {
            let bytes = Data(source.utf8); try bytes.write(to: url)
            XCTAssertThrowsError(try store.load())
            XCTAssertFalse(store.writesAllowed)
            XCTAssertEqual(store.fields(in: scope), ["item"])
            XCTAssertThrowsError(try store.set([], in: scope))
            XCTAssertThrowsError(try store.removeConnection(scope.connectionID))
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
        try Data("{\"schemaVersion\":1,\"preferences\":[]}".utf8).write(to: url)
        try store.load()
        XCTAssertTrue(store.writesAllowed)
        XCTAssertTrue(store.preferences.isEmpty)
    }

    func testInvalidFieldsDuplicateContextsAndBudgetsAreRejected() throws {
        let url = try file(), scope = context()
        let store = ResultColumnStore(fileURL: url); try store.load()
        for fields in [[""], ["a", "a"], ["a..b"], ["$private"], [String(repeating: "x", count: 1025)],
                       (0..<9).map { "field\($0)" }, ["mongodb://fictional.invalid"]] {
            XCTAssertThrowsError(try store.set(fields, in: scope))
        }
        XCTAssertTrue(store.preferences.isEmpty)
        XCTAssertThrowsError(try store.set(["item"], in: context(database: "")))
        try store.set(["item"], in: scope)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let records = try XCTUnwrap(root["preferences"] as? [[String: Any]])
        root["preferences"] = records + records
        let duplicate = try JSONSerialization.data(withJSONObject: root); try duplicate.write(to: url)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: url), duplicate)
        let oversized = Data(repeating: 32, count: ResultColumnStore.maximumBytes + 1); try oversized.write(to: url)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: url), oversized)
        let memory = ResultColumnStore(fileURL: nil); try memory.load()
        for index in 0..<100 { try memory.set(["item"], in: context(connection: scope.connectionID, collection: "orders\(index)")) }
        XCTAssertThrowsError(try memory.set(["item"], in: context()))
        XCTAssertEqual(memory.preferences.count, 100)
    }

    #if !SWIFT_PACKAGE && DEBUG
    @MainActor
    func testModelRecreationContextGuardAndRemovalWithoutQueryExecution() async throws {
        let url = try file(), connectionID = UUID(), scope = context(connection: connectionID)
        let first = AppModel(syntheticUI: true, columnStore: ResultColumnStore(fileURL: url), syntheticConnectionID: connectionID)
        await first.bootstrap()
        let session = try first.prepareBrowsing(database: "fixture_store", collection: "orders")
        _ = try await first.loadBrowsePage(session, start: true)
        try first.setResultColumns(["tags", "item"], in: scope)
        XCTAssertTrue(first.history.isEmpty)
        XCTAssertFalse(first.writesUnlocked)
        let continuation = try await first.loadBrowsePage(session, start: false)
        XCTAssertEqual(try DataExportWriter.value(at: "item", in: continuation.documents[0]), .string("Fixture order 21"))
        await first.closeBrowsing(session)
        let second = AppModel(syntheticUI: true, columnStore: ResultColumnStore(fileURL: url), syntheticConnectionID: connectionID)
        await second.bootstrap()
        XCTAssertEqual(second.resultColumns(in: scope), ["tags", "item"])
        XCTAssertTrue(second.resultColumns(in: context()).isEmpty)
        XCTAssertThrowsError(try second.setResultColumns(["status"], in: context()))
        await second.removeConnection(connectionID)
        XCTAssertTrue(second.resultColumnPreferences.isEmpty)
        let reopened = ResultColumnStore(fileURL: url); try reopened.load()
        XCTAssertTrue(reopened.preferences.isEmpty)
    }

    @MainActor
    func testModelCorruptionIsVisibleAndConnectionRemovalPreservesUnreadableFile() async throws {
        let url = try file(), model = AppModel(syntheticUI: true, columnStore: ResultColumnStore(fileURL: url))
        await model.bootstrap()
        let scope = context(connection: try XCTUnwrap(model.activeProfileID))
        try model.setResultColumns(["item"], in: scope)
        let corrupt = Data("{bad".utf8); try corrupt.write(to: url)
        model.reloadResultColumns()
        XCTAssertNotNil(model.columnStorageError)
        XCTAssertEqual(model.resultColumns(in: scope), ["item"])
        XCTAssertThrowsError(try model.setResultColumns(["tags"], in: scope))
        await model.removeConnection(scope.connectionID)
        XCTAssertTrue(model.profiles.isEmpty)
        XCTAssertTrue(model.globalError?.contains("display columns could not be deleted") == true)
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }
    #endif
}
