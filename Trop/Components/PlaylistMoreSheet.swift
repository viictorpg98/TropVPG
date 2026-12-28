//
//  PlaylistMoreSheet.swift
//  Trop
//
//  Created by 686udjie on 28/08/2026.
//

import SwiftUI

struct PlaylistMoreSheet: View {
    let playlist: PlaylistDetailInfo
    var onSync: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var showEditAlert = false
    @State private var editedName = ""
    @State private var tint: Color?

    private var headerSubtitle: String {
        var parts = [NSLocalizedString("Playlist", comment: "")]
        if let author = playlist.authorName, !author.isEmpty { parts.append(author) }
        if playlist.songCount > 0 { parts.append(CountText.songs(playlist.songCount)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        SheetChrome(tint: tint) {
            MenuHeader(
                thumbnailUrl: playlist.thumbnailUrl,
                title: playlist.title,
                subtitle: headerSubtitle
            )

            HStack(spacing: 8) {
                MenuTile(icon: "pencil", label: "Edit", color: SonarPalette.amber) {
                    editedName = playlist.title
                    showEditAlert = true
                }
                MenuTile(icon: "arrow.triangle.2.circlepath", label: "Sync", color: SonarPalette.pink) {
                    onSync?()
                    dismiss()
                }
                MenuTile(icon: "arrow.down.circle", label: "Download", color: SonarPalette.green) {
                    downloadAll()
                    dismiss()
                }
                MenuTile(icon: "square.and.arrow.up", label: "Share", color: SonarPalette.blue) { share() }
            }

            MenuCard("Listen") {
                MenuRow(icon: "list.bullet", title: "Add to Queue", color: MenuColor.listen) {
                    addToQueue()
                    dismiss()
                }
            }

            MenuCard {
                // Solo quita lo descargado; la lista se queda.
                MenuRow(icon: "trash", title: "Remove Downloads", destructive: true) {
                    deleteAllDownloads()
                    dismiss()
                }
            }
        }
        .preferredColorScheme(.dark)
        .task { tint = await SongTint.color(forThumbnail: playlist.thumbnailUrl) }
        .textPrompt(
            "Rename Playlist",
            isPresented: $showEditAlert,
            placeholder: "Playlist name",
            text: $editedName,
            okTitle: "Rename",
            onOK: renamePlaylist
        )
    }

    // MARK: - Actions

    private func renamePlaylist() {
        let name = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != playlist.title else { return }
        Task {
            try? await SyncBridge.mutations.renamePlaylist(
                playlistId: playlist.playlistId,
                newName: name
            )
        }
    }

    private func addToQueue() {
        let np = NowPlaying.shared
        np.queueSongs.append(contentsOf: playlist.songs)
        np.persistQueueState()
    }

    private func downloadAll() {
        for song in playlist.songs {
            Task { await DownloadManager.shared.download(song: song) }
        }
    }

    private func share() {
        guard let url = URL.playlistShareURL(id: playlist.playlistId) else { return }
        presentShareSheet(items: [url])
        dismiss()
    }

    private func deleteAllDownloads() {
        let dm = DownloadManager.shared
        for song in playlist.songs {
            Task { await dm.delete(videoId: song.videoId) }
        }
    }
}
