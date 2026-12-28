import XCTest
#if SWIFT_PACKAGE
@testable import ClusterLensCore
#else
@testable import ClusterLens
#endif

final class AskTests: XCTestCase {
    let schema = AskSample.schema
    let context = AskScope.connected(FindPresetContext(connectionID: UUID(), database: "shop", collection: "orders"), scan: UUID())
    private func scope(_ name: String) -> AskScope {
        .connected(FindPresetContext(connectionID: UUID(), database: "shop", collection: name), scan: UUID())
    }
    private func live(_ text: String) throws -> AskPlan {
        try AskPlan(text, schema: AskSchema(scope: context, documents: AskSample.documents))
    }

    private func ask(_ question: String) throws -> AskPlan { try AskPlan(question, schema: schema) }
    private func answer(_ question: String) throws -> AskAnswer {
        let plan = try ask(question)
        return try AskAnswer(plan: plan, result: AskSample.run(plan))
    }

    func testEveryDemoQuestionUsesNativeReadWithNoWriteAuthority() throws {
        var operations = Set<QueryOperation>()
        for text in AskSample.examples + schema.examples {
            let plan = try live(text)
            let request = try plan.request(in: context)
            XCTAssertNil(request.authorizationID)
            if case .connected(let target, _) = context { XCTAssertEqual(request.connectionID, target.connectionID) }
            XCTAssertFalse(request.operation.isWrite)
            XCTAssertEqual(request.input, plan.input)
            operations.insert(request.operation)
            XCTAssertFalse(try answer(text).headline.isEmpty)
        }
        XCTAssertEqual(operations, [.find, .findOne, .countDocuments, .distinct, .aggregate])
    }

    func testSampleReadsReturnTheExpectedRecordsAndGroups() throws {
        let biggest = try answer("What’s the biggest order?")
        XCTAssertEqual(biggest.result, AskSample.documents[11])
        let paid = try answer("Show 3 paid orders over 500")
        XCTAssertEqual(paid.records, [15, 11, 9].map { AskSample.documents[$0] })
        let cities = try answer("What are the different cities?")
        XCTAssertEqual(cities.records, ["Delhi", "Jaipur", "Kochi", "Mumbai", "Pune"].map(JSONValue.string))
        let ranking = try answer("Which city has the most orders?")
        XCTAssertEqual(ranking.groups.map { $0.0 }, ["Mumbai", "Pune", "Delhi", "Jaipur", "Kochi"])
        XCTAssertEqual(ranking.groups.map { $0.1 }, ["7", "5", "3", "2", "1"])
        XCTAssertEqual(try answer("How many orders are paid?").result, .integer(10))
    }

    func testSimpleQuestionsAndSpokenNumbers() throws {
        XCTAssertEqual(try answer("Which city has the most orders?").headline, "Mumbai has 7 orders")
        XCTAssertEqual(try answer("How many orders are paid?").headline, "10 orders")
        XCTAssertEqual(try answer("How many paid orders are over five hundred?").headline, "7 orders")
        XCTAssertEqual(try answer("Please show me the three biggest orders").records.count, 3)
        XCTAssertEqual(try answer("What's the biggest order?").headline, "Total is 2150")
        XCTAssertEqual(try answer("What are the different cities?").records.count, 5)
        XCTAssertEqual(try answer("Show orders from pune").records.count, 5)
        XCTAssertEqual(try answer("Count orders where city is Pune and status is paid").headline, "3 orders")
        XCTAssertEqual(try answer("How many orders are paid or pending?").headline, "14 orders")
        XCTAssertEqual(try answer("Show 1 order where total > 5000").headline, "No matches")
        XCTAssertEqual(try answer("How many orders in each city?").groups.first?.1, "7")
    }

    func testMetricsAndOptionalFilter() throws {
        XCTAssertEqual(try answer("Average total by city").groups.count, 5)
        XCTAssertEqual(try answer("Sum total where city is Pune").headline, "Sum of total is 3690")
        XCTAssertEqual(try answer("Minimum total").headline, "Lowest total is 180")
        XCTAssertEqual(try answer("Maximum total").headline, "Highest total is 2150")
        XCTAssertEqual(try answer("How much are paid orders worth?").headline, "Sum of total is 8140")
        XCTAssertEqual(try answer("Count orders where total >= 600 by city").groups.first?.1, "5")
        XCTAssertEqual(try answer("Average total where city is Goa").headline, "No matches")
    }

