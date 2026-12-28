import SwiftUI

enum ConnectionSetupMode: Equatable {
    case firstConnection
    case additionalConnection
}

struct SetupView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let mode: ConnectionSetupMode
    @State private var name: String
    @State private var connectionString = ""
    @State private var revealsConnectionString = false
    @State private var showsAsk = false
    @State private var isConnecting = false
    @State private var errorMessage: String?

    init(mode: ConnectionSetupMode = .firstConnection) {
        self.mode = mode
        _name = State(initialValue: mode == .firstConnection ? "My Cluster" : "New Cluster")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 16) {
                        AppMark(size: 54)
                        Text(mode == .firstConnection ? "Ask your data\na question." : "Add another\nconnection.")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .tracking(-0.8)
                        Text(mode == .firstConnection
                             ? "Speak or type in English. See the query, then get a plain answer from MongoDB."
                             : "Connect to another cluster and switch between live sessions.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .lineSpacing(3)
                    }

                    if mode == .firstConnection {
                        Button { showsAsk = true } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "waveform").font(.title.weight(.medium)).foregroundStyle(Color.mint)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Try Ask ClusterLens").font(.headline)
                                    Text("18 fictional orders · No login needed").font(.footnote).foregroundStyle(.white.opacity(0.78))
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                            .padding(18).foregroundStyle(.white)
                            .background(Color(red: 0.025, green: 0.22, blue: 0.17), in: RoundedRectangle(cornerRadius: 18))
                        }.buttonStyle(.plain).disabled(isConnecting).accessibilityIdentifier("tryAsk")
                    }

                    SectionCard {
                        VStack(alignment: .leading, spacing: 15) {
                            Label("Direct cluster connection", systemImage: "point.3.connected.trianglepath.dotted")
                                .font(.headline)

                            VStack(alignment: .leading, spacing: 7) {
                                Text("NAME").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                TextField("My cluster", text: $name)
                                    .textFieldStyle(.roundedBorder)
                            }

                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text("MONGODB CONNECTION STRING")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button(revealsConnectionString ? "Hide" : "Show") {
                                        revealsConnectionString.toggle()
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                                Group {
                                    if revealsConnectionString {
                                        TextField("mongodb+srv://user:password@cluster…", text: $connectionString)
                                    } else {
                                        SecureField("mongodb+srv://user:password@cluster…", text: $connectionString)
                                    }
                                }
                                .textFieldStyle(.roundedBorder)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            }

                            if let errorMessage {
                                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Button {
                                Task { await connect() }
                            } label: {
                                HStack {
                                    if isConnecting { ProgressView().tint(.white) }
                                    Text(isConnecting ? "Connecting to MongoDB…" : (KeychainService.sessionOnly ? "Connect for this session" : "Save & connect"))
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(isConnecting || connectionString.isEmpty)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        if KeychainService.sessionOnly {
                            Label("Connections, history and saved queries last until you quit this Mac preview.", systemImage: "clock")
                        } else {
                            Label("Connection strings use the device-bound Keychain.", systemImage: "key.fill")
                            Label("Saved connection metadata is excluded from backups.", systemImage: "externaldrive.badge.xmark")
                        }
                        Label("Atlas must allow your current public IP in Network Access.", systemImage: "network.badge.shield.half.filled")
                        Label("Use a dedicated database user with the minimum permissions you need.", systemImage: "person.badge.shield.checkmark")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                }
                .frame(maxWidth: 580, alignment: .leading)
                .padding(22)
                .frame(maxWidth: .infinity)
            }
            .sheet(isPresented: $showsAsk) { AskView() }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(mode == .additionalConnection ? "Add Connection" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(mode == .firstConnection ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if mode == .additionalConnection {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }

    private func connect() async {
        isConnecting = true
        errorMessage = nil
        defer { isConnecting = false }
        do {
            try await model.connect(name: name, connectionString: connectionString)
            connectionString = ""
            if mode == .additionalConnection { dismiss() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
