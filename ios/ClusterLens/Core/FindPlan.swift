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
    }

    let rawJSON: String
    private(set) var stages: [Stage] = []
    private(set) var summaryTruncated = false

    init(plannerJSON: String) throws {
        rawJSON = plannerJSON // Keep BSON key order, including compound index keys.
        guard case .object(let planner) = try JSONDecoder().decode(JSONValue.self, from: Data(plannerJSON.utf8)) else {
            throw FindQuery.invalid("MongoDB returned an unreadable query plan.")
        }
        collect(planner["winningPlan"], depth: 0, shard: nil)
    }

    private mutating func collect(_ value: JSONValue?, depth: Int, shard: String?) {
        guard case .object(let node) = value else { return }
        guard depth < 32, stages.count < 64 else { summaryTruncated = true; return }
        if let queryPlan = node["queryPlan"] {
            // Slot-based plans also contain internal execution text alongside the logical tree.
            collect(queryPlan, depth: depth, shard: shard)
            return
        }

        if case .string(let name) = node["stage"] {
            var index: String?
            if case .string(let indexName) = node["indexName"] { index = indexName }
            stages.append(Stage(name: name, index: index, shard: shard, depth: depth))
        }

        // Follow plan edges only. Filters, rejected candidates, and index bounds
        // can contain fields with the same names as actual winning stages.
        for key in ["inputStage", "outerStage", "innerStage", "thenStage", "elseStage"] {
            collect(node[key], depth: depth + 1, shard: shard)
        }
        if case .array(let inputs) = node["inputStages"] {
            for input in inputs { collect(input, depth: depth + 1, shard: shard) }
        }
        if case .array(let shards) = node["shards"] {
            for case .object(let entry) in shards {
                var name: String?
                if case .string(let shardName) = entry["shardName"] { name = shardName }
                collect(entry["winningPlan"], depth: depth + 1, shard: name)
            }
        }
    }
}
