//
//  SettingsView.swift
//  Trop
//
//  Created by 686udjie on 16/07/2026.
//

import SwiftUI

struct SettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Bindable private var accountState = AccountSheetState.shared
    @State private var playsThisYear: Int?

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var body: some View {
        List {
            Section {
                hero
            }
            .listRowBackground(
                LinearGradient(
                    colors: [SonarPalette.purple, SonarPalette.pink],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )

            Section {
                SettingsNavigationRow("Playback", icon: "play.fill", value: settings.audioQuality.displayName, color: SonarPalette.green) {
                    PlayerSettingsView()
                }
                SettingsNavigationRow("Radio", icon: "dot.radiowaves.left.and.right", color: SonarPalette.pink) {
                    RadioSettingsView()
                }
                SettingsNavigationRow("Appearance", icon: "paintpalette.fill", value: settings.themeMode.displayName, color: SonarPalette.purple) {
                    AppearanceSettingsView()
                }
            }

            Section {
                SettingsNavigationRow("Downloads", icon: "arrow.down.circle.fill", value: settings.downloadQuality.displayName, color: SonarPalette.blue) {
                    DownloadSettingsView()
                }
                SettingsNavigationRow("Privacy & Content", icon: "lock.fill", value: settings.saveHistory ? "History on" : "History off", color: SonarPalette.amber) {
                    ContentSettingsView()
                }
            }

            Section {
                SettingsNavigationRow("About, Backup and Logs", icon: "wrench.and.screwdriver.fill", value: version, color: SonarPalette.slate) {
                    AboutSettingsView()
                }
            } header: {
                Text("Advanced and diagnostics")
            } footer: {
                Text("The version, the playback report, the log upload to GitHub and the automatic backup.")
            }
        }
        .sonarSettingsList()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .loginSheet(state: accountState)
        .diagScreen("Ajustes")
        .task {
            await accountState.restoreSession()
            await accountState.fetchAccountInfo()
        }
        .task {
            let start = Calendar.current.date(from: Calendar.current.dateComponents([.year], from: Date())) ?? Date()
            playsThisYear = try? await DatabaseService.shared.eventCount(since: start)
        }
    }

    /// La tarjeta de color de arriba: el logo, la cuenta (o "Invitado"), cuanto has escuchado este año y el boton de entrar o salir.
    private var hero: some View {
        HStack(spacing: 14) {
            SonarLogoMark(size: 28)
                .frame(width: 48, height: 48)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("Sonar")
                    .font(.title2.weight(.heavy))
                Text(accountState.isLoggedIn ? accountState.accountName : "Guest")
                    .font(.subheadline)
                    .opacity(0.9)
                    .lineLimit(1)
                if let playsThisYear, playsThisYear > 0 {
                    Text(String(format: NSLocalizedString("%d plays this year", comment: ""), playsThisYear))
                        .font(.footnote.weight(.semibold))
                        .opacity(0.85)
                }
            }

            Spacer(minLength: 8)

            Button {
                if accountState.isLoggedIn { accountState.signOut() } else { accountState.isLoginSheetPresented = true }
            } label: {
                Text(LocalizedStringKey(accountState.isLoggedIn ? "Logout" : "Login"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(SonarPalette.purple)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 10)
    }
}
