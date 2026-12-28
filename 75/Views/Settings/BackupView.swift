import SwiftUI
import UniformTypeIdentifiers

/// Make a backup, have one made every day, or put one back.
struct BackupView: View {
    @State private var backups = Backups.shared
    @State private var password = ""
    @State private var made: MadeBackup?
    @State private var problem: String?

    @State private var settingUp = false

    private struct MadeBackup: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        PanelForm {
            Section {
                SecureField("Password (optional)", text: $password)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("backup.password")
                Button {
                    Task { await export() }
                } label: {
                    HStack {
                        Text("Make a Backup…")
                        if backups.working { Spacer(); ProgressView() }
                    }
                }
                .disabled(backups.working)
                .accessibilityIdentifier("backup.make")
            } header: {
                Text("Back up now")
            } footer: {
                Text("One file with everything you've logged, your photos and your settings. A password encrypts it. Without one, anyone who has the file can read it. A forgotten password can't be reset. Your Gemini key and sign-ins aren't included.")
            }

            Section {
                if let folder = backups.folderName {
                    LabeledContent("Folder", value: folder)
                    LabeledContent("Last backup", value: backups.lastBackup.map { $0.formatted(.relative(presentation: .named)) } ?? "Not yet")
                    Button("Back Up Now") { Task { await backups.backUpNow() } }
                        .disabled(backups.working)
                    Button("Change Folder or Password…") { settingUp = true }
                    Button("Turn Off", role: .destructive) { backups.stopAutomatic() }
                } else {
                    Button("Set Up Daily Backups…") { settingUp = true }
                        .accessibilityIdentifier("backup.setup")
                }
                if let problem = backups.problem {
                    Text(problem).font(.footnote).foregroundStyle(.orange)
                }
            } header: {
                Text("Every day")
            } footer: {
                Text("Once a day, when you open Steady, it saves an encrypted backup to a folder you choose and keeps the newest five. If the folder syncs, as iCloud Drive does, the encrypted file goes there too. Turning this off leaves the files where they are.")
            }

            Section {
                RestoreButton()
            } header: {
                Text("Restore")
            } footer: {
                Text("This replaces what's in Steady on this phone with what's in the backup.")
            }

            if let problem {
                Section { Text(problem).foregroundStyle(.orange).accessibilityIdentifier("backup.problem") }
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $made) { ActivityView(activityItems: [$0.url]) }
        .sheet(isPresented: $settingUp) { DailyBackupSetup() }
    }

    private func export() async {
        problem = nil
        do {
            made = MadeBackup(url: try await backups.make(password: password))
            password = ""
        } catch {
            problem = "The backup wasn't made: \(error.localizedDescription)"
        }
    }
}

/// Picks a backup, checks it and says to reopen the app. In settings, and at
/// the start of setup for a new phone.
struct RestoreButton: View {
    @State private var importing = false
    @State private var picked: PickedBackup?
    @State private var problem: String?
    @State private var waiting = Backups.restoreIsWaiting

    var body: some View {
        if waiting {
            Label("Your backup is ready. Close Steady from the app switcher and open it again to finish.",
                  systemImage: "arrow.clockwise.circle.fill")
                .accessibilityIdentifier("backup.restart")
        } else {
            Button("Restore from a Backup…") { importing = true }
                .disabled(Backups.shared.working)
                .accessibilityIdentifier("backup.restore")
                .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { open($0) }
                .sheet(item: $picked) { item in RestoreSheet(backup: item) { waiting = true } }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("backup.problem")
            }
        }
    }

    private func open(_ result: Result<URL, Error>) {
        problem = nil
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            picked = PickedBackup(url: url, header: try BackupArchive.header(of: url))
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct PickedBackup: Identifiable {
    let url: URL
    let header: BackupArchive.Header
    var id: URL { url }
}

/// What's about to be put back, and what it replaces.
private struct RestoreSheet: View {
    let backup: PickedBackup
    let onReady: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var backups = Backups.shared
    @State private var password = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    LabeledContent("Made", value: backup.header.createdAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Steady version", value: backup.header.appVersion)
                    if backup.header.isLocked { SecureField("Password", text: $password) }
                } footer: {
                    Text("Everything in Steady on this phone is replaced by this backup, including anything logged since it was made.")
                }
                Section {
                    Button(role: .destructive) { Task { await restore() } } label: {
                        HStack {
                            Text("Replace and Restore")
                            if backups.working { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(backups.working || (backup.header.isLocked && password.isEmpty))
                    if let problem { Text(problem).foregroundStyle(.orange) }
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Restore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .interactiveDismissDisabled(backups.working)
        }
    }

    private func restore() async {
        problem = nil
        do {
            try await backups.prepareRestore(from: backup.url, password: password)
            onReady()
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// A password, then a folder.
private struct DailyBackupSetup: View {
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var again = ""
    @State private var choosing = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    SecureField("Password (8 or more characters)", text: $password).textContentType(.newPassword)
                    SecureField("Password again", text: $again).textContentType(.newPassword)
                } footer: {
                    Text("Daily backups are always encrypted. You'll need this password to restore one on another phone, and it can't be reset, so keep it somewhere safe. This phone remembers it in its Keychain.")
                }
                Section {
                    Button("Choose a Folder…") { choosing = true }
                        .disabled(password.count < 8 || password != again)
                    if let problem { Text(problem).foregroundStyle(.orange) }
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Daily Backups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
                do {
                    try Backups.shared.choose(try result.get(), password: password)
                    Task { await Backups.shared.backUpNow() }
                    dismiss()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }
}
