//
//  PlayerMenuSheet.swift
//  Trop
//
//  Created by 686udjie on 21/08/2026.
//

import SwiftUI
import Foundation

/// library/download/details rows.
struct PlayerMenuSheet: View {
    let song: SongItem
    /// Collapses the Big Player so the pushed page is visible underneath.
    var onCollapseRequest: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    enum Destination: Hashable {
        case equalizer
        case details
        case similar
    }

    // Loaded state
    @State private var pin = PinState()
    @State private var showPlaylistPicker = false
    @State private var showArtistPicker = false
    @State private var showRadioOptions = false
    @State private var showShareDialog = false
    @State private var isResolvingArtist = false
    @ObservedObject private var downloadManager = DownloadManager.shared
    @ObservedObject private var likeStore = LikeStore.shared
    @ObservedObject private var sleepSession = SleepSession.shared
    @State private var showRemoveDownload = false
    @State private var showHideDialog = false
    @State private var sleepMarked = false
    /// El color de la carátula, oscurecido, de fondo de la hoja.
    @State private var tint: Color?

    var body: some View {
        SheetChrome(tint: tint) {
            Group {
                MenuHeader(
                    thumbnailUrl: AudioCounterpartStore.shared.thumbnailURL(for: song),
                    title: song.title,
                    subtitle: headerSubtitle
                )
                quickActions
                listenCard
                goToCard
                adjustCard
            }
            .navigationDestination(for: Destination.self) { dest in
                switch dest {
                case .equalizer:
                    EqualizerView()
                case .details:
                    SongDetailsView(song: song)
                case .similar:
                    SimilarSongsView(
                        song: song,
                        onNavigate: { navigate($0) },
                        onPlaySong: { similar, songs in
                            dismiss()
                            PlaybackQueue.play(similar, in: songs, log: Log.search, context: "SimilarTo tap")
                            AppRouter.shared.expandPlayer()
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
                shareSong(song, downloadManager: downloadManager, afterDismiss: { dismiss() })
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(song.title)
        }
        .task { await pin.load(videoId: song.videoId) }
        .onAppear { sleepMarked = SleepFilter.shared.isMarked(song.videoId) }
        .task(id: song.videoId) {
            tint = await SongTint.color(forThumbnail: AudioCounterpartStore.shared.thumbnailURL(for: song))
        }
        .hideArtistDialog(for: song, isPresented: $showHideDialog)
    }

    // MARK: - Cabecera y acciones rapidas

    private var headerSubtitle: String {
        guard song.duration > 0 else { return song.artistNamesDisplay }
        let time = DurationFormat.playbackTime(TimeInterval(song.duration))
        return song.artistNamesDisplay.isEmpty ? time : "\(song.artistNamesDisplay) · \(time)"
    }

    private var quickActions: some View {
        let liked = likeStore.isLiked(videoId: song.videoId)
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
                .disabled(song.artists.isEmpty || isResolvingArtist)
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
            if sleepSession.isActive {
                MenuRow(icon: "moon.stars.fill", title: "End Sleep Session", color: MenuColor.adjust) {
                    sleepSession.endAndClearPlayer(from: "menu de la cancion")
                    dismiss()
                }
            }
            if RadioSession.shared.isActive {
                MenuRow(icon: "hand.thumbsdown", title: "Not on the Radio", color: MenuColor.danger) {
                    RadioSession.shared.notThisOne(song)
                    dismiss()
                }
            }
            NavigationLink(value: Destination.equalizer) {
                MenuRowLabel(icon: "slider.vertical.3", title: "Equalizer", color: MenuColor.adjust)
            }
            .buttonStyle(.plain)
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

    private func startRadio() {
        PlaybackQueue.startRadio(for: song)
        dismiss()
    }

    private func navigate(_ route: DetailRoute) {
        dismiss()
        onCollapseRequest?()
        // Appends directly to the selected tab's NavigationPath — plain state
        // mutation, so it lands even while the player is tearing down.
        AppRouter.shared.open(route)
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
                browseId = SearchParser.parseSearchResults(from: json)
                    .flatMap(\.items)
                    .compactMap { item -> String? in
                        if case .artist(let artist) = item { return artist.browseId }
                        return nil
                    }
                    .first
            } catch {
                browseId = nil
            }
            if let browseId {
                navigate(.artist(browseId: browseId))
            }
        }
    }
}

// MARK: - Add to Playlist Picker

/// Lets the user pick which playlist to add `song` to, or create a new one.
struct AddSongToPlaylistSheet: View {
    let song: SongItem
    @Environment(\.dismiss) private var dismiss

    @State private var playlists: [PlaylistEntity] = []
    @State private var isLoading = true
    @State private var addedTo: Set<String> = []
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistTitle = ""
    @State private var isCreating = false

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    SonarLoader(size: 44)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if playlists.isEmpty {
                    ContentUnavailableView(
                        "No Playlists",
                        systemImage: "music.note.list",
                        description: Text("Create one below to start collecting songs.")
                    )
                } else {
                    List(playlists, id: \.id) { playlist in
                        Button {
                            addTo(playlist)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .foregroundStyle(.primary)
                                    if let count = playlist.remoteSongCount {
                                        Text(CountText.songs(count))
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if addedTo.contains(playlist.id) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newPlaylistTitle = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New playlist")
                }
            }
            .textPrompt(
                "New Playlist",
                isPresented: $showNewPlaylistAlert,
                placeholder: "Playlist name",
                text: $newPlaylistTitle,
                okTitle: "Create",
                message: Text("Adds “\(song.title)” once created.")
            ) {
                Task { await createAndAdd() }
            }
            .task { await loadPlaylists() }
        }
        .appSheetChrome()
    }

    private func loadPlaylists() async {
        playlists = (try? await DatabaseService.shared.fetchPlaylists(limit: 100)) ?? []
        isLoading = false
    }

    private func addTo(_ playlist: PlaylistEntity) {
        guard !addedTo.contains(playlist.id) else { return }
        Task {
            do {
                try await SyncBridge.mutations.addToPlaylist(playlistId: playlist.id, songId: song.videoId)
                addedTo.insert(playlist.id)
            } catch {
                addedTo.remove(playlist.id)
            }
        }
    }

    private func createAndAdd() async {
        let title = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !isCreating else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            let playlistId = try await SyncBridge.mutations.createPlaylist(title: title)
            try await SyncBridge.mutations.addToPlaylist(playlistId: playlistId, songId: song.videoId)
            await loadPlaylists()
            addedTo.insert(playlistId)
        } catch {
            // Leave the sheet open so the user can retry.
        }
    }
}

// MARK: - Details (Nerdy Metadata)

struct SongDetailsView: View {
    let song: SongItem

    @State private var stream: PlaybackResult?
    @State private var formatEntity: FormatEntity?
    @State private var viewCountText: String?
    @State private var ownPlays: Int?
    @State private var resolvedDuration: Int = 0

    private var effectiveDuration: Int {
        song.duration > 0 ? song.duration : resolvedDuration
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                trackSection
                streamSection
                statsSection
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadMetadata() }
    }

    // MARK: Sections

    private var trackSection: some View {
        section("Track") {
            row("Title", song.title)
            row("Artists", song.artistNamesDisplay)
            if let album = song.album {
                row("Album", album)
            }
            row("Duration", effectiveDuration.formattedDuration)
            row("Video ID", song.videoId, monospaced: true)
        }
    }

    @ViewBuilder
    private var streamSection: some View {
        section("Stream") {
            if let s = stream {
                row("Client", s.clientName)
                row("ITAG", "\(s.itag)", monospaced: true)
                row("Bitrate", "\(s.bitrate / 1000) kbps")
                row("Audio quality", s.audioQuality.replacingOccurrences(of: "AUDIO_QUALITY_", with: ""))
                if let loudness = s.loudnessDb {
                    row("Loudness", String(format: "%.1f dB", loudness))
                }
                row("Expires in", "\(s.expiresInSeconds)s")
            } else if let f = formatEntity {
                row("Source", "Cached format")
                row("ITAG", "\(f.itag)", monospaced: true)
                row("Bitrate", "\(f.bitrate / 1000) kbps")
                if f.contentLength > 0 {
                    row("Size", ByteCountFormatter.string(fromByteCount: f.contentLength, countStyle: .file))
                }
            } else {
                row("Status", "Not resolved yet")
            }
        }
    }

    private var statsSection: some View {
        section("Stats") {
            row("Views", viewCountText ?? "Loading…")
            if let ownPlays {
                row("Your plays", "\(ownPlays)")
            }
        }
    }

    // MARK: Building Blocks

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(LocalizedStringKey(title))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
    }

