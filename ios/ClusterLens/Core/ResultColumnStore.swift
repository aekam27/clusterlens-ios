import Foundation

// Display preferences contain names only, never documents, filters or connection URIs.
struct ResultColumnPreference: Codable, Equatable {
    let context: FindPresetContext
    let fields: [String]

    func validate() throws {
        try context.validate()
        guard !fields.isEmpty, fields.count <= ResultProjection.maximumColumns,
              Set(fields).count == fields.count else {
            throw FindQuery.invalid("Choose one to eight distinct display columns.")
        }
        for field in fields { try FindQuery.validateField(field) }
        let names = ([context.database, context.collection] + fields).joined().lowercased()
        guard !names.contains("mongodb://"), !names.contains("mongodb+srv://") else {
            throw FindQuery.invalid("Connection strings cannot be saved as display preferences.")
        }
    }
}

// Accessed on AppModel's main actor; isolated URLs/nil support synthetic tests.
final class ResultColumnStore {
    static let maximumCollections = 100
    static let maximumBytes = 1024 * 1024
    private struct Envelope: Codable {
        let schemaVersion: Int
        let preferences: [ResultColumnPreference]
    }
    let fileURL: URL?
    private(set) var preferences: [ResultColumnPreference] = []
    private(set) var writesAllowed = false

    init(fileURL: URL?) { self.fileURL = fileURL }

    func load() throws {
        writesAllowed = false
        guard let fileURL else { writesAllowed = true; return }
        do {
            let handle: FileHandle
            do { handle = try FileHandle(forReadingFrom: fileURL) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                preferences = []; writesAllowed = true; return
            }
            defer { try? handle.close() }
            let data = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data()
            guard data.count <= Self.maximumBytes, let text = String(data: data, encoding: .utf8) else {
                throw FindQuery.invalid("Display-column storage exceeds 1 MiB or is not valid UTF-8.")
            }
            try StrictJSON.validate(text, maximumBytes: Self.maximumBytes)
            let envelope = try JSONDecoder().decode(Envelope.self, from: data)
            guard envelope.schemaVersion == 1 else {
                throw FindQuery.invalid("Display-column storage uses an unsupported version. Its file was preserved.")
            }
            try validateShape(data)
            try validate(envelope.preferences)
            preferences = envelope.preferences
            writesAllowed = true
        } catch {
            throw FindQuery.invalid("Display columns could not be loaded. Existing preferences were preserved. Retry when storage is available; no file was overwritten.")
        }
    }

    func fields(in context: FindPresetContext) -> [String] {
        preferences.first { $0.context == context }?.fields ?? []
    }

    func set(_ fields: [String], in context: FindPresetContext) throws {
        try context.validate()
        var candidate = preferences.filter { $0.context != context }
        // Empty means use automatic page suggestions and forget the override.
        if !fields.isEmpty { candidate.append(ResultColumnPreference(context: context, fields: fields)) }
        try commit(candidate)
    }

    func removeConnection(_ connectionID: UUID) throws {
        guard writesAllowed else { throw FindQuery.invalid("Display-column storage is unavailable; its file was preserved.") }
        guard preferences.contains(where: { $0.context.connectionID == connectionID }) else { return }
        try commit(preferences.filter { $0.context.connectionID != connectionID })
    }

    private func validateShape(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys) == ["schemaVersion", "preferences"], let records = root["preferences"] as? [[String: Any]] else {
            throw FindQuery.invalid("Unsupported display-column storage fields.")
        }
        for record in records {
            guard Set(record.keys) == ["context", "fields"], let context = record["context"] as? [String: Any],
                  Set(context.keys) == ["connectionID", "database", "collection"] else {
                throw FindQuery.invalid("Unsupported display-column preference fields.")
            }
        }
    }

    private func validate(_ candidate: [ResultColumnPreference]) throws {
        guard candidate.count <= Self.maximumCollections else {
            throw FindQuery.invalid("Display preferences are limited to 100 collections. Reset an unused collection before saving another.")
        }
        for (index, preference) in candidate.enumerated() {
            try preference.validate()
            guard !candidate.prefix(index).contains(where: { $0.context == preference.context }) else {
                throw FindQuery.invalid("Duplicate display-column contexts.")
            }
        }
    }

    private func commit(_ candidate: [ResultColumnPreference]) throws {
        guard writesAllowed else { throw FindQuery.invalid("Display-column storage is unavailable. Retry loading it before changing columns; the file was preserved.") }
        try validate(candidate)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Envelope(schemaVersion: 1, preferences: candidate))
        guard data.count <= Self.maximumBytes else { throw FindQuery.invalid("Display-column storage exceeds 1 MiB.") }
        if let fileURL {
            do {
                var directory = fileURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var values = URLResourceValues(); values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
                #if os(iOS)
                try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
                #else
                try data.write(to: fileURL, options: .atomic)
                #endif
            } catch {
                throw FindQuery.invalid("Display columns could not be saved. Your previous selection is unchanged. Check available storage and try again.")
            }
        }
        preferences = candidate
    }
}
