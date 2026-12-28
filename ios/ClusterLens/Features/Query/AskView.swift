import SwiftUI
import AVFoundation

struct AskView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var voice = AskVoice()
    @FocusState private var editing: Bool
    @State private var question = ""
    @State private var review: AskInterpretation?
    @State private var answer: AskAnswer?
    @State private var issue: String?
    @State private var job: Task<Void, Never>?
    @State private var reviewedText = ""
    @State private var showQuery = false
    @State private var showFields = false
    @State private var selected: InspectedValue?
    @State private var elapsed: Double?
    @State private var revision = UUID()
    @State private var scrollRequest = UUID()

    let session: CollectionBrowseSession?
    let schema: AskSchema
    init() {
        session = nil
        schema = AskSample.schema
    }

    init(session: CollectionBrowseSession, schema: AskSchema) {
        self.session = session
        self.schema = schema
    }
    private var examples: [String] { session == nil ? AskSample.examples : schema.examples }
    private var busy: Bool { voice.busy || job != nil }
    private let ink = Color(red: 0.025, green: 0.20, blue: 0.16)
    private let mint = Color(red: 0.60, green: 0.97, blue: 0.74)

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        composer.id("composer")
                        if let message = voice.message ?? issue {
                            Label(message, systemImage: "info.circle.fill").font(.subheadline)
                                .accessibilityIdentifier("askIssue")
                                .foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                        }
                        if let answer, !voice.busy {
                            AskAnswerView(answer: answer, elapsed: elapsed) { selected = $0 }
                        }
                        if session != nil || issue != nil { fieldsButton }
                        prompts
                        if session == nil && issue == nil { fieldsButton }
                        details
                    }
                    .frame(maxWidth: 640)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: scrollRequest) {
                    reader.scrollTo("composer", anchor: .top)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Ask ClusterLens")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { stop(); dismiss() }.accessibilityIdentifier("askDone")
                }
                if !question.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button { question = ""; scrollRequest = UUID(); editing = true } label: { Image(systemName: "square.and.pencil") }
                            .accessibilityLabel("New question").disabled(busy)
                    }
                }
            }
            .sheet(isPresented: $showFields) {
                AskFieldsView(schema: schema, choose: choose)
            }
            .sheet(item: $selected) { ResultInspector(value: $0) }
        }
        .onChange(of: question) { _, text in
            preview(text)
        }
        .onChange(of: voice.transcript) { _, value in
            if let value { question = value; voice.transcript = nil }
        }
        .onChange(of: phase) { _, next in
            if next == .background { stop(); question = ""; selected = nil }
            if next == .inactive && voice.state != .requesting { voice.cancel() }
        }
        .onChange(of: model.activeProfileID) { _, id in
            if let session, session.connectionID != id { stop(); dismiss() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            if voice.busy { voice.cancel("Recording paused. Tap the microphone to start again.") }
        }
        .onDisappear { if !showFields && selected == nil { stop() } }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 14) {
            if session != nil, let profile = model.profile {
                Text(profile.name).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2).truncationMode(.middle)
            }
            HStack(alignment: .firstTextBaseline) {
                Label(session.map { "\($0.database).\($0.collection)" } ?? "18 sample orders", systemImage: "cylinder.split.1x2")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("askSource")
                Spacer()
                Label("Read only", systemImage: "lock.fill").fixedSize()
            }
            .font(.caption.weight(.semibold)).foregroundStyle(mint)

            HStack(alignment: .center, spacing: 8) {
                if voice.busy {
                    Text(voice.partial.isEmpty ? (voice.state == .requesting ? "Starting…" :
                        voice.state == .finishing ? "Finishing…" : "Listening…") : voice.partial)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Ask a question", text: $question,
                              prompt: Text("What would you like to know?").foregroundColor(.white.opacity(0.65)), axis: .vertical)
                        .focused($editing).lineLimit(2...5)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.sentences)
                        .disabled(job != nil)
                        .accessibilityIdentifier("askInput")
                }
                Button {
                    if voice.busy { voice.finish() }
                    else {
                        editing = false
                        issue = nil
                        Task { await voice.start() }
                    }
                } label: {
                    Image(systemName: voice.busy ? "stop.fill" : "mic.fill")
                        .font(.title3.bold()).frame(width: 48, height: 48)
                        .foregroundStyle(ink).background(voice.busy ? Color.orange : mint, in: Circle())
                }
                .accessibilityLabel(voice.busy ? "Stop listening" : "Speak a question")
                .accessibilityIdentifier("askMic")
                .disabled(job != nil)
            }
            .font(.system(.title2, design: .rounded, weight: .semibold))
            .foregroundStyle(.white)
            .tint(mint)

            if !voice.busy, let review, reviewedText == question {
                Divider().overlay(.white.opacity(0.25))
                if let rephrasing = review.rephrasing {
                    Text("On-device suggestion").font(.caption.weight(.semibold)).foregroundStyle(mint)
                    Text(rephrasing).font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
                }
                Text(review.plan.summary)
                    .font(.subheadline).foregroundStyle(.white.opacity(0.92))
                    .accessibilityIdentifier("askSummary").fixedSize(horizontal: false, vertical: true)
                DisclosureGroup(isExpanded: $showQuery) {
                    Text(verbatim: JSONValue.object(review.plan.input).prettyPrinted)
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("askQuery")
                } label: {
                    Label("MongoDB · \(review.plan.operation.rawValue)", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.system(.caption, design: .monospaced, weight: .semibold)).foregroundStyle(mint)
                }.tint(mint).environment(\.colorScheme, .dark)
            }
            if job != nil {
                HStack {
                    ProgressView().tint(mint)
                    Text(review == nil ? "Reading your question…" : "Reading \(schema.collection)…")
                        .font(.subheadline)
                    Spacer()
                    Button("Cancel") { reset() }.tint(mint)
                }
            } else if !voice.busy && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && answer == nil {
                Button(action: ask) {
                    HStack {
                        Text(review == nil ? "Check question" : "Get answer")
                        Image(systemName: "arrow.right")
                    }.font(.headline).frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(ink).background(mint, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain).accessibilityIdentifier("askSubmit")
            } else if voice.busy || question.isEmpty {
                Text(voice.busy ? "Tap stop when you’re done." : "Type here or tap the mic. You can edit before asking.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.82))
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(LinearGradient(colors: [Color(red: 0.04, green: 0.28, blue: 0.23), ink],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func preview(_ text: String) {
        reset()
        if let plan = try? AskPlan(text, schema: schema) {
            reviewedText = text
            review = AskInterpretation(plan: plan, rephrasing: nil)
        }
    }

    private func choose(_ example: String) {
        editing = false
        // Choosing the same example twice must discard the previous answer too.
        if question == example { preview(example) }
        else { question = example }
        scrollRequest = UUID()
    }

    private var prompts: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(answer == nil ? "Try a question" : "Ask another question")
                .font(.system(.headline, design: .rounded, weight: .bold))
            VStack(spacing: 0) {
                ForEach(Array(examples.enumerated()), id: \.offset) { i, example in
                    if i > 0 { Divider().padding(.leading, 48) }
                    let plan = try? AskPlan(example, schema: schema)
                    Button { choose(example) } label: {
                        HStack(spacing: 13) {
                            Image(systemName: symbol(for: plan?.read)).frame(width: 22)
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(example).font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let plan {
                                    Text(plan.operation.title)
                                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "arrow.up.left").font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 15).padding(.vertical, 11).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(busy).accessibilityIdentifier("askExample\(i)")
                }
            }.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private func symbol(for read: AskPlan.Read?) -> String {
        switch read {
        case .count: "number"
        case .summarize(.average, _, _, _): "function"
        case .summarize: "chart.bar.fill"
        case .first: "medal.fill"
        case .distinct: "square.grid.2x2"
        default: "list.bullet"
        }
    }

    private var fieldsButton: some View {
        Button { editing = false; showFields = true } label: {
            HStack {
                Label("Explore fields", systemImage: "list.bullet.indent")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(schema.documentCount) sampled").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.padding(.horizontal, 5).frame(minHeight: 38).contentShape(Rectangle())
        }.disabled(busy).accessibilityIdentifier("askFields")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(review?.rephrasing != nil ? "Rephrased by Apple’s on-device model" :
                review == nil ? "Questions stay on this device" : "Understood with local rules",
                systemImage: "iphone").font(.footnote.weight(.medium))
            Text(session == nil
                 ? "Fictional orders. No database connection. The mic needs on-device English speech."
                 : "Get answer queries this collection beyond the sample. Only the approved read goes to your cluster. Ask leaves questions and answers out of History.")
                .font(.footnote)
        }.foregroundStyle(.secondary).padding(.horizontal, 4)
    }

    private func ask() {
        guard !busy else { return }
        editing = false
        issue = nil
        voice.message = nil
        showQuery = false
        let text = question, token = revision, approved = reviewedText == question ? review : nil
        job = Task { @MainActor in
            defer { if token == revision { job = nil } }
            do {
                guard let approved else {
                    let proposal = try await AskInterpretation.prepare(text, schema: schema)
                    try Task.checkCancellation()
                    if token == revision && question == text { reviewedText = text; review = proposal }
                    return // A new proposal ALWAYS requires a separate explicit tap.
                }
                let result: JSONValue
                if let session {
                    let live = try await model.runAskedRead(approved.plan, session: session)
                    try Task.checkCancellation()
                    guard token == revision else { return }
                    elapsed = live.elapsedMS
                    result = live.result
                } else { result = try AskSample.run(approved.plan) }
                try Task.checkCancellation()
                if token == revision && question == text { answer = AskAnswer(plan: approved.plan, result: result) }
            } catch is CancellationError {
            } catch {
                if token == revision { issue = error.localizedDescription }
            }
        }
    }

    private func reset() {
        revision = UUID()
        job?.cancel(); job = nil
        review = nil; reviewedText = ""; answer = nil; elapsed = nil
        issue = nil; showQuery = false; voice.message = nil
    }

    private func stop() {
        voice.cancel()
        reset()
    }
}

private struct AskAnswerView: View {
    let answer: AskAnswer
    let elapsed: Double?
    let inspect: (InspectedValue) -> Void
    private var accent: Color { Color(red: 0.04, green: 0.58, blue: 0.37) }

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Answer", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text(elapsed.map { "MongoDB · \($0.formatted(.number.precision(.fractionLength(1)))) ms" } ?? "Sample data")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                Text(answer.headline)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("askAnswer")
                switch answer.plan.read {
                case .summarize(_, let group, _, _):
                    if group != nil { bars }
                case .distinct:
                    let values = answer.records
                    Text(values.prefix(40).map(AskAnswer.label).joined(separator: "  ·  "))
                        .font(.body.weight(.medium))
                    if values.count > 40 {
                        Text("Showing 40 of \(values.count) values.").font(.caption).foregroundStyle(.secondary)
                    }
                case .count: EmptyView()
                case .find, .first: records
                }
                Button {
                    inspect(InspectedValue(title: "Read result", value: answer.result))
                } label: {
                    Label("Inspect result", systemImage: "doc.text.magnifyingglass")
                        .font(.footnote.weight(.semibold))
                }.accessibilityIdentifier("inspectAskResult")
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var records: some View {
        let rows = answer.records
        let columns = ResultProjection.initialColumns(from: ResultProjection.suggestions(in: rows))
        return ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
            Button {
                inspect(InspectedValue(title: "Document \(index + 1)", value: row))
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(columns.prefix(4), id: \.self) { name in
                            HStack(alignment: .firstTextBaseline) {
                                Text(name).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(ResultCell(ResultProjection.value(at: name, in: row)).text)
                                    .font(.subheadline.weight(.medium)).lineLimit(2)
                            }
                        }
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }.padding(12).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
        }
    }

    private var bars: some View {
        let groups = answer.groups
        let numbers = groups.compactMap { Double($0.1) }
        let maximum = numbers.max() ?? 0
        let canPlot = maximum > 0 && numbers.count == groups.count && numbers.allSatisfy { $0.isFinite && $0 >= 0 }
        return VStack(spacing: 12) {
            ForEach(Array(groups.enumerated()), id: \.offset) { i, pair in
                VStack(spacing: 6) {
                    HStack {
                        Text(pair.0).font(.subheadline.weight(i == 0 ? .bold : .medium))
                        Spacer()
                        Text(AskAnswer.rounded(pair.1)).font(.subheadline.bold().monospacedDigit())
                    }
                    if canPlot {
                        GeometryReader { proxy in
                            Capsule().fill(accent.opacity(0.09))
                            Capsule().fill(accent.opacity(i == 0 ? 1 : 0.53))
                                .frame(width: proxy.size.width * CGFloat(numbers[i] / maximum))
                        }.frame(height: 7)
                    }
                }.accessibilityElement(children: .combine)
            }
            if groups.contains(where: { AskAnswer.rounded($0.1) != $0.1 }) {
                Text("Values rounded for display. Inspect the result for exact values.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if groups.count == AskPlan.groupLimit {
                Text("Showing up to \(AskPlan.groupLimit) groups. More groups or ties may exist.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct AskFieldsView: View {
    @Environment(\.dismiss) private var dismiss
    let schema: AskSchema
    let choose: (String) -> Void
    @State private var expanded: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("These fields come from \(schema.documentCount) documents you’ve seen in \(schema.collection). A field can be missing or have different types in other documents.")
                    if schema.truncated {
                        Label("Some paths were skipped because of their name, depth or the field limit.",
                              systemImage: "info.circle").foregroundStyle(.secondary)
                    }
                }.font(.footnote)
                if !schema.names.isEmpty {
                    Section("Tap a field to start a question") {
                        ForEach(schema.names, id: \.self) { name in
                            Button {
                                expanded = expanded == name ? nil : name
                            } label: {
                                HStack {
                                    row(name)
                                    Spacer()
                                    Image(systemName: expanded == name ? "chevron.up" : "chevron.down")
                                        .font(.caption.bold()).foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("askField_\(name)")
                            if expanded == name {
                                let suggestions = questions(for: name)
                                if suggestions.isEmpty {
                                    Text("Use Browse to inspect this field.").font(.footnote)
                                }
                                ForEach(suggestions, id: \.self) { example in
                                    Button(example) { choose(example); dismiss() }.accessibilityIdentifier("suggest_\(example)")
                                }
                            }
                        }
                    }
                }
                let other = schema.observations.keys.sorted().filter { schema.fields[$0] == nil }
                if !other.isEmpty {
                    Section {
                        ForEach(other, id: \.self) { name in row(name) }
                    } header: {
                        Text("Inspect in Browse")
                    } footer: {
                        Text("Ask skips mixed types, arrays, objects and other unsupported values. Use a simple nested field when available.")
                    }
                }
            }
            .navigationTitle("Fields in \(schema.collection)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("fieldsDone") } }
        }
    }

    private func questions(for name: String) -> [String] {
        var options = ["Count documents by \(name)", "List distinct values of \(name)", "Show 5 documents sorted by \(name)"]
        if schema.fields[name] == .numeric { options.insert("Average \(name)", at: 0) }
        return options.filter { (try? AskPlan($0, schema: schema)) != nil }
    }

    @ViewBuilder private func row(_ name: String) -> some View {
        if let stats = schema.observations[name] {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(.body, design: .monospaced)).foregroundStyle(.primary)
                Text(stats.description + " · Seen in \(stats.seen) of \(schema.documentCount)" +
                     (stats.nulls > 0 ? " · \(stats.nulls) null" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical, 4)
        }
    }
}
