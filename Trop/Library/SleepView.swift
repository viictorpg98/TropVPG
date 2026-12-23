//
//  SleepView.swift
//  Trop
//
//  "Dormir": el boton de la sesion de dormir (ver SleepSession) y las canciones de dormir, que no salen en Inicio, historial, "Para ti", widgets ni radios.
//  Aqui se reproducen, se mezclan o se sacan de la lista ("No es de dormir").
//

import SwiftUI

extension SleepSession {
    /// El boton de la sesion: la enciende y marca la cancion que suena ahora (si encaja), que ya paso de los 30 s o no.
    @MainActor
    func startFromButton() {
        start()
        let np = NowPlaying.shared
        guard np.queueSongs.indices.contains(np.queueIndex) else { return }
        let song = np.queueSongs[np.queueIndex]
        Task { [self] in await markIfFits(song) }
    }

    /// Terminarla a mano (tarjeta del chip Dormir, luna del reproductor grande, menu de la cancion, interruptor de la pantalla Dormir):
    /// ademas se calla la musica y se vacia el reproductor. `origin` es solo para el informe.
    @MainActor
    func endAndClearPlayer(from origin: String) {
        SonarLog.action("terminar la sesion de dormir (\(origin))")
        SleepTimer.shared.cancel()
        RadioSession.shared.stop(reason: "se termino la sesion de dormir")
        PlayerController.shared.setPaused(true, reason: "terminar la sesion de dormir")
        Task { @MainActor [self] in
            // Con la sesion todavia en marcha: lo que sonaba no entra en el historial.
            await PlaybackStateService.shared.stopTracking()
            await PlaybackManager.shared.abandonResolutions()
            stop()
            NowPlaying.shared.stopAndClear()
            PlaybackNotice.shared.show(NSLocalizedString("Sleep session off.", comment: ""), style: .sleep)
        }
    }
}

struct SleepView: View {
    @Environment(SettingsStore.self) private var settings
    @ObservedObject private var session = SleepSession.shared
    @State private var marks: [SleepMark] = SleepFilter.shared.allMarks

    /// Lo ultimo marcado, primero.
    private var songs: [SongItem] {
        marks.reversed().map { mark in
            SongItem(
                videoId: mark.id,
                title: mark.title,
                artists: mark.artist.isEmpty ? [] : [YTArtist(name: mark.artist)],
                album: nil,
                albumId: nil,
                duration: 0,
                thumbnailUrl: ArtworkURLs.fallback(for: mark.id),
                isExplicit: false,
                playlistId: nil
            )
        }
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(
                    get: { session.isActive },
                    set: { turnOn in
                        if turnOn { session.startFromButton() } else { session.endAndClearPlayer(from: "pantalla Dormir") }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sleep Session")
                        Text(LocalizedStringKey(session.isActive
                            ? "On: what plays is marked for sleeping and teaches nothing."
                            : "Off"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(settings.accentColor)
            } footer: {
                Text("Turn it on when you go to bed. Every song that plays gets marked for sleeping and stays out of Home, History, For You, widgets and the radio. It turns off by itself after 30 minutes without music.")
            }

            if !songs.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Button { playAll(shuffled: false) } label: {
                            Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(settings.accentColor)

                        Button { playAll(shuffled: true) } label: {
                            Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .buttonStyle(.bordered)
                        .tint(settings.accentColor)

                        Button { startRadio() } label: {
                            Label("Radio", systemImage: "dot.radiowaves.left.and.right").frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .buttonStyle(.bordered)
                        .tint(settings.accentColor)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
            }

            Section {
                if songs.isEmpty {
                    Text("No songs for sleeping yet. Turn on the sleep session and they will show up here.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(songs.enumerated()), id: \.element.videoId) { index, song in
                    Button { play(from: index) } label: { row(song) }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button("It's Not for Sleeping") {
                                SleepFilter.shared.unmark(song.videoId)
                                reload()
                            }
                            .tint(.orange)
                        }
                }
            } header: {
                if !songs.isEmpty { Text(CountText.songs(songs.count)) }
            }

            Section {
                NavigationLink {
                    SleepMarksView()
                } label: {
                    Label("Review Detected Songs", systemImage: "wand.and.stars")
                }
            } footer: {
                Text("What the app left out on its own, and your exceptions.")
            }
        }
        .navigationTitle("Sleep")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .onAppear { reload() }
    }

    private func row(_ song: SongItem) -> some View {
        HStack(spacing: 12) {
            AsyncImageView(url: song.thumbnailUrl)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .lineLimit(1)
                if !song.artistNamesDisplay.isEmpty {
                    Text(song.artistNamesDisplay)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func reload() {
        marks = SleepFilter.shared.allMarks
    }

    private func play(from index: Int) {
        PlaybackQueue.play(songs, startIndex: index, log: Log.libraryView, context: "Sleep songs")
    }

    private func playAll(shuffled: Bool) {
        if shuffled {
            PlaybackQueue.playShuffled(songs, log: Log.libraryView, context: "Sleep songs shuffle")
        } else {
            PlaybackQueue.play(songs, startIndex: 0, log: Log.libraryView, context: "Sleep songs")
        }
    }

    /// Una radio que parte de una de tus canciones de dormir (la radio de una cancion no filtra lo de dormir).
    private func startRadio() {
        guard let seed = songs.randomElement() else { return }
        guard NetworkMonitor.shared.requireConnection() else { return }
        PlaybackQueue.startRadio(for: seed)
    }
}