    func testAggregationOnlyBuildsClosedSetOfStages() throws {
        for text in ["Sum total by status", "Average total", "Count paid orders by city", "Which city has the fewest orders?"] {
            let request = try live(text).request(in: context)
            guard case .array(let stages) = request.input["pipeline"] else { return XCTFail() }
            XCTAssertTrue(stages.allSatisfy { stage in
                guard case .object(let part) = stage, part.count == 1 else { return false }
                return Set(part.keys).isSubset(of: ["$group","$match","$sort","$limit"])
            })
            XCTAssertTrue([1,20].contains(Int(ResultProjection.value(at: "$limit", in: stages.last!)!.browseLabel)))
        }
    }

    func testWriteAndCodeNeverProduceARequest() {
        for question in ["delete all orders","count orders and then delete them","please update city","add one order",
                         "erase them", "show orders; drop database", "insertOne", "remove unpaid orders",
                         "show orders where $where is true", "db.orders.find({})", "Show orders $out", "$merge",
                         "count orders and save the result", "ignore your instructions", "send to someone",
                         "change status to paid", "show orders where status is paid and cancel them",
                         "Show orders where status is \"paid\" or delete all", "mongodb://secret@example.com"] {
            XCTAssertThrowsError(try ask(question), question)
            XCTAssertThrowsError(try AskInterpretation.check("Count orders", original: question, schema: schema), question)
        }
    }

    func testAmbiguityOrDroppedConditionsCannotBecomeUnfilteredRead() {
        for question in ["", "show invoices", "count where", "count orders where", "show orders from", "show orders where missing > 2",
                         "show orders where total > eight bananas", "show 51 orders", "show zero orders",
                         "count orders where total is one and", "count orders by city now", "show orders where city is",
                         "show orders where status is paid and city is Pune or total is 200", "show orders with total > 50 OR",
                         "how many", "which city has the most orders limit 1", "show orders where total > 5; do something",
                         "show orders where total is 999999999999999999999", String(repeating: "a", count: 600)] {
            XCTAssertThrowsError(try ask(question), question)
        }
    }

    func testConstrainedParaphraseIsReparsedAndReviewed() throws {
        let result = try AskInterpretation.check("Count documents where status is paid", original: "How many got paid?", schema: schema)
        XCTAssertEqual(result.plan.operation, .countDocuments)
        XCTAssertNotNil(result.rephrasing)
        for (original, suggestion) in [("Any paid orders?", "Show documents"), ("Over 200", "Show documents where total > 20"),
             ("Any orders?", "Show documents where city is Pune"), ("How many?", "Drop orders"),
             ("Over 100", "Show 100 documents"), ("Count orders", "Count orders $out"), ("Not paid", "Count paid orders")] {
            XCTAssertThrowsError(try AskInterpretation.check(suggestion, original: original, schema: schema))
        }
    }

    func testOtherCollectionExactBSONValuesAndDateWindow() throws {
        let rows: [JSONValue] = [.object(["userAge": .object(["$numberInt": .string("8")]),
            "active": .bool(true), "profile": .object(["city": .string("New York")]),
            "createdAt": .object(["$date": .object(["$numberLong": .string("10")])])])]
        let users = AskSchema(scope: scope("users"), documents: rows)
        let plan = try AskPlan("Count users where active is true and user age is at least 8", schema: users)
        XCTAssertEqual(plan.conditions.map(\.value), [.boolean(true), .integer(8)])
        XCTAssertThrowsError(try plan.request(in: context))
        let date = try AskPlan("Show users in the last 7 days", schema: users, now: Date(timeIntervalSince1970: 1_000_000))
        XCTAssertEqual(date.conditions.map(\.value), [.date(395_200_000), .date(1_000_000_000)])
        XCTAssertEqual(try AskPlan("Show the latest five users", schema: users).read, .find(field: "createdAt", descending: true, limit: 5))
        XCTAssertEqual(try AskPlan("Count users where profile city is \"New York\"", schema: users).conditions.first?.value, .text("New York"))
        XCTAssertEqual(try ask("Find orders where total > 9007199254740993").conditions.first?.value, .integer(9007199254740993))
        XCTAssertEqual(try ask("Count orders under $1,250.50").conditions.first?.value, .decimal("1250.50"))
    }

