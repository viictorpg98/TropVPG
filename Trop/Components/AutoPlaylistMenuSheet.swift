//
//  AutoPlaylistMenuSheet.swift
//  Trop
//

import SwiftUI

/// Menu de las tres tarjetas fijas de la Biblioteca (Me gusta, Descargas y Mi Top 100) al mantener pulsado.
struct AutoPlaylistMenuSheet: View {
    let info: AutoPlaylistInfo

    @Environment(\.dismiss) private var dismiss

    @State private var songs: [SongItem] = []
    @State private var isLoading = true
    @State private var showClearConfirmation = false

    private var isDownloads: Bool { info.id == "downloads" }
    private var hasSongs: Bool { !songs.isEmpty }

    var body: some View {
        SheetChrome {
            MenuHeader(
                symbol: info.icon,
                symbolColor: SonarPalette.color(for: info.id),
                title: NSLocalizedString(info.title, comment: ""),
                subtitle: info.subtitle.map { NSLocalizedString($0, comment: "") } ?? "",
                loading: isLoading
            )

            HStack(spacing: 8) {
                MenuTile(icon: "play.fill", label: "Play", color: SonarPalette.pink, enabled: hasSongs) { playAll() }
                MenuTile(icon: "shuffle", label: "Shuffle", color: SonarPalette.purple, enabled: hasSongs) { shuffleAll() }
                if !isDownloads {
                    MenuTile(icon: "arrow.down.circle", label: "Download", color: SonarPalette.green, enabled: hasSongs) { downloadAll() }
                }
            }

            MenuCard("Listen") {
                songRow(icon: "text.insert", title: "Play Next") { playNext() }
                songRow(icon: "list.bullet", title: "Add to Queue") { addToQueue() }
            }

            if isDownloads {
                MenuCard {
                    MenuRow(icon: "trash", title: "Remove All Downloads", destructive: true) {
                        showClearConfirmation = true
                    }
                }
            }
        }
        .task { await load() }
        .destructiveConfirm(
            "Remove All Downloads?",
            isPresented: $showClearConfirmation,
            message: Text("This permanently deletes all offline tracks from your device."),
            confirmTitle: "Remove All"
        ) {
            Task {
                await DownloadManager.shared.deleteAll()
                dismiss()
            }
        }
    }

    private func songRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        MenuRow(icon: icon, title: title, color: MenuColor.listen, action: action)
            .disabled(!hasSongs)
            .opacity(hasSongs ? 1 : 0.4)
    }

    // MARK: - Carga

    private func load() async {
        switch info.id {
        case "liked":
            songs = ((try? await DatabaseService.shared.fetchLikedSongs()) ?? []).toSongItems()
        case "top100":
            songs = ((try? await DatabaseService.shared.fetchTopSongs(limit: 100)) ?? []).toSongItems()
        default:
            songs = DownloadManager.shared.tracks.map { SongItem(entity: $0) }
        }
        isLoading = false
    }

    // MARK: - Acciones

    private func playAll() {
        PlaybackQueue.play(songs, log: Log.libraryView, context: "Library card play")
        dismiss()
    }

    private func shuffleAll() {
        PlaybackQueue.playShuffled(songs, log: Log.libraryView, context: "Library card shuffle")
        dismiss()
    }

    private func playNext() {
        let np = NowPlaying.shared
        let insertIndex = min(np.queueIndex + 1, np.queueSongs.count)
        np.queueSongs.insert(contentsOf: songs, at: insertIndex)
        np.repairQueueIndex()
        np.persistQueueState()
        dismiss()
    }

    private func addToQueue() {
        let np = NowPlaying.shared
        np.queueSongs.append(contentsOf: songs)
        np.persistQueueState()
        dismiss()
    }

    private func downloadAll() {
        for song in songs {
            Task { await DownloadManager.shared.download(song: song) }
        }
        dismiss()
    }
}
