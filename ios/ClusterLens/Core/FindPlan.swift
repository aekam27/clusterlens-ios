import Foundation

struct FindPlanRequest: Identifiable {
    let id = UUID()
    let context: FindPresetContext
    let query: FindQuery
}

struct FindPlan: Sendable {
    struct Stage: Equatable, Sendable {
        let name: String
        let index: String?
        let shard: String?
        let depth: Int

        fileprivate enum Role { case collection, index, branch, end, unknown }

        fileprivate var role: Role {
            switch name {
            case "COLLSCAN": return .collection
            case "IXSCAN", "CLUSTERED_IXSCAN", "EXPRESS_IXSCAN", "EXPRESS_CLUSTERED_IXSCAN": return .index
            case "FETCH", "PROJECTION_SIMPLE", "PROJECTION_COVERED", "PROJECTION_DEFAULT",
                 "SORT", "SORT_MERGE", "SORT_KEY_GENERATOR", "OR", "AND_SORTED", "AND_HASH",
                 "SHARD_MERGE", "SHARD_MERGE_SORT", "SHARDING_FILTER", "SUBPLAN",
                 "LIMIT", "SKIP", "RETURN_KEY": return .branch
            case "EOF": return .end
            default: return .unknown
            }
        }
    }

    struct Reading {
        enum Access { case collection, index, mixed, empty, unknown }
        let access: Access
        let indexNames: [String]
        let partial: Bool
        let blockingSort: Bool

        var headline: String {
            if partial && access != .unknown { return "Part of the plan is unclear" }
            switch access {
            case .collection: return "Scans the collection"
            case .index: return indexNames.count > 1 ? "Uses indexes" : "Uses an index"
            case .mixed: return "Combines collection and index scans"
            case .empty: return "Returns without reading records"
            case .unknown: return "Access method unclear"
            }
        }

        var detail: String {
            switch access {
            case .collection: return partial ? "The recognized stages include a collection scan." : "MongoDB checks collection records for matches."
            case .index: return partial ? "The recognized stages include an index read." : "MongoDB follows index entries to locate documents or supply their order."
            case .mixed: return "Some branches check collection records directly. Others use index entries."
            case .empty: return "The winning plan ends before reading collection records."
            case .unknown: return "The winning stages do not identify a supported access method. Open the raw plan for details."
            }
        }
    }

    var reading: Reading {
        let hasCollection = stages.contains { $0.role == .collection }
        let indexes = stages.filter { $0.role == .index }
        let partial = summaryTruncated || unrecognizedStructure || stages.contains { $0.role == .unknown }
        let access: Reading.Access
        switch (hasCollection, !indexes.isEmpty) {
        case (true, true): access = .mixed
        case (true, false): access = .collection
        case (false, true): access = .index
        case (false, false): access = !partial && stages.contains { $0.role == .end } ? .empty : .unknown
        }
        var names: [String] = []
        for index in indexes.compactMap(\.index) where !index.isEmpty && !names.contains(index) {
            names.append(index)
        }
        return Reading(access: access, indexNames: names, partial: partial, blockingSort: stages.contains { $0.name == "SORT" })
    }

    let rawJSON: String
    private(set) var stages: [Stage] = []
    private(set) var summaryTruncated = false
    private var unrecognizedStructure = false

    init(plannerJSON: String) throws {
        rawJSON = plannerJSON // Keep BSON key order, including compound index keys.
        guard case .object(let planner) = try JSONDecoder().decode(JSONValue.self, from: Data(plannerJSON.utf8)) else {
            throw FindQuery.invalid("MongoDB returned an unreadable query plan.")
        }
        collect(planner["winningPlan"], depth: 0, shard: nil)
    }

    private mutating func collect(_ value: JSONValue?, depth: Int, shard: String?) {
        guard case .object(let node) = value else { unrecognizedStructure = true; return }
        guard depth < 32, stages.count < 64 else { summaryTruncated = true; return }
        if let queryPlan = node["queryPlan"] {
            // Slot-based plans also contain internal execution text alongside the logical tree.
            collect(queryPlan, depth: depth, shard: shard)
            return
        }

        var expectsInput = false
        if case .string(let name) = node["stage"] {
            var index: String?
            if case .string(let indexName) = node["indexName"] { index = indexName }
            let stage = Stage(name: name, index: index, shard: shard, depth: depth)
            stages.append(stage)
            expectsInput = stage.role == .branch
        } else {
            unrecognizedStructure = true
        }

        // Follow only plan edges. Filters and rejected candidates can contain
        // arbitrary stage names and must never supply an interpretation.
        var sawInput = false
        for key in ["inputStage", "outerStage", "innerStage", "thenStage", "elseStage"] {
            if let child = node[key] {
                sawInput = true
                collect(child, depth: depth + 1, shard: shard)
            }
        }
        if let value = node["inputStages"] {
            if case .array(let inputs) = value, !inputs.isEmpty {
                sawInput = true
                for input in inputs { collect(input, depth: depth + 1, shard: shard) }
            } else { unrecognizedStructure = true }
        }
        if let value = node["shards"] {
            if case .array(let shards) = value, !shards.isEmpty {
                sawInput = true
                for item in shards {
                    guard case .object(let entry) = item else { unrecognizedStructure = true; continue }
                    var name: String?
                    if case .string(let shardName) = entry["shardName"] { name = shardName }
                    collect(entry["winningPlan"], depth: depth + 1, shard: name)
                }
            } else { unrecognizedStructure = true }
        }
        if expectsInput && !sawInput { unrecognizedStructure = true }
    }
}
