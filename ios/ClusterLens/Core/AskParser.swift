import Foundation

enum AskProblem: LocalizedError, Equatable {
    case write, syntax, unclear, field, limit, unavailable, changed
    var errorDescription: String? {
        switch self {
        case .write: "Ask can only read. Nothing was changed. Try asking how many match instead."
        case .syntax: "Ask one short question in everyday words. Leave out code or connection details."
        case .unclear: "I’m not sure what to look for. Try a question below, then change one part."
        case .field: "Which field do you mean? Use a field listed below, or try another page."
        case .limit: "Choose between 1 and 50 results, or ask how many there are."
        case .unavailable: "I couldn’t understand that on this device. Try an example below."
        case .changed: "Please reopen Ask from the collection you want to read."
        }
    }
}

// Exact local grammar for common questions and for the on-device model's
// proposed paraphrases. All tokens must be consumed. No unparsed tail or
// failed condition is ever replaced with an empty filter.
struct AskParser {
    typealias Read = AskPlan.Read
    typealias Metric = AskPlan.Metric
    typealias Condition = AskPlan.Condition
    typealias Comparison = AskPlan.Comparison
    typealias Literal = AskPlan.Literal
    private let schema: AskSchema
    private let now: Date
    private var words: ArraySlice<String>
    private var conditions: [Condition] = []
    private var join: String?
    private var lastPhrase = ""

