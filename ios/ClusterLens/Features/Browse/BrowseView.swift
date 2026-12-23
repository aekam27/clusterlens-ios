import SwiftUI
import UIKit

struct BrowseView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showsConnections = false
    @State private var showsSample = false

    var body: some View {
        NavigationStack {
            List {
                if let profile = model.profile {
                    Section {
                        Button {
                            showsConnections = true
                        } label: {
                            HStack(spacing: 12) {
                                AppMark(size: 42)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(profile.name).font(.headline)
                                        if model.profiles.count > 1 {
                                            Text("\(model.profiles.count)")
                                                .font(.caption2.bold())
                                                .foregroundStyle(.tint)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.accentColor.opacity(0.1), in: Capsule())
                                        }
                                    }
                                    Text(profile.host)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                connectionStatus
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 3)
                    }
                }

                if let error = model.globalError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                if !model.isSyntheticUI {
                    Button { showsSample = true } label: {
                        Label("Try Ask with sample orders", systemImage: "waveform")
                    }.accessibilityIdentifier("tryAsk")
                }

                Section("Databases") {
                    if case .connecting = model.activeConnectionStatus, model.databases.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView("Connecting…")
                            Spacer()
                        }
                        .padding(.vertical, 20)
                    } else if !model.activeConnectionStatus.isConnected {
                        Button {
                            if let id = model.activeProfileID {
                                Task { await model.reconnect(id) }
                            }
                        } label: {
                            Label("Reconnect", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.vertical, 10)
                    } else if model.databases.isEmpty {
                        ContentUnavailableView(
                            "No databases",
                            systemImage: "cylinder",
                            description: Text("This MongoDB user may not have access to any databases.")
                        )
                    } else {
                        ForEach(model.databases) { database in
                            NavigationLink {
                                CollectionListView(database: database.name)
                            } label: {
                                Label(database.name, systemImage: "cylinder")
                                    .font(.body.weight(.medium))
                                    .padding(.vertical, 5)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Browse")
            .refreshable { await model.refreshDatabases() }
            .sheet(isPresented: $showsSample) { AskView() }
            .sheet(isPresented: $showsConnections) {
                ConnectionManagerView()
                    .environmentObject(model)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showsConnections = true } label: {
                        Image(systemName: "server.rack")
                    }
                    .accessibilityLabel("Manage connections")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await model.refreshDatabases() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var connectionStatus: some View {
        switch model.activeConnectionStatus {
        case .saved:
            StatusPill(title: "Saved", color: .secondary)
        case .connecting:
            ProgressView().controlSize(.small)
        case .connected:
            StatusPill(title: "Connected", color: .green)
        case .failed:
            StatusPill(title: "Offline", color: .orange)
        }
    }
}

private struct CollectionListView: View {
    @EnvironmentObject private var model: AppModel
    let database: String
    @State private var collections: [CollectionInfo] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading {
                HStack {
                    Spacer()
                    ProgressView("Loading collections…")
                    Spacer()
                }
                .padding(.vertical, 24)
            } else if let errorMessage {
                ContentUnavailableView(
                    "Couldn’t load collections",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage)
                )
            } else if collections.isEmpty {
                ContentUnavailableView("No collections", systemImage: "tray")
            } else {
                Section("\(collections.count) collections") {
                    ForEach(collections) { collection in
                        NavigationLink {
                            if collection.type == "collection" {
                                CollectionBrowserView(database: database, collection: collection.name)
                            } else {
                                QueryWorkbenchView(database: database, collection: collection.name)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: collection.type == "view" ? "rectangle.stack" : "tablecells")
                                    .foregroundStyle(.tint)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(collection.name).font(.body.weight(.medium))
                                    Text(collection.type.capitalized)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .navigationTitle(database)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            NavigationLink("Manage") { CollectionActionsView(database: database, collections: collections) }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            collections = try await model.fetchCollections(database: database)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}


// List creates document rows on demand. A page replaces the previous page; we
// never append an entire collection to SwiftUI state.
private struct CollectionBrowserView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    let database: String
    let collection: String
    @State private var session: CollectionBrowseSession?
    @State private var window = CollectionPageWindow()
    @State private var pageTask: Task<Void, Never>?
    @State private var isLoading = false
    @State private var didStart = false
    @State private var showsAsk = false
    @State private var askSchema: AskSchema?
    @State private var preferredOrder: BrowseOrder?
    @State private var order: BrowseOrder = .byID
    @State private var orderMessage: String?
    @State private var choosingOrder = false
    @State private var inspectedValue: InspectedValue?
    @State private var message: String?

    var body: some View {
        List {
            Section {
                if !model.isSyntheticUI, window.page != nil, askSchema != nil {
                    Button { showsAsk = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "waveform").font(.title3.weight(.bold))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Ask ClusterLens").font(.headline)
                                Text("Speak or type a question · Read only").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.contentShape(Rectangle())
                    }.buttonStyle(.borderless).accessibilityIdentifier("askCollection")
                }
                orderControl
                if let orderMessage {
                    Text(orderMessage).font(.caption).foregroundStyle(.secondary)
                }
                Text(orderDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Restart") { restart() }
                        .disabled(isLoading)
                    Spacer()
                    if isLoading {
                        ProgressView()
                        Button("Cancel") { stop(message: "Read cancelled. Restart to browse again.") }
                    } else if window.page?.hasMore == true, let session {
                        Button("Next page") { load(session, start: false) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if isLoading {
                    Text("An active network call must finish or time out before another page can load.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }

            if let page = window.page, let session {
                Section("Page \(window.pageNumber) · \(page.documents.count) \(page.documents.count == 1 ? "document" : "documents") · \(window.documentsSeen) seen") {
                    CollectionResultsView(documents: page.documents, context: FindPresetContext(connectionID: session.connectionID, database: database, collection: collection), inspectValue: { inspectedValue = $0 })
                    if page.documents.isEmpty { Text("No documents found.").foregroundStyle(.secondary) }
                    if !page.hasMore && !page.documents.isEmpty {
                        Text("End of this cursor.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .sheet(isPresented: $showsAsk) {
            if let session, let askSchema, askSchema.scope == session.askScope {
                AskView(session: session, schema: askSchema)
            } else {
                ContentUnavailableView("Open the collection again", systemImage: "arrow.clockwise")
            }
        }
        .sheet(item: $inspectedValue) { ResultInspector(value: $0) }
        .navigationTitle(collection)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            NavigationLink("Filter & export") { FindWorkspaceView(database: database, collection: collection) }
                .disabled(isLoading)
            NavigationLink("Query") { QueryWorkbenchView(database: database, collection: collection) }
                .disabled(isLoading)
        }
        .task {
            if !didStart {
                didStart = true
                if let context {
                    do { preferredOrder = try model.selectedOrder(in: context) }
                    catch { orderMessage = "Couldn’t load your saved sort. Using automatic order." }
                }
                restart()
            }
        }
        .onDisappear { stop(message: "Browsing paused. Restart to open a new cursor.") }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || (phase == .inactive && !showsAsk) { stop(message: "Browsing paused. Restart to open a new cursor.") }
        }
    }

    private var context: FindPresetContext? {
        model.activeProfileID.map { FindPresetContext(connectionID: $0, database: database, collection: collection) }
    }

    private var orderTitle: String {
        if order == .byID { return "ID order · _id descending" }
        if askSchema?.fields[order.field] != .date { return "Descending · \(order.field)" }
        return "Newest first · \(order.field)"
    }

    private var orderDetail: String {
        if order == .byID {
            if askSchema?.hasObjectIDs == true {
                return "20 per page. ObjectIds give an approximate creation order. Updates can be newer."
            }
            return "20 per page. ID order doesn’t tell us which records are newest."
        }
        return "20 per page. Descending _id breaks ties. Live results can change."
    }

    private var dateFields: [String] {
        var names = askSchema?.names.filter { askSchema?.fields[$0] == .date && $0 != "_id" } ?? []
        if order != .byID && !names.contains(order.field) { names.append(order.field) }
        return names
    }

    @ViewBuilder private var orderControl: some View {
        if dateFields.isEmpty && preferredOrder == nil {
            Label(orderTitle, systemImage: "arrow.down").font(.subheadline.weight(.semibold))
        } else {
            Button { choosingOrder.toggle() } label: {
                HStack {
                    Label(orderTitle, systemImage: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: choosingOrder ? "chevron.up" : "chevron.down").font(.caption.bold())
                }.contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(isLoading)
            .accessibilityIdentifier("browseOrder")
            .accessibilityHint("Choose a date field, descending ID order, or automatic detection.")
            if choosingOrder {
                Text("Choose a date for this collection. This starts a new scan and remembers your choice.")
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    choosingOrder = false
                    chooseOrder(nil)
                } label: {
                    Label("Automatic · updatedAt, createdAt, then _id", systemImage: preferredOrder == nil ? "checkmark.circle.fill" : "circle")
                }.buttonStyle(.borderless)
                .disabled(isLoading)
                .accessibilityIdentifier("orderAutomatic")
                ForEach(["_id"] + dateFields, id: \.self) { path in
                    Button {
                        choosingOrder = false
                        chooseOrder(path)
                    } label: {
                        Label(path, systemImage: preferredOrder?.field == path ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.borderless)
                    .disabled(isLoading)
                    .accessibilityIdentifier("orderBy_\(path)")
                }
            }
        }
    }

    private func chooseOrder(_ field: String?) {
        guard !isLoading, let context, field != preferredOrder?.field else { return }
        if let field, field != "_id", askSchema?.fields[field] != .date { return }
        do {
            let selected = try field.map(BrowseOrder.init(field:))
            preferredOrder = selected
            orderMessage = nil
            try model.rememberOrder(selected, in: context)
        } catch { orderMessage = "This choice couldn’t be remembered. The previous saved order is unchanged." }
        restart()
    }

    private func restart(using detected: BrowseOrder? = nil) {
        guard !isLoading else { return }
        stop(message: nil)
        order = preferredOrder ?? detected ?? .byID
        choosingOrder = false
        do {
            let newSession = try model.prepareBrowsing(database: database, collection: collection, order: order)
            session = newSession
            askSchema = AskSchema(scope: newSession.askScope, order: order)
            window.begin(newSession.id)
            load(newSession, start: true, detectDate: preferredOrder == nil && detected == nil)
        } catch {
            message = error.localizedDescription
        }
    }

    private func load(_ request: CollectionBrowseSession, start: Bool, detectDate: Bool = false) {
        guard !isLoading else { return }
        isLoading = true
        message = nil
        window.releasePage()
        pageTask = Task {
            var retryOrder: BrowseOrder?
            defer {
                isLoading = false
                pageTask = nil
                if let retryOrder, session?.id == request.id, !Task.isCancelled {
                    restart(using: retryOrder)
                }
            }
            do {
                let page = try await model.loadBrowsePage(request, start: start)
                try Task.checkCancellation()
                guard session?.id == request.id else {
                    await model.closeBrowsing(request)
                    return
                }
                // Never display or merge the probe page when a date sort is
                // available. The replacement opens a fresh cursor and sample.
                if detectDate {
                    let probe = AskSchema(scope: request.askScope, documents: page.documents)
                    let dateOrder = BrowseOrder.automatic(in: probe)
                    if dateOrder != .byID {
                        retryOrder = dateOrder
                        return
                    }
                }
                if try window.accept(page, sessionID: request.id), askSchema?.scope == request.askScope {
                    askSchema?.observe(page.documents)
                    if order != .byID, askSchema?.fields[order.field] != .date {
                        orderMessage = "The date field is missing or has different types in this sample. Check the sort above."
                    }
                }
            } catch {
                await model.closeBrowsing(request)
                if session?.id == request.id {
                    // A server may be unable to sort a large collection without
                    // an index. Fall back once, without hiding an explicit choice.
                    if start, preferredOrder == nil, request.order != .byID,
                       !Task.isCancelled, !(error is CancellationError) {
                        orderMessage = "Couldn’t sort by \(request.order.field). Using descending _id for this scan."
                        retryOrder = .byID
                        return
                    }
                    session = nil
                    askSchema = nil
                    window.close()
                    message = error is CancellationError
                        ? "Read cancelled. Restart to browse again."
                        : "\(error.localizedDescription) Restart browsing or use Query with a filter/projection."
                }
            }
        }
    }

    private func stop(message: String?) {
        pageTask?.cancel()
        if let session { Task { await model.closeBrowsing(session) } }
        session = nil
        askSchema = nil
        window.close()
        self.message = message
    }
}
