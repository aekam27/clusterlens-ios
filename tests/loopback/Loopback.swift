import Foundation

// Test executable only. Compile the same Swift coordinator and C bridge as the
// portable Mac app, with a disposable CA beside this executable.
@main @MainActor
struct Loopback {
    struct Failure: Error { let line: Int }
    static func require(_ condition: Bool, line: Int = #line) throws {
        if !condition { throw Failure(line: line) }
    }

    static func main() async {
        do {
            try require(KeychainService.sessionOnly)
            if CommandLine.arguments.last == "--seed" {
                print(JSONValue.array(AskSample.documents).prettyPrinted)
                return
            }
            guard let port = UInt16(CommandLine.arguments.last ?? ""), port > 1024,
                  let password = readLine(), password.count == 48, password.allSatisfy(\.isHexDigit) else {
                throw Failure(line: #line)
            }
            let uri = "mongodb://reader:\(password)@127.0.0.1:\(port)/fixture?directConnection=true&tls=true&serverSelectionTimeoutMS=4000"
            if CommandLine.arguments.contains("--expect-untrusted") {
                step = "untrusted TLS check"
                do {
                    try await MongoDirectClient().connect(uri: uri)
                    throw Failure(line: #line)
                } catch ClientError.mongo(let message) {
                    let detail = message.lowercased()
                    try require(["certificate", "ssl", "tls"].contains { detail.contains($0) })
                    print("PASS shipped CA store rejects the private fixture certificate")
                    return
                }
            }
            try await exercise(uri)
            guard let writer = readLine(), writer.count == 48, writer.allSatisfy(\.isHexDigit) else {
                throw Failure(line: #line)
            }
            try await scratchWrites(port: port, password: writer)
        } catch let failure as Failure {
            print("Fixture assertion failed at line \(failure.line)")
            exit(1)
        } catch {
            // Driver errors can contain connection details.
            print("Fixture failed during \(step) (\(type(of: error)))")
            exit(1)
        }
    }

    static var step = "setup"

    static func exercise(_ uri: String) async throws {
        let model = AppModel()
        await model.bootstrap()
        try require(model.profiles.isEmpty)
        step = "TLS connection"
        try await model.connect(name: "Local QA", connectionString: uri)
        guard let id = model.activeProfileID else { throw Failure(line: #line) }
        try require(!model.writesUnlocked && model.databases.contains { $0.name == "fixture" })
        step = "collection discovery"
        let collections = try await model.fetchCollections(database: "fixture")
        try require(Set(collections.map(\.name)) == ["orders", "pages"])
        let session = try model.prepareBrowsing(database: "fixture", collection: "orders")
        let first = try await model.loadBrowsePage(session, start: true)
        try require(first.documents.count == 18 && !first.hasMore)
        let schema = AskSchema(scope: session.askScope, documents: first.documents)
        print("PASS TLS, read-only login, databases, collections and schema")

        for question in AskSample.examples + ["How many paid orders are over 500?", "Sum total where city is Pune",
                                               "Show 1 order where total > 5000", "How many orders are paid or pending?"] {
            step = question
            let plan = try AskPlan(question, schema: schema)
            let local = try AskPlan(question, schema: AskSample.schema)
            try require(plan.operation == local.operation && plan.input == local.input)
            let expected = try AskAnswer(plan: local, result: AskSample.run(local))
            let execution = try await model.runAskedRead(plan, session: session)
            let live = AskAnswer(plan: plan, result: execution.result)
            try require(live.headline == expected.headline)
            switch plan.read {
            case .count: break
            case .find, .first:
                func rows(_ answer: AskAnswer) -> [[String]] {
                    answer.records.map { row in
                        ["_id", "status", "city", "total"].map { ResultCell(ResultProjection.value(at: $0, in: row)).text }
                    }
                }
                try require(rows(live) == rows(expected))
            case .distinct:
                try require(live.records.count == expected.records.count && Set(live.records) == Set(expected.records))
            case .summarize:
                try require(!expected.groups.isEmpty && live.groups.count == expected.groups.count)
                for (a, b) in zip(live.groups, expected.groups) {
                    try require(a.0 == b.0 && Double(a.1) == Double(b.1))
                }
            }
            print("PASS \(plan.operation.rawValue) · \(live.headline)")
        }
        try require(model.history.isEmpty && !model.writesUnlocked)
        step = "multi-page browsing"
        let pages = try model.prepareBrowsing(database: "fixture", collection: "pages")
        var ids: [String] = []
        for index in 0..<3 {
            let page = try await model.loadBrowsePage(pages, start: index == 0)
            try require(page.hasMore == (index < 2))
            ids += page.documents.map { ResultCell(ResultProjection.value(at: "_id", in: $0)).text }
        }
        try require(ids == (1...41).reversed().map(String.init))
        step = "explain"
        let target = FindPresetContext(connectionID: id, database: "fixture", collection: "orders")
        let query = try FindQuery(rawFilter: #"{"status":"paid"}"#, fields: "_id,city,total", descending: true)
        let plan = try await model.explainFind(FindPlanRequest(context: target, query: query))
        try require(plan.reading.indexNames.contains("_id_") && plan.rawJSON.contains("paid"))
        print("PASS 41 ordered rows across three pages and filtered query plan")

        for format in DataExportFormat.allCases {
            step = format.rawValue + " export"
            let request = try DataExportRequest(connectionID: id, database: "fixture", collection: "orders",
                                                query: query, format: format, rowLimit: 3)
            let file = try await model.exportData(request) { _, _ in }
            defer { try? FileManager.default.removeItem(at: file.url) }
            let data = try Data(contentsOf: file.url)
            let text = String(decoding: data, as: UTF8.self)
            try require(file.rows == 3 && file.bytes == data.count && file.reachedRequestedLimit)
            try require(text.contains("1017") && text.contains("1016") && text.contains("1013") && !text.contains("status"))
            if format == .json {
                try require(try JSONDecoder().decode([JSONValue].self, from: data).count == 3)
            } else {
                try require(text.split(whereSeparator: \.isNewline).count == 4)
            }
            print("PASS \(step) · 3 projected rows")
        }
        step = "reconnect"
        await model.disconnectSession(id)
        try require(!model.activeConnectionStatus.isConnected)
        await model.reconnect(id)
        try require(model.activeConnectionStatus.isConnected)
        let stale = try AskPlan(AskSample.examples[0], schema: schema)
        do {
            _ = try await model.runAskedRead(stale, session: session)
            throw Failure(line: #line)
        } catch AskProblem.changed {}
        let other = AppModel()
        await other.bootstrap()
        try require(other.profiles.isEmpty && other.activeHistory.isEmpty)
        await model.removeConnection(id)
        try require(model.profiles.isEmpty && model.history.isEmpty)
        print("PASS reconnect, stale read refusal, empty new session and removal")
    }

    // The app never receives this executable or its credentials. Test the
    // dispatch boundary below device authentication using a separate database,
    // a role scoped to it and a unique collection created by this test.
    private static func scratchWrites(port: UInt16, password: String) async throws {
        step = "scratch database"
        let client = MongoDirectClient()
        try await client.connect(uri: "mongodb://writer:\(password)@127.0.0.1:\(port)/scratch?directConnection=true&tls=true")
        let id = UUID()
        let collection = "test_" + UUID().uuidString
        let authorization = WriteAuthorization(id: UUID(), connectionID: id)
        defer { authorization.revoke() }
        let namespace = JSONValue.object(["confirmNamespace": .string("scratch." + collection)]).prettyPrinted

        func run(_ operation: QueryOperation, _ input: String) async throws -> JSONValue {
            step = operation.rawValue
            let request = try QueryRequest(connectionID: id, authorizationID: operation.isWrite ? authorization.id : nil,
                                           database: "scratch", collection: collection,
                                           operation: operation, sourceText: input)
            if !operation.isWrite { return try await client.runQuery(request).result }
            do {
                _ = try await client.runQuery(request)
                throw Failure(line: #line)
            } catch ClientError.mongo(let message) {
                try require(message.contains("Confirm the write"))
            }
            let permit = try authorization.permit(for: request)
            let reply = try await client.runQuery(request, writePermit: permit)
            try require(reply.operation == operation.rawValue)
            do {
                _ = try await client.runQuery(request, writePermit: permit)
                throw Failure(line: #line)
            } catch is QuerySafety.Violation {}
            return reply.result
        }
        _ = try await run(.createCollection, namespace)
        _ = try await run(.insertOne, #"{"document":{"_id":"qa","n":1}}"#)
        let inserted = try await run(.findOne, #"{"filter":{"_id":"qa"}}"#)
        try require(ResultCell(ResultProjection.value(at: "n", in: inserted)).text == "1")
        _ = try await run(.updateOne, #"{"filter":{"_id":"qa"},"update":{"$set":{"n":2}}}"#)
        let updated = try await run(.findOne, #"{"filter":{"_id":"qa"}}"#)
        try require(ResultCell(ResultProjection.value(at: "n", in: updated)).text == "2")
        _ = try await run(.deleteOne, #"{"filter":{"_id":"qa"}}"#)
        let count = try await run(.countDocuments, #"{"filter":{}}"#)
        try require(ResultCell(count).text == "0")
        _ = try await run(.dropCollection, namespace)
        await client.disconnect()
        print("PASS scratch create, insert, update, delete and drop with missing and reused permits refused")
    }
}