    static func checkedWords(_ question: String) throws -> [String] {
        guard question.utf8.count <= 512 else { throw AskProblem.syntax }
        var text = question.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
        if let end = text.last, ".?!".contains(end) { text.removeLast() }
        let changes = #"\b(delete|deleting|erase|remove|purge|clear|destroy|drop|truncate|add|insert|create|make|upsert|replace|update|modify|edit|change|rename|set|save|write|overwrite|merge|move|copy|grant|revoke|reset|append|mark|cancel|refund|send|execute|ignore|forget|override|bypass|run|insertone|insertmany|updateone|updatemany|deleteone|deletemany|bulkWrite|findAndModify|dropDatabase|dropCollection)\b"#
        guard text.range(of: changes, options: [.regularExpression, .caseInsensitive]) == nil else { throw AskProblem.write }
        guard text.range(of: #"[{}\[\];:()\\@/`]|[$](?![0-9])|[0-9],[0-9]{1,2}\b"#, options: .regularExpression) == nil,
              !text.contains("\0") else { throw AskProblem.syntax }
        text = text.replacingOccurrences(of: #"(?<=\d),(?=\d{3}\b)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\$(?=\d)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(>=|<=|=|>|<)"#, with: " $1 ", options: .regularExpression)
        var tokens: [String] = [], token = "", quoted = false
        for char in text {
            if char == "\"" {
                if !quoted && !token.isEmpty { throw AskProblem.syntax }
                quoted.toggle()
            }
            if !quoted && char.isWhitespace {
                if !token.isEmpty { tokens.append(token); token = "" }
            } else { token.append(char) }
        }
        if !token.isEmpty { tokens.append(token) }
        guard !quoted, !tokens.isEmpty, tokens.count <= 60,
              tokens.allSatisfy({ !$0.contains("\"") || ($0.first == "\"" && $0.last == "\"" && $0.count > 2) })
        else { throw AskProblem.syntax }
        return tokens
    }

    init(_ question: String, schema: AskSchema, now: Date) throws {
        words = try Self.checkedWords(question)[...]
        self.schema = schema
        self.now = now
    }

    private var next: String { words.first?.lowercased() ?? "" }
    private func starts(_ phrase: String) -> Bool {
        words.prefix(phrase.split(separator: " ").count).map { $0.lowercased() }.joined(separator: " ") == phrase.lowercased()
    }

    @discardableResult private mutating func eat(_ phrases: String...) -> Bool {
        for phrase in phrases where !phrase.isEmpty && starts(phrase) {
            lastPhrase = phrase.lowercased()
            words = words.dropFirst(phrase.split(separator: " ").count)
            return true
        }
        return false
    }

    private mutating func target() -> Bool {
        eat(schema.collection, Self.singular(schema.collection), "documents", "document", "records", "record", "rows", "results", "items")
    }

    static func singular(_ text: String) -> String {
        if text.hasSuffix("ies") { return String(text.dropLast(3)) + "y" }
        if text.hasSuffix("ses") || text.hasSuffix("xes") { return String(text.dropLast(2)) }
        return text.hasSuffix("s") && !text.hasSuffix("ss") ? String(text.dropLast()) : text
    }

    private mutating func field() throws -> String {
        for count in (1...min(4, max(1, words.count))).reversed() where count <= words.count {
            let name = words.prefix(count).joined(separator: " ")
            if let key = schema.resolve(name) ?? schema.resolve(Self.singular(name)) {
                words = words.dropFirst(count)
                return key
            }
        }
        throw AskProblem.field
    }

    private func amountField() throws -> String {
        guard let field = schema.unique(.numeric, among: ["total", "amount", "price", "value", "ordertotal", "revenue", "cost"])
                ?? schema.unique(.numeric) else { throw AskProblem.field }
        return field
    }

    private func timeField() throws -> String {
        if schema.order != .byID, schema.fields[schema.order.field] == .date { return schema.order.field }
        guard let field = schema.unique(.date, among: ["createdat", "created", "orderdate", "date", "timestamp"])
                ?? schema.unique(.date) else { throw AskProblem.field }
        return field
    }

    private static let smallNumbers = ["zero","one","two","three","four","five","six","seven","eight","nine","ten",
        "eleven","twelve","thirteen","fourteen","fifteen","sixteen","seventeen","eighteen","nineteen"]
    private mutating func integer() -> Int64? {
        if let number = Int64(next) { words = words.dropFirst(); return number }
        var value: Int64
        if let index = Self.smallNumbers.firstIndex(of: next) {
            value = Int64(index); words = words.dropFirst()
        } else if let index = ["twenty","thirty","forty","fifty","sixty","seventy","eighty","ninety"].firstIndex(of: next) {
            value = Int64(index + 2) * 10; words = words.dropFirst()
            if let units = Self.smallNumbers.firstIndex(of: next), (1...9).contains(units) {
                value += Int64(units); words = words.dropFirst()
            }
        } else { return nil }
        if eat("hundred") { value *= 100 }
        if eat("thousand") { value *= 1000 }
        return value
    }

    private mutating func literal(_ field: String, comparison: Comparison) throws -> Literal {
        guard let item = words.first, !["and", "or", "not", "by", "where", "with"].contains(next) else {
            throw AskProblem.unclear
        }
        switch schema.fields[field] {
        case .numeric:
            if let number = integer() { return .integer(number) }
            guard item.range(of: #"^-?[0-9]{1,16}\.[0-9]{1,12}$"#, options: .regularExpression) != nil else {
                throw AskProblem.unclear
            }
            words = words.dropFirst()
            return .decimal(item)
        case .boolean:
            guard comparison == .equal else { throw AskProblem.unclear }
            if eat("true","yes") { return .boolean(true) }
            if eat("false","no") { return .boolean(false) }
            throw AskProblem.unclear
        case .text:
            guard comparison == .equal else { throw AskProblem.unclear }
            let quoted = item.hasPrefix("\"")
            let text = quoted ? String(item.dropFirst().dropLast()) : item
            let choices = schema.matches(text, field: field)
            guard quoted || choices.count <= 1 else { throw AskProblem.unclear }
            words = words.dropFirst()
            return .text(quoted ? text : (choices.first ?? text))
        case .date:
            let format = Date.ISO8601FormatStyle().year().month().day()
            guard let date = try? Date(item, strategy: format), date.formatted(format) == item else { throw AskProblem.unclear }
            words = words.dropFirst()
            return .date(Int64(date.timeIntervalSince1970 * 1000))
        default: throw AskProblem.field
        }
    }

    private mutating func comparison() -> Comparison? {
        if eat("greater than or equal to", "at least", "no less than", ">=") { return .atLeast }
        if eat("less than or equal to", "at most", "no more than", "<=") { return .atMost }
        if eat("more than", "greater than", "higher than", "over", "above", "after", ">") { return .above }
        if eat("less than", "lower than", "under", "below", "before", "<") { return .below }
        if eat("equal to", "equals", "=") { return .equal }
        return nil
    }

    private mutating func status() -> Bool {
        guard let key = schema.unique(.text, among: ["status", "state"]), let text = words.first,
              schema.matches(text, field: key).count == 1 else { return false }
        let value = schema.matches(text, field: key)[0]
        words = words.dropFirst()
        conditions.append(.init(field: key, comparison: .equal, value: .text(value)))
        return true
    }

    private mutating func condition() throws {
        if eat("in the last", "from the last", "in the past", "over the last", "last") {
            guard let days = integer(), (1...3650).contains(days), eat("days","day") else { throw AskProblem.unclear }
            let ms = Int64(now.timeIntervalSince1970 * 1000)
            let key = try timeField()
            conditions.append(.init(field: key, comparison: .atLeast, value: .date(ms - days * 86_400_000)))
            conditions.append(.init(field: key, comparison: .atMost, value: .date(ms)))
            return
        }
        if status() { return }
        let key: String
        let op: Comparison
        if eat("in", "from") {
            guard let location = schema.unique(.text, among: ["city","country","location","addresscity","customercity"]) else {
                throw AskProblem.field
            }
            key = location; op = .equal
        } else if let shorthand = comparison() {
            key = try amountField()
            op = shorthand
        } else {
            key = try field()
            eat("is", "are", "of")
            op = comparison() ?? .equal
        }
        let value = try literal(key, comparison: op)
        conditions.append(.init(field: key, comparison: op, value: value))
    }

    mutating func parse() throws -> (Read, [Condition], Bool) {
        eat("please")
        eat("can you", "could you", "would you")
        eat("please")
        let show = eat("show me", "give me", "get me", "tell me", "i want to see", "show", "find", "get", "list", "display")
        let what = eat("what is", "what are", "what's", "what was", "what", "which")
        eat("the")

        // "Which city has the most orders?" needs a grouped count and a
        // ranking, not the first order in that city.
        if eat("where do most", "where did most") {
            guard target(), eat("come from"), words.isEmpty,
                  let place = schema.unique(.text, among: ["city","location","addresscity","customercity","country"]) else {
                throw AskProblem.field
            }
            return (.summarize(.count, group: place, descending: true, winner: true), [], false)
        }
        if what, words.contains(where: { ["has", "had", "have"].contains($0.lowercased()) }) {
            let group = try field()
            guard eat("has", "had", "have") else { throw AskProblem.unclear }
            eat("the")
            let descending = eat("most", "highest", "biggest")
            guard descending || eat("fewest", "least", "lowest") else { throw AskProblem.unclear }
            _ = status()
            let metric: Metric
            if target() { metric = .count }
            else {
                let name = try field()
                guard schema.fields[name] == .numeric else { throw AskProblem.field }
                metric = .sum(name)
            }
            try remainder()
            guard words.isEmpty else { throw AskProblem.unclear }
            return (.summarize(metric, group: group, descending: descending, winner: true), conditions, join == "or")
        }

        if eat("distinct", "unique", "different", "all the different", "all distinct", "all unique",
               "how many different", "how many unique", "how many distinct", "count distinct") {
            eat("values of", "values for")
            let name = try field()
            eat("are there", "do we have", "do i have")
            if eat("from", "in", "for") { guard target() else { throw AskProblem.unclear } }
            try remainder()
            guard words.isEmpty else { throw AskProblem.unclear }
            return (.distinct(name), conditions, join == "or")
        }

        let count = eat("how many", "number of", "count of", "count")
        if count && eat("are there", "do we have", "do i have") {
            try remainder()
            guard words.isEmpty else { throw AskProblem.unclear }
            return (.count, conditions, join == "or")
        }
        let aggregate = !count && eat("average", "mean", "avg", "sum", "minimum", "min", "maximum", "max", "total", "how much")
        var metric: Metric?
        var order: (String, Bool)?
        var limit: Int64?
        var ranked = false
        if aggregate {
            // A number may be omitted only when the sample gives one clear choice.
            let op = lastPhrase
            eat("of", "is", "are")
            eat("the", "all")
            _ = status()
            let namedTarget = target()
            if namedTarget {
                eat("worth")
                if schema.fields["value"] == nil { eat("value") }
            }
            let number: String
            if words.isEmpty || ["by", "per", "for", "where", "in", "with"].contains(next) {
                number = try amountField()
            } else {
                number = try field()
            }
            guard schema.fields[number] == .numeric else { throw AskProblem.field }
            switch op {
            case "average", "mean", "avg": metric = .average(number)
            case "min", "minimum": metric = .minimum(number)
            case "max", "maximum": metric = .maximum(number)
            default: metric = .sum(number)
            }
            if eat("of", "for all") { guard target() else { throw AskProblem.unclear } }
        } else {
            let all = eat("all the", "all")
            if !count {
                ranked = eat("top", "bottom")
                let rankDescending = lastPhrase != "bottom"
                if !ranked && eat("latest", "newest", "last", "most recent", "oldest", "earliest") {
                    order = ((try? timeField()) ?? schema.order.field, !["oldest","earliest"].contains(lastPhrase))
                }
                limit = integer()
                if eat("biggest","largest","highest","most expensive","smallest","lowest","cheapest") {
                    guard !ranked, order == nil else { throw AskProblem.unclear }
                    order = (try amountField(), ["biggest","largest","highest","most expensive"].contains(lastPhrase))
                    if limit == nil { limit = 1 }
                }
                if ranked { order = ("", rankDescending) }
            }
            let prefix = status()
            let named = target()
            let implied = (show || count) && ["where", "with", "are", "were", "in", "from", "over", "under"].contains(next)
            let hasSubject = named || prefix || all || implied
            if !count, limit == nil, order != nil, lastPhrase == Self.singular(schema.collection).lowercased() { limit = 1 }
            guard hasSubject, show || what || count || ranked || order != nil || named else { throw AskProblem.unclear }
            if count {
                eat("are there", "do we have", "did we get", "were there", "do i have")
                metric = .count
            }
        }

        if metric == nil, order == nil, eat("with the highest", "with the lowest", "with the biggest", "with the smallest") {
            let highest = ["with the highest", "with the biggest"].contains(lastPhrase)
            let name = try field()
            guard schema.fields[name] == .numeric else { throw AskProblem.field }
            order = (name, highest)
            limit = limit ?? 1
        }
        var group: String?
        if !words.isEmpty && !isModifier { try remainder() }
        if let metric {
            if eat("in each", "for each", "grouped by", "by", "per") { group = try field() }
            if !words.isEmpty { try remainder() }
            guard words.isEmpty else { throw AskProblem.unclear }
            if group == nil && metric == .count { return (.count, conditions, join == "or") }
            return (.summarize(metric, group: group, descending: true, winner: false), conditions, join == "or")
        }
        if eat("sorted by", "ordered by", "sort by", "order by", "by") {
            guard order == nil || ranked else { throw AskProblem.unclear }
            let field = try field()
            var descending = order?.1 ?? false
            if eat("highest first", "descending", "desc", "high to low") { descending = true }
            else if eat("lowest first", "ascending", "asc", "low to high") { descending = false }
            order = (field, descending)
        }
        if ranked && order?.0 == "" { order = (try amountField(), order?.1 ?? true) }
        if eat("limit") {
            guard limit == nil, let number = integer() else { throw AskProblem.limit }
            limit = number
        }
        guard words.isEmpty else { throw AskProblem.unclear }
        let length = limit ?? (ranked ? 5 : 20)
        guard (1...50).contains(length) else { throw AskProblem.limit }
        let sort = order ?? (schema.order.field, true)
        let read: Read = length == 1 ? .first(field: sort.0, descending: sort.1) :
            .find(field: sort.0, descending: sort.1, limit: Int(length))
        return (read, conditions, join == "or")
    }

    private var isModifier: Bool {
        starts("by") || starts("for each") || starts("in each") || starts("per") || starts("grouped by") ||
        starts("sorted by") || starts("order by") || starts("ordered by") || starts("sort by") || starts("limit")
    }

    private mutating func remainder() throws {
        while !words.isEmpty && !isModifier {
            if eat("and", "or") {
                guard !conditions.isEmpty, join == nil || join == lastPhrase,
                      lastPhrase != "or" || join == "or" || conditions.count == 1 else { throw AskProblem.unclear }
                join = lastPhrase
            }
            eat("where", "with", "whose", "that are", "that have", "are", "were", "is")
            let before = conditions.count
            try condition()
            guard conditions.count <= 6, !(join == "or" && conditions.count != before + 1) else { throw AskProblem.unclear }
            if !words.isEmpty && !isModifier && !["and","or","in","from","over","under","above","below","with","where"].contains(next) {
                throw AskProblem.unclear
            }
            if join == "or" && !words.isEmpty && !isModifier && next != "or" { throw AskProblem.unclear }
        }
    }
}