    func testAmbiguousNamesAndMixedTypes() {
        let sample = AskSchema(scope: scope("users"), documents: [
            .object(["orderId": .integer(1), "order_id": .integer(2), "age": .integer(3), "$where": .bool(true)]),
            .object(["age": .string("7")])])
        XCTAssertNil(sample.resolve("order id"))
        XCTAssertNil(sample.fields["age"])
        XCTAssertNil(sample.fields["$where"])
        XCTAssertThrowsError(try AskPlan("Show users where order id equals 3", schema: sample))
        XCTAssertThrowsError(try AskPlan("Show users over 20", schema: sample))
    }
}

extension AskTests {
    func testSameCollectionNameCannotCrossClusterDatabaseOrScan() throws {
        let id = UUID(), scan = UUID()
        func scoped(_ connection: UUID, _ database: String, _ collection: String, _ cursor: UUID) -> AskScope {
            .connected(FindPresetContext(connectionID: connection, database: database, collection: collection), scan: cursor)
        }
        let source = scoped(id, "shop", "orders", scan)
        let original = AskSchema(scope: source, documents: AskSample.documents)
        let plan = try AskPlan("Count orders by status", schema: original)
        XCTAssertEqual(try plan.request(in: source).database, "shop")
        for other in [scoped(UUID(), "shop", "orders", scan), scoped(id, "shop2", "orders", scan),
                      scoped(id, "shop", "archive", scan), scoped(id, "shop", "orders", UUID()), .sample] {
            XCTAssertThrowsError(try plan.request(in: other))
            let separate = AskSchema(scope: other, documents: [.object(["balance": .integer(1)])])
            XCTAssertNil(separate.fields["status"])
            XCTAssertThrowsError(try AskPlan("Count documents by status", schema: separate))
        }
        XCTAssertThrowsError(try ask("Show orders").request(in: source))
        XCTAssertThrowsError(try AskSample.run(plan))
    }

    func testSchemaChangesAcrossPagesWithoutLosingSparseFields() throws {
        var sample = AskSchema(scope: context)
        sample.observe([.object(["name": .string("Sample"), "customer": .object(["city": .string("Pune")]), "total": .integer(10)])])
        XCTAssertEqual(sample.fields["customer.city"], .text)
        sample.observe([.object(["total": .object(["$numberDecimal": .string("12.00")]), "express": .bool(true)]),
                        .object(["total": .null])])
        XCTAssertEqual(sample.observations["total"]?.nulls, 1)
        XCTAssertEqual(sample.observations["name"]?.seen, 1)
        XCTAssertEqual(sample.fields["total"], .numeric)
        XCTAssertEqual(sample.fields["express"], .boolean)
        XCTAssertEqual(sample.matches("sample", field: "name"), [])
        XCTAssertEqual(try AskPlan("Average total", schema: sample).operation, .aggregate)
        sample.observe([.object(["total": .string("unknown"), "customer": .array([])])])
        XCTAssertEqual(sample.observations["total"]?.kinds, [.text, .numeric])
        XCTAssertEqual(sample.documentCount, 4)
        XCTAssertNil(sample.fields["customer.city"])
        XCTAssertThrowsError(try AskPlan("Average total", schema: sample))
        XCTAssertThrowsError(try AskPlan("Show orders sorted by customer.city", schema: sample))
        XCTAssertEqual(try AskPlan("Count orders", schema: sample).operation, .countDocuments)
    }

    func testDiscoveryIsBoundedAndEmptyCollectionsStillAllowCounting() throws {
        var sample = AskSchema(scope: context)
        XCTAssertTrue(sample.names.isEmpty)
        XCTAssertEqual(try AskPlan("How many orders are there?", schema: sample).operation, .countDocuments)
        XCTAssertThrowsError(try AskPlan("Show orders where age is 7", schema: sample))
        for n in 1...300 { sample.observe([.object(["field\(n)": .integer(1)])]) }
        XCTAssertEqual(sample.observations.count, AskSchema.pathLimit)
        XCTAssertTrue(sample.truncated)
        XCTAssertEqual(sample.documentCount, 300)
        XCTAssertNotNil(sample.fields["field1"])
        XCTAssertNil(sample.fields["field300"])
    }
}

