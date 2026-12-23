//
//  SleepMarksView.swift
//  Trop
//
//  Musica para dormir, en tres pestañas: las marcas dudosas (y lo que el algoritmo ha dejado fuera por su cuenta), todas las marcadas y las excepciones.
//

import Foundation
import SwiftUI

struct SleepMarksView: View {
    private enum Tab: Hashable {
        case review, all, exceptions
    }

    @State private var tab = Tab.review
    @State private var marks = SleepFilter.shared.allMarks
    @State private var detected = SleepFilter.shared.detectedList
    @State private var exceptions = SleepFilter.shared.allAllowed
    @State private var doubtful: [SleepSuspect] = []

    var body: some View {
        List {
            Section {
                Picker("Songs for Sleeping", selection: $tab) {
                    Text(String(format: NSLocalizedString("Review %d", comment: ""), doubtful.count)).tag(Tab.review)
                    Text(String(format: NSLocalizedString("All %d", comment: ""), marks.count)).tag(Tab.all)
                    Text("Exceptions").tag(Tab.exceptions)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            switch tab {
            case .review: reviewSections
            case .all: allSection
            case .exceptions: exceptionsSection
            }
        }
        .sonarSettingsList()
        .navigationTitle("Songs for Sleeping")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .onAppear { reload() }
    }

    @ViewBuilder
    private var reviewSections: some View {
        if doubtful.isEmpty {
            Section {
                Label("Nothing doubtful among your marks.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(doubtful) { suspect in
            Section {
                card(suspect)
            }
        }

        Section {
            if detected.isEmpty {
                Text("Nothing detected yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(detected) { entry in
                row(title: entry.title, subtitle: subtitle(for: entry), button: "It's Not for Sleeping") {
                    SleepFilter.shared.allow(entry)
                    reload()
                }
            }
        } header: {
            Text("Detected Automatically")
        } footer: {
            Text("What the app left out on its own: long songs heard at night, or words about sleeping in the title. It fills up as you use For You and the widgets. If it got one wrong, tap “It's Not for Sleeping”.")
        }
    }

    private var allSection: some View {
        Section {
            if marks.isEmpty {
                Text("No songs marked for sleeping yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(marks.reversed())) { mark in
                row(title: mark.title, subtitle: mark.artist, button: "Unmark") {
                    SleepFilter.shared.unmark(mark.id)
                    reload()
                }
            }
        } header: {
            Text("Marked by You")
        } footer: {
            Text("Marked songs stay out of For You, the widgets and the radio. They still play when you search for them or start them yourself.")
        }
    }

    private var exceptionsSection: some View {
        Section {
            if exceptions.isEmpty {
                Text("No exceptions yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(exceptions) { mark in
                row(title: mark.title, subtitle: mark.artist, button: "Back to Automatic") {
                    SleepFilter.shared.disallow(mark.id)
                    reload()
                }
            }
        } footer: {
            Text("Songs you said are not for sleeping: they are never left out automatically.")
        }
    }

    private func card(_ suspect: SleepSuspect) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AsyncImageView(url: ArtworkURLs.fallback(for: suspect.id))
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(suspect.title)
                        .fontWeight(.semibold)
                        .lineLimit(2)
                    Text(suspect.artist)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Label(suspect.reason, systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(SonarPalette.amber)
            HStack(spacing: 10) {
                Button {
                    SleepFilter.shared.unmark(suspect.id)
                    reload()
                } label: {
                    Text("It's Not for Sleeping").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(SonarPalette.coral)

                Button {
                    SleepFilter.shared.confirm(suspect.id)
                    reload()
                } label: {
                    Text("Yes, It Is").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(SonarPalette.purple)
            }
        }
        .padding(.vertical, 4)
    }

    private func reload() {
        withAnimation {
            marks = SleepFilter.shared.allMarks
            detected = SleepFilter.shared.detectedList
            exceptions = SleepFilter.shared.allAllowed
        }
        Task {
            let found = await SleepSuspicion.find()
            withAnimation { doubtful = found }
        }
    }

    private func subtitle(for entry: SleepDetected) -> String {
        let reason: String
        switch SleepFilter.Reason(rawValue: entry.reason) {
        case .night: reason = NSLocalizedString("Long song heard at night", comment: "")
        case .timer: reason = NSLocalizedString("Long song heard with the timer", comment: "")
        default: reason = NSLocalizedString("Words about sleeping in the title", comment: "")
        }
        return entry.artist.isEmpty ? reason : entry.artist + " · " + reason
    }

    private func row(title: String, subtitle: String, button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button(button, action: action)
                .buttonStyle(.borderless)
        }
    }
}
