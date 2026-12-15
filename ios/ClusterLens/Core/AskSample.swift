import Foundation

// A small, fixed, flat data set for trying Ask without credentials. This
// evaluator applies only to these rows. Connected sessions always use MongoDB.
enum AskSample {
    static let examples = [
        "Which city has the most orders?",
        "How many orders are paid?",
        "What’s the biggest order?",
        "Show 3 paid orders over 500",
        "What are the different cities?",
        "Average total by city"
    ]
    static let documents: [JSONValue] = {
        let orders: [(String, String, Int)] = [
            ("Pune", "paid", 850), ("Delhi", "pending", 340), ("Mumbai", "paid", 1250),
            ("Jaipur", "paid", 420), ("Pune", "pending", 890), ("Mumbai", "paid", 650),
            ("Delhi", "paid", 560), ("Pune", "shipped", 900), ("Mumbai", "shipped", 180),
            ("Kochi", "paid", 720), ("Jaipur", "pending", 550), ("Mumbai", "paid", 2150),
            ("Pune", "paid", 450), ("Delhi", "shipped", 820), ("Mumbai", "pending", 660),
            ("Pune", "paid", 600), ("Mumbai", "paid", 490), ("Mumbai", "shipped", 1750)
        ]
        return orders.enumerated().map { i, row in
            .object(["_id": .integer(Int64(1001 + i)), "city": .string(row.0),
                     "status": .string(row.1), "total": .integer(Int64(row.2))])
        }
    }()
    static let schema = AskSchema(scope: .sample, documents: documents)

    static func run(_ plan: AskPlan) throws -> JSONValue {
        guard plan.scope == .sample else { throw AskProblem.changed }
        func get(_ row: JSONValue, _ key: String) throws -> JSONValue {
            guard let value = ResultProjection.value(at: key, in: row) else { throw AskProblem.field }
            return value
        }
        func number(_ value: JSONValue) throws -> Double {
            guard let result = Double(value.browseLabel), result.isFinite else { throw AskProblem.field }
            return result
        }
        let rows = try documents.filter { row in
            let matches = try plan.conditions.map { condition -> Bool in
                let lhs = try get(row, condition.field), rhs = condition.value.bson
                if case .string = lhs { return lhs == rhs }
                let a = try number(lhs), b = try number(rhs)
                switch condition.comparison {
                case .equal: return a == b
                case .above: return a > b
                case .below: return a < b
                case .atLeast: return a >= b
                case .atMost: return a <= b
                }
            }
            return plan.matchAny ? matches.contains(true) : !matches.contains(false)
        }
        func sorted(_ key: String, _ desc: Bool) throws -> [JSONValue] {
            try rows.sorted { a, b in
                let left = try get(desc ? b : a, key), right = try get(desc ? a : b, key)
                if case .string(let l) = left, case .string(let r) = right { return l < r }
                return try number(left) < number(right)
            }
        }
        switch plan.read {
        case .count: return .integer(Int64(rows.count))
        case .first(let field, let desc): return try sorted(field, desc).first ?? .null
        case .find(let field, let desc, let limit): return .array(Array(try sorted(field, desc).prefix(limit)))
        case .distinct(let field):
            let values = Set(try rows.map { try get($0, field) })
            return .object(["values": .array(values.sorted { $0.browseLabel < $1.browseLabel })])
        case .summarize(let metric, let group, let descending, _):
            let groups = try Dictionary(grouping: rows) { row in
                try group.map { try get(row, $0) } ?? .null
            }
            let ranked = try groups.map { key, groupRows -> (JSONValue, Double) in
                let result: Double
                switch metric {
                case .count: result = Double(groupRows.count)
                case .sum(let field), .average(let field), .minimum(let field), .maximum(let field):
                    let values = try groupRows.map { try number(get($0, field)) }
                    switch metric {
                    case .minimum: result = values.min() ?? 0
                    case .maximum: result = values.max() ?? 0
                    case .average: result = values.reduce(0, +) / Double(values.count)
                    default: result = values.reduce(0, +)
                    }
                }
                return (key, result)
            }.sorted {
                if $0.1 == $1.1 { return $0.0.browseLabel < $1.0.browseLabel }
                return descending ? $0.1 > $1.1 : $0.1 < $1.1
            }
            return .array(ranked.prefix(AskPlan.groupLimit).map { key, result in
                .object(["_id": key, "value": Int64(exactly: result).map(JSONValue.integer) ?? .number(result)])
            })
        }
    }
}

struct AskAnswer {
    let plan: AskPlan
    let result: JSONValue

    var records: [JSONValue] {
        switch (plan.read, result) {
        case (.distinct, .object(let reply)):
            if case .array(let values) = reply["values"] { return values }
            return []
        case (.first, .object): return [result]
        case (_, .array(let array)): return array
        default: return []
        }
    }

    static func label(_ value: JSONValue) -> String {
        if case .null = value { return "No value" }
        return ResultCell(value).text
    }

    static func rounded(_ text: String) -> String {
        guard text.contains("."), let value = Double(text), value.isFinite,
              abs(value) < 1e12, abs(value) >= 0.01 else { return text }
        return value.formatted(.number.precision(.fractionLength(0...2)))
    }

    var groups: [(String, String)] {
        records.compactMap { row in
            guard case .object(let fields) = row, let key = fields["_id"], let value = fields["value"] else { return nil }
            return (Self.label(key), Self.label(value))
        }
    }

    var headline: String {
        let noun = plan.collection
        func counted(_ value: String) -> String {
            "\(value) \(value == "1" ? AskParser.singular(noun) : noun)"
        }
        switch plan.read {
        case .count: return counted(Self.label(result))
        case .distinct(let field):
            guard !records.isEmpty else { return "No values found" }
            if field.lowercased() == "city" { return records.count == 1 ? "1 city" : "\(records.count) cities" }
            return "\(records.count) different \(field) \(records.count == 1 ? "value" : "values")"
        case .find: return records.isEmpty ? "No matches" : "Showing " + counted(String(records.count))
        case .first(let field, _):
            guard let record = records.first else { return "No matches" }
            if field != "_id", let value = ResultProjection.value(at: field, in: record) {
                return "\(field.capitalized) is \(Self.label(value))"
            }
            return "One match"
        case .summarize(let metric, let group, let descending, let winner):
            let pairs = groups
            guard let lead = pairs.first else { return "No matches" }
            guard let group else {
                let formatted = Self.rounded(lead.1)
                return "\(metric.title) is " + (formatted == lead.1 ? formatted : "about \(formatted)")
            }
            if winner {
                let tied = pairs.prefix { $0.1 == lead.1 }
                let measure = metric == .count ? counted(lead.1) : "\(lead.1) (\(metric.title.lowercased()))"
                if tied.count > 1 { return "\(tied.count) shown are tied at \(measure)" }
                if metric == .count { return "\(lead.0) has \(measure)" }
                return "\(lead.0) has the \(descending ? "highest" : "lowest") \(metric.title.lowercased())"
            }
            return "\(metric.title) by \(group)"
        }
    }
}
