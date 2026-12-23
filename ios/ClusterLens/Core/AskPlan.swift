import Foundation

// Only a parsed question can create a plan. It contains no raw JSON, operation
// name, connection string, command, or user-provided aggregation stage.
struct AskPlan: Equatable, Sendable {
    enum Metric: Equatable, Sendable {
        case count, sum(String), average(String), minimum(String), maximum(String)

        var title: String {
            switch self {
            case .count: return "Count"
            case .sum(let name): return "Sum of \(name)"
            case .minimum(let name): return "Lowest \(name)"
            case .maximum(let name): return "Highest \(name)"
            case .average(let name): return "Average \(name)"
            }
        }
        var accumulator: JSONValue {
            switch self {
            case .count: return .object(["$sum": .integer(1)])
            case .sum(let name): return .object(["$sum": .string("$" + name)])
            case .minimum(let name): return .object(["$min": .string("$" + name)])
            case .maximum(let name): return .object(["$max": .string("$" + name)])
            case .average(let name): return .object(["$avg": .string("$" + name)])
            }
        }
    }

    enum Read: Equatable, Sendable {
        case find(field: String, descending: Bool, limit: Int)
        case first(field: String, descending: Bool)
        case distinct(String)
        case count
        case summarize(Metric, group: String?, descending: Bool, winner: Bool)
    }

    enum Comparison: String, Sendable {
        case equal = "$eq", above = "$gt", below = "$lt", atLeast = "$gte", atMost = "$lte"
        var label: String {
            switch self {
            case .equal: "="
            case .above: ">"
            case .below: "<"
            case .atLeast: "≥"
            case .atMost: "≤"
            }
        }
    }

    enum Literal: Equatable, Sendable {
        case text(String), integer(Int64), decimal(String), boolean(Bool), date(Int64)
        var bson: JSONValue {
            switch self {
            case .text(let string): return .string(string)
            case .integer(let value): return .integer(value)
            case .decimal(let text): return .object(["$numberDecimal": .string(text)])
            case .boolean(let value): return .bool(value)
            case .date(let ms): return .object(["$date": .object(["$numberLong": .string(String(ms))])])
            }
        }
        var display: String {
            switch self {
            case .text(let text): return "“\(text)”"
            case .date(let ms): return Date(timeIntervalSince1970: Double(ms)/1000).ISO8601Format()
            default: return bson.browseLabel
            }
        }
    }

    struct Condition: Equatable, Sendable {
        let field: String
        let comparison: Comparison
        let value: Literal
        var clause: JSONValue {
            .object([field: .object([comparison.rawValue: value.bson])])
        }
    }

    let scope: AskScope
    var collection: String { scope.collection }
    let read: Read
    let conditions: [Condition]
    let matchAny: Bool
    private let approximateIDOrder: Bool
    static let groupLimit = 20

    init(_ question: String, schema: AskSchema, now: Date = Date()) throws {
        var parser = try AskParser(question, schema: schema, now: now)
        let parsed = try parser.parse()
        scope = schema.scope
        read = parsed.0
        conditions = parsed.1
        matchAny = parsed.2
        switch read {
        case .find(let field, _, _), .first(let field, _):
            approximateIDOrder = field == "_id" && schema.hasObjectIDs
        default: approximateIDOrder = false
        }
        try QuerySafety.validate(operation: operation, input: input)
    }

    var operation: QueryOperation {
        switch read {
        case .find: .find
        case .first: .findOne
        case .distinct: .distinct
        case .count: .countDocuments
        case .summarize: .aggregate
        }
    }

    var input: [String: JSONValue] {
        let clauses = conditions.map(\.clause)
        let filter: JSONValue = clauses.isEmpty ? .object([:]) :
            (clauses.count == 1 ? clauses[0] : .object([matchAny ? "$or" : "$and": .array(clauses)]))
        switch read {
        case .find(let field, let descending, let limit):
            return ["filter": filter, "sort": .object([field: .integer(descending ? -1 : 1)]),
                    "limit": .integer(Int64(limit))]
        case .first(let field, let descending):
            return ["filter": filter, "sort": .object([field: .integer(descending ? -1 : 1)])]
        case .distinct(let field):
            return ["field": .string(field), "filter": filter]
        case .count:
            return ["filter": filter]
        case .summarize(let metric, let group, let descending, _):
            var stages: [JSONValue] = []
            if !clauses.isEmpty { stages.append(.object(["$match": filter])) }
            stages.append(.object(["$group": .object([
                "_id": group.map { .string("$" + $0) } ?? .null,
                "value": metric.accumulator
            ])]))
            if group != nil {
                stages.append(.object(["$sort": .object(["value": .integer(descending ? -1 : 1)])]))
            }
            stages.append(.object(["$limit": .integer(group == nil ? 1 : Int64(Self.groupLimit))]))
            return ["pipeline": .array(stages)]
        }
    }

    // Always bound to the reviewed collection, including when the user has
    // separately unlocked writes in the manual workbench.
    func request(in destination: AskScope) throws -> QueryRequest {
        guard scope == destination, case .connected(let context, _) = destination,
              [.find, .findOne, .distinct, .countDocuments, .aggregate].contains(operation) else {
            throw FindQuery.invalid("Reopen Ask from the selected collection.")
        }
        try context.validate()
        return try QueryRequest(connectionID: context.connectionID, authorizationID: nil,
                                database: context.database, collection: collection,
                                operation: operation, sourceText: JSONValue.object(input).prettyPrinted)
    }

    var summary: String {
        let action: String
        switch read {
        case .find(let field, let descending, let limit):
            action = "Up to \(limit) · \(field) \(descending ? "↓" : "↑")"
        case .first(let field, let descending):
            action = "One document · \(field) \(descending ? "↓" : "↑")"
        case .distinct(let field): action = "Different values of \(field)"
        case .count: action = "Count matching documents"
        case .summarize(let metric, let group, let descending, _):
            action = metric.title + (group.map { " by \($0) · \(descending ? "top" : "bottom") \(Self.groupLimit)" } ?? "")
        }
        let filters = conditions.map { "\($0.field) \($0.comparison.label) \($0.value.display)" }
        let description = approximateIDOrder ? action + " · Approximate creation order" : action
        return filters.isEmpty ? description : description + "  ·  " + filters.joined(separator: matchAny ? " or " : " and ")
    }
}
