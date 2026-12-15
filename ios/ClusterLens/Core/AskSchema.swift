import Foundation

// A browse session is new on every Restart. Identical collection names, a
// profile reconnect, the offline demo, and a reopened scan cannot alias it.
enum AskScope: Equatable, Sendable {
    case sample
    case connected(FindPresetContext, scan: UUID)

    var collection: String {
        switch self {
        case .sample: "orders"
        case .connected(let context, _): context.collection
        }
    }
}

// Lives only in the collection browser. Keep bounded field statistics, never
// entire pages. Text hints for speech casing come only from the current page.
struct AskSchema: Sendable {
    enum Kind: String, Sendable {
        case text = "Text", numeric = "Number", boolean = "Yes/no", date = "Date"
        case object = "Object", list = "Array", id = "ObjectId", other = "Other"
    }

    struct Observation: Sendable {
        var kinds = Set<Kind>()
        var seen = 0
        var nulls = 0
        var description: String {
            if kinds.count > 1 { return "Mixed · " + kinds.map(\.rawValue).sorted().joined(separator: " / ") }
            return kinds.first?.rawValue ?? "Only null"
        }
    }

    static let pathLimit = 96
    let scope: AskScope
    let order: BrowseOrder
    var collection: String { scope.collection }
    private(set) var documentCount = 0
    private(set) var truncated = false
    private(set) var observations: [String: Observation] = [:]
    private(set) var fields: [String: Kind] = [:]
    private var samples: [String: Set<String>] = [:]

    init(scope: AskScope, order: BrowseOrder = .byID, documents: [JSONValue] = []) {
        self.order = order
        self.scope = scope
        observe(documents)
    }

    mutating func observe(_ documents: [JSONValue]) {
        samples.removeAll(keepingCapacity: true)
        for document in documents.prefix(CollectionPage.maximumDocuments) {
            documentCount += 1
            var budget = 160
            visit(document, prefix: "", depth: 0, remaining: &budget)
        }
        fields.removeAll(keepingCapacity: true)
        for (path, stats) in observations {
            guard stats.kinds.count == 1, let kind = stats.kinds.first,
                  [.text, .numeric, .boolean, .date].contains(kind) else { continue }
            // A path through an array can have different matching semantics.
            // Do not silently treat a mixed object/array parent as an object.
            var parent = path, usable = true
            while let dot = parent.lastIndex(of: ".") {
                parent = String(parent[..<dot])
                if observations[parent]?.kinds != [.object] { usable = false; break }
            }
            if usable { fields[path] = kind }
        }
    }

    private mutating func visit(_ value: JSONValue, prefix: String, depth: Int, remaining: inout Int) {
        guard case .object(let object) = value else { return }
        guard depth < 4 else { truncated = true; return }
        if object.count > remaining { truncated = true }
        for key in object.keys.prefix(remaining).sorted() {
            guard remaining > 0 else { truncated = true; break }
            remaining -= 1
            let path = prefix.isEmpty ? key : prefix + "." + key
            guard path.utf8.count <= 80, let head = key.utf8.first,
                  Self.validCharacter(head, digits: false), key.utf8.allSatisfy({ Self.validCharacter($0, digits: true) }),
                  let child = object[key], observations[path] != nil || observations.count < Self.pathLimit
            else { truncated = true; continue }
            var info = observations[path, default: Observation()]
            info.seen += 1
            let kind: Kind
            switch child {
            case .null:
                info.nulls += 1
                observations[path] = info
                continue
            case .string(let text):
                kind = .text
                if text.utf8.count <= 80 { samples[path, default: []].insert(text) }
            case .integer, .number: kind = .numeric
            case .bool: kind = .boolean
            case .array: kind = .list
            case .object(let fields):
                switch ResultProjection.typedAtom(fields)?.type {
                case "Int32", "Int64", "Double", "Decimal128": kind = .numeric
                case "Date": kind = .date
                case "ObjectId": kind = .id
                default: kind = fields.keys.contains { $0.hasPrefix("$") } ? .other : .object
                }
            }
            info.kinds.insert(kind)
            observations[path] = info
            if kind == .object { visit(child, prefix: path, depth: depth + 1, remaining: &remaining) }
        }
    }

    private static func validCharacter(_ c: UInt8, digits: Bool) -> Bool {
        (65...90).contains(c) || (97...122).contains(c) || c == 95 || (digits && (48...57).contains(c))
    }

    // ID order is always available for paging. It only conveys approximate
    // creation order when every sampled _id is an actual BSON ObjectId.
    var hasObjectIDs: Bool {
        guard documentCount > 0, let ids = observations["_id"] else { return false }
        return ids.seen == documentCount && ids.nulls == 0 && ids.kinds == [.id]
    }

    // A lone date could be a birthday or a due date. Use the selected date
    // or a recognized creation/update timestamp, never an arbitrary field.
    var chronologyDate: String? {
        let candidate = order == .byID ? BrowseOrder.automatic(in: self) : order
        guard candidate != .byID, fields[candidate.field] == .date else { return nil }
        return candidate.field
    }

    var chronologyField: String? {
        chronologyDate ?? (hasObjectIDs && order == .byID ? "_id" : nil)
    }

    var names: [String] { fields.keys.sorted() }
    var examples: [String] {
        let target = collection.range(of: #"^[a-zA-Z_][a-zA-Z0-9_]*$"#, options: .regularExpression) != nil ? collection : "documents"
        var lines = ["Show 5 \(target)", "How many \(target) are there?"]
        if let group = names.first(where: { fields[$0] == .text && ["status","category","city","region","state","type"].contains($0.lowercased()) }) {
            lines.insert("Which \(group) has the most \(target)?", at: 0)
            let plurals = ["city": "cities", "category": "categories", "status": "statuses",
                           "region": "regions", "state": "states", "type": "types"]
            if let plural = plurals[group.lowercased()], resolve(plural) == nil {
                lines.append("What are the different \(plural)?")
            } else {
                lines.append("List distinct values of \(group)")
            }
        }
        if let number = names.first(where: { fields[$0] == .numeric && $0 != "_id" }) {
            lines.append("Top 5 \(target) by \(number)")
            lines.append("What is the average \(number)?")
        }
        let usable = lines.filter { (try? AskPlan($0, schema: self)) != nil }
        return usable.isEmpty ? ["Show 5 documents", "Count documents"] : usable
    }

    func matches(_ text: String, field: String) -> [String] {
        (samples[field] ?? []).filter { $0.caseInsensitiveCompare(text) == .orderedSame }
    }

    // Match speech forms such as "order total" to orderTotal or order_total.
    // Ambiguous keys must be spelled out using the exact stored name.
    func resolve(_ text: String) -> String? {
        if fields[text] != nil { return text }
        let key = Self.normalized(text)
        let choices = names.filter { Self.normalized($0) == key }
        return choices.count == 1 ? choices[0] : nil
    }

    static func normalized(_ text: String) -> String {
        text.lowercased().filter { ![".", "_", " "].contains($0) }
    }

    func unique(_ kind: Kind, among candidates: Set<String>? = nil) -> String? {
        let choices = names.filter { name in
            fields[name] == kind && name != "_id" && (candidates?.contains(Self.normalized(name)) ?? true)
        }
        return choices.count == 1 ? choices[0] : nil
    }
}
