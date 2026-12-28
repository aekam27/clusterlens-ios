import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var authError: String?
    @State private var showsConnections = false
    @State private var confirmDisconnectSession = false
    @State private var confirmRemoval = false

    var body: some View {
        NavigationStack {
            Form {
                if let profile = model.profile {
                    Section("Connection") {
                        LabeledContent("Name", value: profile.name)
                        LabeledContent("Cluster") {
                            Text(profile.host)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        LabeledContent("Discovery", value: profile.usesSRV ? "DNS SRV" : "Seed hosts")
                        LabeledContent("Status", value: connectionStatusTitle)
                        Button("Manage \(model.profiles.count) connection\(model.profiles.count == 1 ? "" : "s")") {
                            showsConnections = true
                        }
                    }
                }

                Section {
                    HStack {
                        Label("Write queries", systemImage: model.writesUnlocked ? "lock.open.fill" : "lock.fill")
                        Spacer()
                        StatusPill(
                            title: model.writesUnlocked ? "Unlocked" : "Locked",
                            color: model.writesUnlocked ? .orange : .green
                        )
                    }

                    if model.writesUnlocked {
                        Button("Lock write queries", action: model.lockWrites)
                    } else {
                        Button("Unlock with Face ID / passcode") {
                            Task { await unlockWrites() }
                        }
                    }

                    if let authError {
                        Text(authError).font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("Safety")
                } footer: {
                    Text("Writes relock whenever the app leaves the foreground. Your MongoDB user's roles remain the final permission boundary.")
                }

                Section("Privacy") {
                    if KeychainService.sessionOnly {
                        Label("Connections, history and preferences clear on quit", systemImage: "clock")
                    } else {
                        Label("Connection strings use the device-bound Keychain", systemImage: "key.fill")
                        Label("Connection metadata is excluded from backups", systemImage: "externaldrive.badge.xmark")
                    }
                    Label("No proxy or gateway involved", systemImage: "arrow.left.arrow.right")
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("Client", value: "Native SwiftUI")
                    LabeledContent("Transport", value: "MongoDB wire protocol + TLS")
                }

                Section {
                    if model.activeConnectionStatus.isConnected {
                        Button("Disconnect active session") {
                            confirmDisconnectSession = true
                        }
                    } else if let id = model.activeProfileID {
                        Button("Reconnect active session") {
                            Task { await model.reconnect(id) }
                        }
                    }
                    Button("Remove connection", role: .destructive) {
                        confirmRemoval = true
                    }
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showsConnections) {
                ConnectionManagerView()
                    .environmentObject(model)
            }
            .confirmationDialog("Disconnect this session?", isPresented: $confirmDisconnectSession) {
                Button("Disconnect") {
                    if let id = model.activeProfileID {
                        Task { await model.disconnectSession(id) }
                    }
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("You can reconnect from Settings while this profile is available.")
            }
            .confirmationDialog("Remove this connection?", isPresented: $confirmRemoval) {
                Button("Remove from this device", role: .destructive) {
                    if let id = model.activeProfileID {
                        Task { await model.removeConnection(id) }
                    }
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This removes the connection string, query history and saved queries from this device.")
            }
        }
    }

    private var connectionStatusTitle: String {
        switch model.activeConnectionStatus {
        case .saved: "Disconnected"
        case .connecting: "Connecting"
        case .connected: "Connected"
        case .failed: "Needs attention"
        }
    }

    private func unlockWrites() async {
        authError = nil
        do {
            try await model.unlockWrites()
        } catch {
            authError = error.localizedDescription
        }
    }
}
