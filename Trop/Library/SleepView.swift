//
//  SleepView.swift
//  Trop
//
//  "Dormir": el estado de la sesion de dormir (ver SleepSession) y las canciones de dormir, que no salen en Inicio, historial, "Para ti", widgets ni radios.
//  Aqui se reproducen, se mezclan o se sacan de la lista ("No es de dormir"). La sesion no se enciende desde aqui: solo desde el chip Dormir.
//

import SwiftUI
import UIKit

extension SleepMark {
    var song: SongItem {
        SongItem(
            videoId: id,
            title: title,
            artists: artist.isEmpty ? [] : [YTArtist(name: artist)],
            album: nil,
            albumId: nil,
            duration: 0,
            thumbnailUrl: ArtworkURLs.fallback(for: id),
            isExplicit: false,
            playlistId: nil
        )
    }
}

extension SleepSession {
    /// El interruptor grande del chip Dormir: primero calla lo que suene y vacia el reproductor (asi no se marca nada que no sea de dormir),
    /// despues enciende la sesion y pone tus canciones de dormir en orden aleatorio.
    @MainActor
    func turnOnFromSwitch() {
        guard !isActive, !isStarting else { return }
        isStarting = true
        SonarLog.action("encender la sesion de dormir (interruptor)")
        RadioSession.shared.stop(reason: "empieza la sesion de dormir")
        PlayerController.shared.setPaused(true, reason: "empezar la sesion de dormir")
        Task { @MainActor [self] in
            // Con la sesion todavia apagada: lo que sonaba se cuenta como siempre y no se marca.
            await PlaybackStateService.shared.stopTracking()
            await PlaybackManager.shared.abandonResolutions()
            NowPlaying.shared.stopAndClear()
            // Las marcas dudosas no entran en el sorteo.
            let doubtful = Set(await SleepSuspicion.find().map(\.id))
            start()
            isStarting = false
            playRandomSleepSongs(excluding: doubtful)
        }
    }

    @MainActor
    private func playRandomSleepSongs(excluding doubtful: Set<String>) {
        var songs = SleepFilter.shared.allMarks.filter { !doubtful.contains($0.id) }.map(\.song)
        if !NetworkMonitor.shared.hasConnection {
            let downloaded = Set(DownloadManager.shared.tracks.map(\.id))
            songs = songs.filter { downloaded.contains($0.videoId) }
        }
        guard !songs.isEmpty else {
            PlaybackNotice.shared.show(NSLocalizedString("Sleep session on. Choose a song in the Sleep chip.", comment: ""), style: .sleep)
            return
        }
        PlaybackQueue.playShuffled(songs, log: Log.libraryView, context: "Sleep songs shuffle")
        PlaybackNotice.shared.show(NSLocalizedString("Sleep session on. Good night!", comment: ""), style: .sleep)
    }

    /// Terminarla a mano (interruptor del chip Dormir, luna del reproductor grande, menu de la cancion, pantalla Dormir):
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
    @ObservedObject private var session = SleepSession.shared
    @State private var marks: [SleepMark] = SleepFilter.shared.allMarks
    @State private var doubtful = 0

    /// Lo ultimo marcado, primero.
    private var songs: [SongItem] {
        marks.reversed().map(\.song)
    }

    /// Lo marcado desde ayer a las 18:00 (las marcas antiguas no tienen fecha y van en "Antes").
    private var recentCount: Int {
        let cutoff = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-6 * 3600).timeIntervalSince1970
        return marks.filter { ($0.date ?? 0) >= cutoff }.count
    }

    var body: some View {
        List {
            Section {
                sessionCard
                    .listRowBackground(SonarPalette.purple.opacity(session.isActive ? 0.28 : 0.12))
            } footer: {
                Text("What plays during a session is marked for sleeping and stays out of Home, History, For You, widgets and the radio. It turns off by itself after 30 minutes without music.")
            }

            if !songs.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        action("Play", symbol: "play.fill", color: SonarPalette.purple) { play(from: 0) }
                        action("Shuffle", symbol: "shuffle", color: SonarPalette.blue) {
                            PlaybackQueue.playShuffled(songs, log: Log.libraryView, context: "Sleep songs shuffle")
                        }
                        action("Radio", symbol: "dot.radiowaves.left.and.right", color: SonarPalette.teal) { startRadio() }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }

            Section {
                NavigationLink {
                    SleepMarksView()
                } label: {
                    if doubtful > 0 {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(format: NSLocalizedString("%d maybe marked by mistake", comment: ""), doubtful))
                                    .fontWeight(.semibold)
                                Text("Review them")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SonarPalette.amber)
                        }
                    } else {
                        Label("Review and Exceptions", systemImage: "wand.and.stars")
                    }
                }
                .listRowBackground(doubtful > 0 ? SonarPalette.amber.opacity(0.18) : Color(uiColor: .secondarySystemGroupedBackground))
            }

            if songs.isEmpty {
                Section {
                    Text("No songs for sleeping yet. Choose one in the Sleep chip and it will show up here.")
                        .foregroundStyle(.secondary)
                }
            } else {
                let ordered = songs
                let recent = recentCount
                if recent > 0 {
                    group("Last Night", songs: ordered, range: 0 ..< recent)
                }
                if recent < ordered.count {
                    group("Earlier", songs: ordered, range: recent ..< ordered.count)
                }
            }
        }
        .navigationTitle("Sleep")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .onAppear {
            // Elegir una cancion aqui no es elegirla en el chip Dormir.
            SleepSession.shared.sleepChipOpen = false
            reload()
        }
    }

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile(symbol: session.isActive ? "moon.stars.fill" : "moon.zzz", color: SonarPalette.purple, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(session.isActive ? "Sleep session on" : "Sleep session off"))
                        .font(.headline)
                    Text(LocalizedStringKey(session.isActive
                        ? "What plays is marked for sleeping"
                        : "It turns on with the switch in the Sleep chip, or by choosing a song there."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Button {
                if session.isActive {
                    session.endAndClearPlayer(from: "pantalla Dormir")
                } else {
                    AppRouter.shared.openSleepChip()
                }
            } label: {
                Text(LocalizedStringKey(session.isActive ? "End" : "Go to the Sleep Chip"))
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(SonarPalette.purple)
        }
        .padding(.vertical, 6)
    }

    private func action(_ title: LocalizedStringKey, symbol: String, color: Color, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .bold))
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .background(SonarPalette.gradient(color), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func group(_ title: String, songs: [SongItem], range: Range<Int>) -> some View {
        Section {
            ForEach(Array(songs[range]), id: \.videoId) { song in
                Button {
                    if let index = songs.firstIndex(where: { $0.videoId == song.videoId }) { play(from: index) }
                } label: { row(song) }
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
            Text(NSLocalizedString(title, comment: "") + " · " + CountText.songs(range.count))
        }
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
        Task { doubtful = await SleepSuspicion.find().count }
    }

    private func play(from index: Int) {
        PlaybackQueue.play(songs, startIndex: index, log: Log.libraryView, context: "Sleep songs")
    }

    /// Una radio que parte de una de tus canciones de dormir (la radio de una cancion no filtra lo de dormir).
    private func startRadio() {
        guard let seed = songs.randomElement() else { return }
        guard NetworkMonitor.shared.requireConnection() else { return }
        PlaybackQueue.startRadio(for: seed)
    }
}
