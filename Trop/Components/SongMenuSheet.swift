//
//  SongMenuSheet.swift
//  Trop
//
//  Created by 686udjie on 26/08/2026.
//

import SwiftUI

struct SongMenuSheet: View {
    let song: SongItem
    var onNavigate: ((DetailRoute) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var downloadManager = DownloadManager.shared
    @ObservedObject private var likeStore = LikeStore.shared
    @State private var showHideDialog = false
    @State private var sleepMarked = false

    enum Destination: Hashable {
        case details
        case similar
    }

    @State private var pin = PinState()
    @State private var showPlaylistPicker = false
    @State private var showArtistPicker = false
    @State private var showRadioOptions = false
    @State private var showShareDialog = false
    @State private var isResolvingArtist = false
    @State private var showRemoveDownload = false
    /// El color de la carátula, oscurecido, de fondo de la hoja.
    @State private var tint: Color?

    private var isLiked: Bool {
        likeStore.isLiked(videoId: song.videoId)
    }
    private var thumbnailURL: String? {
        AudioCounterpartStore.shared.thumbnailURL(for: song)
    }

    var body: some View {
        SheetChrome(tint: tint) {
            Group {
                MenuHeader(thumbnailUrl: thumbnailURL, title: song.title, subtitle: headerSubtitle)
                quickActions
                listenCard
                goToCard
                adjustCard
            }
            .navigationDestination(for: Destination.self) { dest in
                switch dest {
                case .details:
                    SongDetailsView(song: song)
                case .similar:
                    SimilarSongsView(
                        song: song,
                        onNavigate: onNavigate,
                        onPlaySong: { similar, songs in
                            playSimilarAndExpand(similar, in: songs)
                        }
                    )
                }
            }
        }
        .preferredColorScheme(.dark)
        .confirmationDialog("View Artist", isPresented: $showArtistPicker, titleVisibility: .visible) {
            ForEach(song.artists.filter { !$0.name.isEmpty }, id: \.self) { artist in
                Button(artist.name) {
                    openArtist(artist)
                }
            }
        }
        .confirmationDialog("Remove Download", isPresented: $showRemoveDownload, titleVisibility: .visible) {
            Button("Remove Download", role: .destructive) {
                Task { await downloadManager.delete(videoId: song.videoId) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showPlaylistPicker) {
            AddSongToPlaylistSheet(song: song)
        }
        .sheet(isPresented: $showRadioOptions) {
            RadioOptionsSheet(song: song)
        }
        .confirmationDialog("Share", isPresented: $showShareDialog, titleVisibility: .visible) {
            Button("Copy Link") {
                UIPasteboard.general.string = song.webUrl
                dismiss()
            }
            Button("Share with Other Apps") {
                share()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(song.title)
        }
        .task { await pin.load(videoId: song.videoId) }
        .onAppear { sleepMarked = SleepFilter.shared.isMarked(song.videoId) }
        .task(id: song.videoId) { tint = await SongTint.color(forThumbnail: thumbnailURL) }
        .hideArtistDialog(for: song, isPresented: $showHideDialog)
    }

    // MARK: - Cabecera y acciones rapidas

    private var headerSubtitle: String {
        guard song.duration > 0 else { return song.artistNamesDisplay }
        let time = DurationFormat.playbackTime(TimeInterval(song.duration))
        return song.artistNamesDisplay.isEmpty ? time : "\(song.artistNamesDisplay) · \(time)"
    }

    private var quickActions: some View {
        let liked = isLiked
        let state = downloadManager.state(for: song.videoId)
        return HStack(spacing: 8) {
            MenuTile(icon: liked ? "heart.fill" : "heart", label: "Like", color: SonarPalette.pink, isOn: liked) {
                Task { await likeStore.toggle(song: song) }
            }

            switch state {
            case .completed:
                MenuTile(icon: "checkmark.circle.fill", label: "Downloaded", color: SonarPalette.green, isOn: true) {
                    showRemoveDownload = true
                }
            case .downloading:
                MenuTile(icon: "arrow.down.circle", label: "Downloading…", color: SonarPalette.green) {}
            case .notStarted, .failed:
                MenuTile(icon: "arrow.down.circle", label: "Download", color: SonarPalette.green) {
                    Task { await downloadManager.download(song: song) }
                }
            }

            MenuTile(icon: "text.badge.plus", label: "Add to list", color: SonarPalette.purple) { showPlaylistPicker = true }
            MenuTile(icon: "square.and.arrow.up", label: "Share", color: SonarPalette.blue) { showShareDialog = true }
        }
    }

    // MARK: - Grupos

    private var listenCard: some View {
        MenuCard("Listen") {
            MenuRow(icon: "text.insert", title: "Play Next", color: MenuColor.listen) { playNext() }
            MenuRow(icon: "list.bullet", title: "Add to Queue", color: MenuColor.listen) { addToQueue() }
            MenuRadioRow(start: { startRadio() }, customize: { showRadioOptions = true })
            if RadioSettings.isConfigured {
                MenuRow(icon: "radio", title: "Sónar FM from This Song", color: MenuColor.listen) {
                    dismiss()
                    Task { await RadioSession.shared.begin(from: song) }
                }
            }
        }
    }

    private var goToCard: some View {
        MenuCard("Go to") {
            MenuRow(icon: "music.mic", title: "Artist", color: MenuColor.goTo, busy: isResolvingArtist) { handleViewArtist() }
            if let albumId = song.firstAlbumBrowseId {
                MenuRow(icon: "record.circle", title: "Album", color: MenuColor.goTo) {
                    navigate(.album(browseId: albumId))
                }
            }
            NavigationLink(value: Destination.similar) {
                MenuRowLabel(icon: "sparkles", title: "Similar songs", color: MenuColor.goTo)
            }
            .buttonStyle(.plain)
            NavigationLink(value: Destination.details) {
                MenuRowLabel(icon: "info.circle", title: "Details", color: MenuColor.goTo)
            }
            .buttonStyle(.plain)
        }
    }

    private var adjustCard: some View {
        MenuCard("Adjust") {
            MenuRow(
                icon: sleepMarked ? "moon.zzz.fill" : "moon.zzz",
                title: sleepMarked ? "Not for Sleeping" : "It's for Sleeping",
                color: MenuColor.adjust
            ) {
                if sleepMarked { SleepFilter.shared.unmark(song.videoId) } else { SleepFilter.shared.mark(song) }
                sleepMarked.toggle()
            }
            MenuRow(
                icon: pin.isPinned ? "pin.fill" : "pin",
                title: pin.isPinned ? "Unpin from Home" : "Pin to Home",
                color: MenuColor.adjust
            ) { Task { await pin.toggle(song: song) } }
            if !song.artists.isEmpty {
                MenuRow(icon: "eye.slash", title: "Hide Artist", color: MenuColor.danger) { showHideDialog = true }
            }
        }
    }

    // MARK: - State

    // MARK: - Actions

    private func startRadio() {
        PlaybackQueue.startRadio(for: song)
        dismiss()
    }

    private func playNext() {
        SongActions.playNext(song)
        dismiss()
    }

    private func addToQueue() {
        SongActions.addToQueue(song)
        dismiss()
    }

    private func share() {
        shareSong(song, downloadManager: downloadManager, afterDismiss: { dismiss() })
    }

    private func navigate(_ route: DetailRoute) {
        dismiss()
        onNavigate?(route)
    }

    private func playSimilarAndExpand(_ similar: SongItem, in songs: [SongItem]) {
        dismiss()
        PlaybackQueue.play(similar, in: songs, log: Log.search, context: "SimilarTo tap")
        AppRouter.shared.expandPlayer()
    }

    private func handleViewArtist() {
        guard !isResolvingArtist else { return }
        let namedArtists = song.artists.filter { !$0.name.isEmpty }
        if namedArtists.count > 1 {
            showArtistPicker = true
            return
        }
        guard let artist = namedArtists.first else { return }
        openArtist(artist)
    }

    private func openArtist(_ artist: YTArtist) {
        if let id = artist.id {
            navigate(.artist(browseId: id))
            return
        }
        resolveArtistByName(artist.name)
    }

    private func resolveArtistByName(_ name: String) {
        guard !name.isEmpty else { return }
        isResolvingArtist = true
        Task {
            defer { isResolvingArtist = false }
            var browseId: String?
            do {
                let json = try await SearchService.shared.search(query: name)
                let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                browseId = SearchParser.parseSearchResults(from: json)
                    .flatMap(\.items)
                    .compactMap { item -> (String, String)? in
                        if case .artist(let artist) = item { return (artist.name, artist.browseId) }
                        return nil
                    }
                    .first {
                        $0.0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted
                    }?.1
            } catch {
                browseId = nil
            }
            if let browseId {
                navigate(.artist(browseId: browseId))
            }
        }
    }
}
