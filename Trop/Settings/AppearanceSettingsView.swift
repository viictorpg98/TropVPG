//
//  AppearanceSettingsView.swift
//  Trop
//
//  Created by 686udjie on 20/08/2026.
//

import SwiftUI

struct AppearanceSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 6)

    var body: some View {
        @Bindable var settings = settings

        List {
            Section {
                SettingsPickerRow("Theme Mode", icon: "sun.max", selection: $settings.themeMode)
            } header: {
                Text("Theme")
            } footer: {
                Text("Choose how the app follows your device appearance.")
            }

            Section {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(AccentPreset.all) { preset in
                        Button {
                            applyAppIcon(for: preset)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 34, height: 34)
                                if settings.accentName == preset.name {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.name)
                    }
                }
                .padding(.vertical, 4)

                SettingsToggleRow("Neutral Accent", icon: "circle.lefthalf.filled", isOn: $settings.neutralAccent)
            } header: {
                Text("Accent Color")
            } footer: {
                Text("Applies to buttons, highlights, and selected items. The neutral accent uses no color: white in the dark theme and black in the light theme.")
            }

            Section {
                SettingsPickerRow("Lyrics Alignment", icon: settings.lyricsAlignment.iconName, selection: $settings.lyricsAlignment)
                Stepper(value: $settings.lyricsFontSize, in: 20...44, step: 2) {
                    HStack {
                        SettingsLabel(title: "Lyrics Font Size", icon: "textformat.size")
                        Spacer(minLength: 8)
                        Text("\(Int(settings.lyricsFontSize))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                SettingsToggleRow("Keep Screen On", icon: "sun.max", isOn: $settings.lyricsKeepScreenOn)
                SettingsToggleRow("Time Words on Device", icon: "waveform", isOn: $settings.lyricsAlignOnDevice)
            } header: {
                Text("Lyrics")
            } footer: {
                Text("When no source has word-by-word timing, the iPhone listens to the song and works it out. The audio stays on the phone; iOS downloads a speech model once per language.")
            }
        }
        .sonarSettingsList()
        .id(settings.accentName)
        .tint(settings.accentColor)
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
    }

    /// Applies the selected accent and selects its bundled alternate app icon.
    private func applyAppIcon(for preset: AccentPreset) {
        settings.accentName = preset.name

        guard UIApplication.shared.supportsAlternateIcons else { return }
        let target = preset.alternateIconName
        guard UIApplication.shared.alternateIconName != target else { return }

        UIApplication.shared.setAlternateIconName(target) { error in
            if let error {
                Log.settings.error("Failed to set alternate icon '\(target ?? "nil")': \(error)")
            }
        }
    }
}