    private func row(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .top) {
            Text(LocalizedStringKey(label))
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 16)
            Text(value.isEmpty ? "—" : value)
                .font(monospaced ? .footnote.monospaced() : .callout)
                .multilineTextAlignment(.trailing)
                .lineLimit(3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    // MARK: Helpers

    private func loadMetadata() async {
        if song.duration <= 0 {
            if let duration = await InnerTubeClient.tropShared.resolveDuration(videoId: song.videoId) {
                resolvedDuration = duration
            }
        }
        stream = await StreamCache.shared.get(videoId: song.videoId)
        formatEntity = try? await DatabaseService.shared.fetchOne(FormatEntity.self, key: song.videoId)
        ownPlays = try? await DatabaseService.shared.playCount(songId: song.videoId)
        if let response: PlayerResponse = try? await InnerTubeClient.tropShared.playerResponse(videoId: song.videoId),
           let raw = response.videoDetails?.viewCount,
           let count = Int(raw) {
            viewCountText = count.formattedViews()
            PlayCountStore.note(Int64(count), for: song.videoId, onlyIfMissing: true)
        } else if let saved = PlayCountStore.count(for: song.videoId) {
            viewCountText = Int(saved).formattedViews()
        } else {
            viewCountText = "Unavailable"
        }
    }
}