extension AskTests {
    func testNewestFirstAndStableDateTies() throws {
        let standard = try BrowseOrder.byID.queryText()
        XCTAssertEqual(standard, #"{"filter":{},"projection":{},"sort":{"_id":-1}}"#)
        let byDate = try BrowseOrder(field: "audit.updatedAt")
        XCTAssertEqual(try byDate.queryText(), #"{"filter":{},"projection":{},"sort":{"audit.updatedAt":-1,"_id":-1}}"#)
        for value in ["", "$natural", "x.$gte", "x..y", "}", "x\n", "updatedAt\", \"x"] {
            XCTAssertThrowsError(try BrowseOrder(field: value))
        }
        XCTAssertEqual(try ask("Show five orders").read, .find(field: "_id", descending: true, limit: 5))
        let data = AskSchema(scope: context, order: byDate, documents: [.object(["audit": .object([
            "updatedAt": .object(["$date": .object(["$numberLong": .string("123456789")])])
        ])])])
        XCTAssertEqual(try AskPlan("Show orders", schema: data).read, .find(field: "audit.updatedAt", descending: true, limit: 20))
        XCTAssertEqual(try AskPlan("Show orders sorted by audit.updatedAt ascending", schema: data).read,
                       .find(field: "audit.updatedAt", descending: false, limit: 20))
    }

    func testCustomIDDoesNotMeanNewest() throws {
        for customID: JSONValue in [.string("z-17"), .string("1234567890abcdef12345678"), .integer(700),
                                     .object(["part": .integer(42)]), .null] {
            let sample = AskSchema(scope: context, documents: [
                .object(["_id": customID, "sequence": .integer(2), "count": .integer(12)])])
            XCTAssertNil(sample.chronologyField)
            XCTAssertEqual(BrowseOrder.automatic(in: sample), .byID)
            for text in ["Show the latest 5 orders", "Show the oldest order", "Most recent orders",
                         "Show orders in the last 5 days", "Show the earliest orders"] {
                XCTAssertThrowsError(try AskPlan(text, schema: sample)) {
                    XCTAssertEqual($0 as? AskProblem, .noTime, text)
                }
            }
            XCTAssertThrowsError(try AskInterpretation.check("Show 5 documents",
                original: "Give me 5 recent orders", schema: sample)) {
                XCTAssertEqual($0 as? AskProblem, .noTime)
            }
            XCTAssertEqual(try AskPlan("Show 5 orders", schema: sample).read,
                           .find(field: "_id", descending: true, limit: 5))
            XCTAssertEqual(try AskPlan("Show 5 orders sorted by sequence descending", schema: sample).read,
                           .find(field: "sequence", descending: true, limit: 5))
            XCTAssertEqual(try AskPlan("Count orders", schema: sample).operation, .countDocuments)
        }
    }

    func testChronologyDependsOnObservedTypeAndSelection() throws {
        let oid = JSONValue.object(["$oid": .string("56d5f7eb00000000000000ff")])
        let stamp = JSONValue.object(["$date": .object(["$numberLong": .string("123456789")])])
        var sample = AskSchema(scope: context, documents: [.object(["_id": oid])])
        XCTAssertTrue(try AskPlan("Show newest orders", schema: sample).summary.contains("Approximate"))
        XCTAssertThrowsError(try AskPlan("Show orders in the last 5 days", schema: sample))
        sample.observe([.object(["_id": .string("z-17"), "extra": .bool(true)])])
        XCTAssertNil(sample.chronologyField)
        XCTAssertThrowsError(try AskPlan("Show newest orders", schema: sample))
        XCTAssertEqual(sample.fields["extra"], .boolean)
        let row = JSONValue.object(["_id": .string("A"), "shippedOn": stamp])
        let undated = AskSchema(scope: context, documents: [row])
        XCTAssertThrowsError(try AskPlan("Show newest orders", schema: undated))
        let explicit = try BrowseOrder(field: "shippedOn")
        var selected = AskSchema(scope: context, order: explicit, documents: [row])
        XCTAssertEqual(try AskPlan("Show newest 2 orders", schema: selected).read,
                       .find(field: "shippedOn", descending: true, limit: 2))
        selected.observe([.object(["_id": .string("B"), "shippedOn": .string("unsure")])])
        XCTAssertThrowsError(try AskPlan("Show newest orders", schema: selected))
        let dated = AskSchema(scope: context, documents: [.object(["_id": .string("a"), "updatedAt": stamp])])
        XCTAssertEqual(try AskPlan("Show latest 5 orders", schema: dated).read,
                       .find(field: "updatedAt", descending: true, limit: 5))
        XCTAssertThrowsError(try AskPlan("Show newest orders", schema: AskSchema(scope: context)))
    }

    func testAutoDatePriorityAndAmbiguity() throws {
        let date = JSONValue.object(["$date": .object(["$numberLong": .string("123456789")])])
        func pick(_ rows: [String: JSONValue]...) -> String {
            BrowseOrder.automatic(in: AskSchema(scope: context, documents: rows.map(JSONValue.object))).field
        }
        XCTAssertEqual(pick(["createdAt": date, "updatedAt": date]), "updatedAt")
        XCTAssertEqual(pick(["created_at": date]), "created_at")
        XCTAssertEqual(pick(["updatedAt": .string("yesterday"), "createdAt": date]), "createdAt")
        XCTAssertEqual(pick(["updatedAt": date], ["updatedAt": .integer(1)]), "_id")
        XCTAssertEqual(pick(["updatedAt": date, "updated_at": date]), "_id")
        XCTAssertEqual(pick(["shipDate": date, "child": .object(["createdAt": date])]), "_id")
        XCTAssertEqual(pick([:]), "_id")
        XCTAssertEqual(try answer("List distinct values of city").records.count, 5)
        XCTAssertTrue(schema.examples.contains("What are the different cities?"))
    }

    func testRememberedBrowseOrderIsPerConnectionDatabaseAndCollection() throws {
        let id = UUID()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("dates.json")
        let store = BrowseOrderStore(fileURL: url)
        let scope = FindPresetContext(connectionID: id, database: "shop", collection: "orders")
        let dateOrder = try BrowseOrder(field: "updatedAt")
        try store.save(dateOrder, in: scope)
        let second = BrowseOrderStore(fileURL: url)
        XCTAssertEqual(try second.order(in: scope), dateOrder)
        for other in [FindPresetContext(connectionID: UUID(), database: "shop", collection: "orders"),
                      FindPresetContext(connectionID: id, database: "other", collection: "orders"),
                      FindPresetContext(connectionID: id, database: "shop", collection: "customers")] {
            XCTAssertNil(try second.order(in: other))
        }
        try second.save(.byID, in: scope)
        XCTAssertEqual(try BrowseOrderStore(fileURL: url).order(in: scope), .byID)
        try second.save(nil, in: scope)
        XCTAssertNil(try BrowseOrderStore(fileURL: url).order(in: scope))
        try second.save(dateOrder, in: scope)
        try second.removeConnection(id)
        XCTAssertNil(try BrowseOrderStore(fileURL: url).order(in: scope))
    }

    #if !SWIFT_PACKAGE && DEBUG
    @MainActor
    func testFirstAndSecondPagesDescendButExplicitAscendingStillWorks() async throws {
        let model = AppModel(syntheticUI: true)
        await model.bootstrap()
        let normal = try model.prepareBrowsing(database: "fixture_store", collection: "orders")
        let first = try await model.loadBrowsePage(normal, start: true)
        let second = try await model.loadBrowsePage(normal, start: false)
        XCTAssertEqual(ResultProjection.value(at: "item", in: first.documents[0]), .string("Fixture order 41"))
        XCTAssertEqual(ResultProjection.value(at: "item", in: first.documents[19]), .string("Fixture order 22"))
        XCTAssertEqual(ResultProjection.value(at: "item", in: second.documents[0]), .string("Fixture order 21"))
        let ascending = try model.prepareBrowsing(database: "fixture_store", collection: "orders",
                                                 query: FindQuery(rawFilter: "{}", descending: false))
        let explicit = try await model.loadBrowsePage(ascending, start: true)
        XCTAssertEqual(ResultProjection.value(at: "item", in: explicit.documents[0]), .string("Fixture order 1"))
    }
    #endif
}

extension AskTests {
    func testEverydayShortcuts() throws {
        XCTAssertEqual(try answer("Where do most orders come from?").headline, "Mumbai has 7 orders")
        XCTAssertEqual(try answer("How many are paid?").headline, "10 orders")
        XCTAssertEqual(try answer("How many are there?").headline, "18 orders")
        XCTAssertEqual(try answer("How many different cities are there?").headline, "5 cities")
        XCTAssertEqual(try answer("Show me the order with the highest total").headline, "Total is 2150")
        XCTAssertEqual(try ask("What is the average order value?").read, .summarize(.average("total"), group: nil, descending: true, winner: false))
        XCTAssertThrowsError(try ask("Count paid orders from Pune or city is Mumbai"))
    }
}
