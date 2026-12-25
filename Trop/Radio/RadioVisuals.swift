//
//  RadioVisuals.swift
//  Trop
//
//  Piezas de la pestaña Radio: los interruptores de secciones y la hoja de ajustes rapidos.
//

import SwiftUI

// MARK: - Secciones una a una

/// Un interruptor por seccion (en los ajustes de Radio): las apagadas no salen.
struct RadioSectionToggles: View {
    @AppStorage(RadioSettings.sectionsOffKey) private var off = ""

    var body: some View {
        ForEach(RadioSectionKind.allCases, id: \.self) { kind in
            Toggle(isOn: Binding(
                get: { !RadioSettings.disabledSections(from: off).contains(kind.name) },
                set: { isOn in
                    var names = RadioSettings.disabledSections(from: off)
                    if isOn { names.remove(kind.name) } else { names.insert(kind.name) }
                    off = names.sorted().joined(separator: ",")
                }
            )) {
                Label(LocalizedStringKey(kind.displayKey), systemImage: kind.icon)
            }
            .padding(.leading, 12)
        }
    }
}

// MARK: - Tu programa: cada seccion, con lo que es y su interruptor

struct RadioProgramList: View {
    @AppStorage(RadioSettings.sectionsKey) private var sections = true
    @AppStorage(RadioSettings.sectionsOffKey) private var sectionsOff = ""
    @AppStorage(RadioSettings.musicOnlyKey) private var musicOnly = false

    private var full: Bool { sections && !musicOnly }

    var body: some View {
        List {
            if !full {
                Section {
                    Text("Sections are off.")
                        .foregroundStyle(.secondary)
                    Button("Turn Sections On") {
                        musicOnly = false
                        sections = true
                    }
                }
            }
            Section {
                ForEach(RadioSectionKind.allCases, id: \.self) { kind in
                    Toggle(isOn: isOn(kind)) {
                        HStack(spacing: 12) {
                            IconTile(symbol: kind.icon, color: SonarPalette.pink, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(LocalizedStringKey(kind.displayKey))
                                Text(LocalizedStringKey(kind.descriptionKey))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(!full)
                }
            }
        }
        .sonarSettingsList()
        .navigationTitle("Your Program")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func isOn(_ kind: RadioSectionKind) -> Binding<Bool> {
        Binding(
            get: { !RadioSettings.disabledSections(from: sectionsOff).contains(kind.name) },
            set: { on in
                var names = RadioSettings.disabledSections(from: sectionsOff)
                if on { names.remove(kind.name) } else { names.insert(kind.name) }
                sectionsOff = names.sorted().joined(separator: ",")
            }
        )
    }
}

struct RadioProgramSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RadioProgramList()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

// MARK: - Ajustes rapidos

struct RadioQuickSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(RadioSettings.sectionsKey) private var sections = true
    @AppStorage(RadioSettings.musicOnlyKey) private var musicOnly = false
    @AppStorage(RadioSettings.memoryKey) private var memory = true
    @AppStorage(RadioSettings.talkEveryKey) private var talkEvery = 2
    @AppStorage(RadioSettings.rhythmKey) private var rhythm = 0
    @AppStorage(RadioSettings.humorKey) private var humor = 1
    @AppStorage(RadioSettings.cityKey) private var city = "Sabadell"

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Music Only", isOn: $musicOnly)
                    Toggle("Sections", isOn: $sections)
                    Picker("Talk", selection: $talkEvery) {
                        ForEach(1...5, id: \.self) { count in
                            Text(count == 1
                                 ? NSLocalizedString("Every song", comment: "")
                                 : String(format: NSLocalizedString("Every %d songs", comment: ""), count))
                                .tag(count)
                        }
                    }
                    Picker("Regularity", selection: $rhythm) {
                        Text("Exact").tag(0)
                        Text("Natural").tag(1)
                        Text("Unpredictable").tag(2)
                    }
                    Picker("Humor", selection: $humor) {
                        Text("Mild").tag(0)
                        Text("Spicy").tag(1)
                        Text("Dark Humor").tag(2)
                    }
                    Toggle("Radio Remembers", isOn: $memory)
                    Picker("City for the Weather", selection: $city) {
                        ForEach(RadioSettings.cities, id: \.name) { place in
                            Text(verbatim: place.name).tag(place.name)
                        }
                    }
                } header: {
                    Text("Quick Settings")
                }

                Section {
                    Text(String(format: NSLocalizedString("Voice requests today: %d", comment: ""), RadioSettings.voiceRequestsToday))
                        .foregroundStyle(.secondary)
                    Text(spendText)
                        .foregroundStyle(.secondary)
                    SettingsNavigationRow("Your Program", icon: "list.bullet") {
                        RadioProgramList()
                    }
                    SettingsNavigationRow("All Radio Settings", icon: "dot.radiowaves.left.and.right") {
                        RadioSettingsView()
                    }
                }
            }
            .sonarSettingsList()
            .navigationTitle("Radio Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var spendText: String {
        let cap = RadioSettings.dailyCap
        let spent = String(format: "%.3f €", RadioSettings.spentToday)
        let limit = cap > 0 ? String(format: "%.2f €", cap) : NSLocalizedString("No limit", comment: "")
        return String(format: NSLocalizedString("Estimated spend today: %@", comment: ""), spent + " / " + limit)
    }
}
