//
//  AboutSettingsView.swift
//  Trop
//
//  Created by 686udjie on 26/08/2026.
//

import SwiftUI

struct AboutSettingsView: View {
    @Environment(\.settingsStore) private var settings
    @AppStorage(LogUploadSettings.enabledKey) private var uploadLog = false
    @AppStorage(LogUploadSettings.repoKey) private var logRepo = LogUploadSettings.defaultRepo
    @State private var logToken = RadioSettings.githubLogToken
    @State private var logStatus = LogUploadSettings.status
    @AppStorage(BackupSettings.autoKey) private var autoBackup = true
    @State private var backupStatus = BackupSettings.status
    @State private var backupBusy = false
    @State private var copies: [BackupCopy] = []
    @State private var showCopies = false
    @State private var showRestoreReady = false
    @State private var restoreError: String?

    var body: some View {
        @Bindable var settings = settings

        List {
            Section {
                if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(version)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                NavigationLink {
                    PlaybackReportView()
                } label: {
                    SettingsLabel(title: "Playback Report", icon: "doc.text.magnifyingglass", color: SonarPalette.teal)
                }
                SettingsToggleRow("Detailed Log", icon: "waveform.path.ecg", isOn: $settings.detailedLog)
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("Records screens, network requests, freezes, CPU, memory and battery while you use the app, and sums it up in the report. It uses a little extra battery: turn it off when you don't need it.")
            }

            Section {
                Toggle(isOn: $uploadLog) {
                    SettingsLabel(title: "Upload Log to GitHub", icon: "icloud.and.arrow.up.fill", color: SonarPalette.blue)
                }
                if uploadLog {
                    TextField("Repository (owner/name)", text: $logRepo)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("GitHub Token", text: $logToken)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onChange(of: logToken) {
                            // Solo si cambio de verdad: nunca se borra el guardado por abrir la pantalla.
                            if logToken != RadioSettings.githubLogToken { RadioSettings.githubLogToken = logToken }
                        }
                    Button("Upload Now") {
                        Task {
                            await LogUploader.shared.upload(manual: true)
                            logStatus = LogUploadSettings.status
                        }
                    }
                    if !logStatus.isEmpty {
                        Text(logStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Log upload")
            } footer: {
                Text("Sends the detailed log to a private GitHub repository every 5 minutes, when the app goes to the background and when the radio stops, so past sessions can be reviewed. The token stays on this phone.")
            }

            Section {
                Toggle(isOn: $autoBackup) {
                    SettingsLabel(title: "Automatic Backup", icon: "externaldrive.fill.badge.checkmark", color: SonarPalette.green)
                }
                Button("Back Up Now") {
                    backupBusy = true
                    Task {
                        await BackupService.shared.runIfDue(force: true)
                        backupStatus = BackupSettings.status
                        backupBusy = false
                    }
                }
                .disabled(backupBusy)
                Button("Restore a Copy") {
                    backupBusy = true
                    Task {
                        do {
                            copies = try await BackupService.shared.listCopies()
                            if copies.isEmpty { restoreError = NSLocalizedString("There are no copies in the repository yet.", comment: "") } else { showCopies = true }
                        } catch {
                            restoreError = error.localizedDescription
                        }
                        backupBusy = false
                    }
                }
                .disabled(backupBusy)
                if !backupStatus.isEmpty {
                    Text(backupStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("Once a day, a copy of your history, likes, taste, sleep marks and settings is uploaded to the same private repository and token as the log (turn on the log upload above to enter them). The last 7 copies are kept. API keys and downloaded audio are never included.")
            }

            Section {
                Link(destination: URL(string: "https://github.com/SwiftyMedia/Trop")!) {
                    Text("GitHub")
                }
                Link(destination: URL(string: "https://github.com/maxrave-dev/SimpMusic")!) {
                    Text("SimpMusic (AutoMix)")
                }
                Link(destination: URL(string: "https://github.com/Clash-Projects/LastWave-Native")!) {
                    Text("LastWave (AutoMix and animated artwork)")
                }
            } header: {
                Text("Links")
            } footer: {
                Text("Based on Trop by SwiftyMedia (GPL-3.0).")
            }
        }
        .sonarSettingsList()
        .onAppear {
            // Se lee el token guardado cada vez que se abre la pantalla (no el que habia al crear la vista).
            logToken = RadioSettings.githubLogToken
            logStatus = LogUploadSettings.status
            backupStatus = BackupSettings.status
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .confirmationDialog("Choose a copy", isPresented: $showCopies, titleVisibility: .visible) {
            ForEach(copies) { copy in
                Button(copy.dayText + " · " + copy.sizeText, role: .destructive) {
                    backupBusy = true
                    Task {
                        do {
                            try await BackupService.shared.stageRestore(copy)
                            showRestoreReady = true
                        } catch {
                            restoreError = error.localizedDescription
                        }
                        backupBusy = false
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It replaces your history, taste and settings on this phone with the ones in the copy. It is applied the next time you open the app.")
        }
        .alert("Copy ready", isPresented: $showRestoreReady) {
            Button("OK") {}
        } message: {
            Text("Close Sonar completely (swipe it away in the app switcher) and open it again to finish. Then enter the API keys again.")
        }
        .alert("Backup", isPresented: Binding(get: { restoreError != nil }, set: { if !$0 { restoreError = nil } })) {
            Button("OK") {}
        } message: {
            Text(restoreError ?? "")
        }
    }
}
