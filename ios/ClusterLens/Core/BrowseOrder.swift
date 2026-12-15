import Foundation

/// Server cursor order for unfiltered Browse. Saved filters keep their own sort.
struct BrowseOrder: Equatable, Sendable {
    let field: String
    static let byID = BrowseOrder()

    private init() { field = "_id" }

    init(field: String) throws {
        guard field.utf8.count <= 80,
              field.range(of: #"^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$"#,
                          options: .regularExpression) != nil, !field.contains(where: \.isWhitespace) else {
            throw FindQuery.invalid("Choose a date field or _id.")
        }
        self.field = field
    }

    // Choose only conventional document timestamps. A delivery date, birthday,
    // nested child date, or ambiguous casing does not establish document age.
    static func automatic(in schema: AskSchema) -> BrowseOrder {
        for candidate in ["updatedat", "createdat"] {
            let matches = schema.observations.keys.filter {
                !$0.contains(".") && AskSchema.normalized($0) == candidate
            }
            guard matches.count <= 1 else { return .byID }
            if let name = matches.first, schema.fields[name] == .date,
               let order = try? BrowseOrder(field: name) { return order }
        }
        return .byID
    }

    /// An unordered dictionary would risk making _id the primary sort key.
    /// The driver parses this ordered JSON directly into BSON.
    func queryText() throws -> String {
        let key = String(decoding: try JSONEncoder().encode(field), as: UTF8.self)
        let sort = field == "_id" ? #""_id":-1"# : #"\#(key):-1,"_id":-1"#
        return #"{"filter":{},"projection":{},"sort":{\#(sort)}}"#
    }
}

// Keep the protected preference file separate from result columns and saved
// filters. Only one path, never any field values, is stored for this context.
final class BrowseOrderStore {
    private let storage: ResultColumnStore

    init(fileURL: URL?) {
        storage = ResultColumnStore(fileURL: fileURL)
    }

    private func prepare() throws {
        if !storage.writesAllowed { try storage.load() }
    }

    func order(in context: FindPresetContext) throws -> BrowseOrder? {
        try prepare()
        let fields = storage.fields(in: context)
        guard fields.count <= 1 else { throw FindQuery.invalid("Invalid stored date field.") }
        return try fields.first.map(BrowseOrder.init(field:))
    }

    func save(_ order: BrowseOrder?, in context: FindPresetContext) throws {
        try prepare()
        try storage.set(order.map { [$0.field] } ?? [], in: context)
    }

    func removeConnection(_ id: UUID) throws {
        try prepare()
        try storage.removeConnection(id)
    }
}
