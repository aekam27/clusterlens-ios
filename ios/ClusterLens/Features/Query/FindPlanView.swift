import SwiftUI

struct FindPlanView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let request: FindPlanRequest
    @State private var plan: FindPlan?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("\(request.context.database).\(request.context.collection)")
                        .font(.headline).textSelection(.enabled)
                    Text("MongoDB uses queryPlanner to choose a plan for this find. Execution statistics are off.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if model.isSyntheticUI {
                        Text("Synthetic plan fixture").font(.caption.weight(.semibold))
                    }
                    DisclosureGroup("Find settings") {
                        Text(JSONValue.object(request.query.input).prettyPrinted)
                            .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                            .accessibilityIdentifier("planSettingsJSON")
                    }
                }
                if let plan {
                    Section("Winning plan") {
                        if plan.stages.isEmpty {
                            Text("Open the raw planner JSON to inspect this plan.")
                        }
                        ForEach(Array(plan.stages.enumerated()), id: \.offset) { _, stage in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(stage.name).font(.system(.body, design: .monospaced).weight(.semibold))
                                if let index = stage.index { Text("Index \(index)") }
                                if let shard = stage.shard { Text("Shard \(shard)") }
                            }
                            .padding(.leading, CGFloat(min(stage.depth, 4)) * 12)
                            .accessibilityElement(children: .combine)
                        }
                        if plan.summaryTruncated {
                            Text("The summary shows part of the plan. The raw planner JSON contains the full tree.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    NavigationLink("Raw planner JSON") {
                        ScrollView {
                            Text(verbatim: plan.rawJSON)
                                .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding()
                                .accessibilityIdentifier("rawPlanJSON")
                        }
                        .navigationTitle("Raw planner JSON").navigationBarTitleDisplayMode(.inline)
                    }
                } else if let errorMessage {
                    Section("Couldn’t load query plan") { Text(errorMessage).textSelection(.enabled) }
                } else {
                    ProgressView("Loading query plan…")
                }
            }
            .navigationTitle("Query plan").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            do { plan = try await model.explainFind(request) }
            catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
        .onChange(of: model.activeProfileID) { _, id in if id != request.context.connectionID { dismiss() } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { dismiss() } }
    }
}
