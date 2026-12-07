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
                NavigationLink("Playback Report") {
                    PlaybackReportView()
                }
                SettingsToggleRow("Detailed Log", icon: "waveform.path.ecg", isOn: $settings.detailedLog)
            } footer: {
                Text("Records screens, network requests, freezes, CPU, memory and battery while you use the app, and sums it up in the report. It uses a little extra battery: turn it off when you don't need it.")
            }

            Section {
                Toggle("Upload Log to GitHub", isOn: $uploadLog)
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
            } footer: {
                Text("Sends the detailed log to a private GitHub repository every 5 minutes, when the app goes to the background and when the radio stops, so past sessions can be reviewed. The token stays on this phone.")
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
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
    }
}
