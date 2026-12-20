//
//  LibraryView.swift
//  Trop
//
//  Created by 686udjie on 05/07/2026.
//

import Combine
import SwiftUI
import GRDB

struct LibraryView: View {
    @Environment(SettingsStore.self) private var settings
    @State private var artists: [ArtistEntity] = []
    @State private var playlists: [PlaylistEntity] = []
    @State private var albums: [AlbumEntity] = []
    @State private var podcasts: [PodcastEntity] = []
    @State private var likedSongCount = 0
    @State private var isLoading = true
    @State private var selectedFilter: LibraryFilter?
    @State private var showCreateDialog = false
    @State private var playlistToDelete: PlaylistEntity?
    @State private var playlistSongCounts: [String: Int] = [:]
    @State private var autoMenu: AutoPlaylistInfo?

    @ObservedObject private var router = AppRouter.shared
    @Environment(MiniPlayerScrollState.self) private var miniScroll
    @State private var downloadCount = DownloadManager.shared.persistedDownloadCount

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private let accountState = AccountSheetState.shared

    private var gridColumns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 16), count: count)
    }
    private var autoPlaylists: [AutoPlaylistInfo] {
        [
            AutoPlaylistInfo(id: "liked", title: "Liked Songs", icon: "heart.fill", subtitle: CountText.songs(likedSongCount), route: .likedSongs),
            AutoPlaylistInfo(id: "downloads", title: "Downloads", icon: "arrow.down.circle.fill",
                             subtitle: downloadsSubtitle, route: nil, detailRoute: .downloads),
            AutoPlaylistInfo(id: "top100", title: "My Top 100", icon: "trophy.fill", subtitle: "Top 100", route: .topSongs(limit: 100)),
            // Con subtitulo, como las demas: sin el la tarjeta sale mas ancha (el cuadrado se estira a la altura de la fila).
            AutoPlaylistInfo(id: "match", title: "Match Playlist", icon: "sportscourt.fill",
                             subtitle: MatchPlaylist.cachedCount > 0 ? CountText.songs(MatchPlaylist.cachedCount) : "Team playlist",
                             route: nil, detailRoute: .matchPlaylist),
            AutoPlaylistInfo(id: "year", title: "Your Year", icon: "sparkles",
                             subtitle: String(Calendar.current.component(.year, from: Date())), route: nil, detailRoute: .yearInReview)
        ]
    }

    /// Lo que hay fijo encima de la barra de pestanas (mini reproductor y avisos): el boton + debe quedar por encima.
    private var barClearance: CGFloat { miniScroll.insetHeight }

    /// Pide desde fuera (la flecha de "Tus programas" en Inicio) que se abra el filtro de podcasts.
    private func applyFilterRequest(_ request: String?) {
        guard request == "podcasts" else { return }
        selectedFilter = .podcasts
        router.libraryFilterRequest = nil
    }

    private var downloadsSubtitle: String {
        downloadCount == 0
            ? "Offline"
            : CountText.songs(downloadCount)
    }

    enum LibraryFilter: String, CaseIterable {
        case playlists = "Playlists"
        case albums = "Albums"
        case artists = "Artists"
        case podcasts = "Podcasts"
    }

    var body: some View {
        NavigationStack(path: $router.libraryPath) {
            VStack(spacing: 0) {
                TabHeaderView(
                    title: "Library",
                    accountIsLoggedIn: accountState.isLoggedIn,
                    accountImageUrl: accountState.accountImageUrl,
                    onHistory: { router.libraryPath.append(DetailRoute.history) },
                    onAccount: { router.libraryPath.append(DetailRoute.settings) }
                )

                Group {
                    if isLoading {
                        SonarLoadingScreen()
                    } else {
                        feedContent
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .toolbar(.hidden, for: .navigationBar)
            .detailRouteDestinations()
            .diagScreen("Biblioteca")
            .overlay(alignment: .bottomTrailing) {
                                Button(action: { showCreateDialog = true }, label: {
                    Image(systemName: "plus")
                        .font(.title2.weight(.semibold))
                        .foregroundColor(settings.accentOnColor)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(settings.accentColor))
                        .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                })
                .accessibilityLabel("Create playlist")
                .padding(.trailing, 20)
                .padding(.bottom, 20 + barClearance)
            }
            .overlay {
                if showCreateDialog {
                    CreatePlaylistDialog(
                        isPresented: $showCreateDialog,
                        onCreated: { await loadContent() }
                    )
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: showCreateDialog)
            .task {
                await loadContent()
                await accountState.restoreSession()
                await accountState.fetchAccountInfo()
                // Solo si hace tiempo que no se sincroniza (antes se forzaba una sincronizacion completa
                // cada vez que se entraba en Biblioteca). Para forzarla, tirar de la lista hacia abajo.
                Task {
                    await SyncBridge.checkAndSyncIfStale()
                    await loadContent()
                }
            }
            .task {
                // Solo el numero de descargas: no se redibuja la Biblioteca con cada progreso.
                for await count in DownloadManager.shared.$persistedDownloadCount.values {
                    downloadCount = count
                }
            }
            .onChange(of: router.libraryFilterRequest) { _, request in
                applyFilterRequest(request)
            }
            .onAppear { applyFilterRequest(router.libraryFilterRequest) }
            .task(id: isLoading) {
                guard !isLoading else { return }
                await ImagePreloader.shared.preload(thumbnailURLsToPreload())
            }
            .destructiveConfirm(
                "Delete Playlist",
                isPresented: .init(
                    get: { playlistToDelete != nil },
                    set: { if !$0 { playlistToDelete = nil } }
                ),
                message: Text("Are you sure you want to delete \"\(playlistToDelete?.name ?? "")\"?"),
                confirmTitle: "Delete"
            ) {
                if let p = playlistToDelete {
                    Task { await deletePlaylist(p) }
                }
            }
        }
    }

    /// Las miniaturas de todo lo que hay en la Biblioteca (separado del cuerpo para que compile rapido en cualquier Xcode).
    private func thumbnailURLsToPreload() -> [URL] {
        var strings: [String?] = []
        strings += playlists.map { $0.thumbnailUrl }
        strings += albums.map { $0.thumbnailUrl }
        strings += artists.map { $0.thumbnailUrl }
        strings += podcasts.map { $0.thumbnailUrl }
        return strings.compactMap { $0 }.compactMap { URL(string: $0) }
    }

    // MARK: - Filter Bar

    private var filterBar: some View {
        FilterChipBar(
            items: LibraryFilter.allCases,
            id: \.self,
            title: \.rawValue,
            isSelected: { selectedFilter == $0 },
            onTap: { filter in
                selectedFilter = selectedFilter == filter ? nil : filter
            }
        )
    }

    // MARK: - Feed Content

    @ViewBuilder
    private var feedContent: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                filterBar

                switch selectedFilter {
                case .playlists:
                    playlistsSection
                case .albums:
                    if !albums.isEmpty { albumsSection }
                case .artists:
                    if !artists.isEmpty { artistsSection }
                case .podcasts:
                    podcastsSection
                case nil:
                    playlistsSection
                    if !albums.isEmpty { albumsSection }
                    if !artists.isEmpty { artistsSection }
                    if !podcasts.isEmpty { podcastsSection }
                }
            }
        }
        .scrollIndicators(.automatic)
        .miniPlayerTracksScroll()
        // Solo sobre la lista (no sobre toda la pantalla): asi el logo sale debajo de la cabecera y no junto al titulo.
        .sonarRefreshable {
            await loadContent()
            // La sincronizacion completa con YouTube tarda (10 s o mas): sigue en segundo plano y el logo
            // se quita en cuanto estan los datos guardados.
            if SyncBridge.beginBackgroundFullSync() {
                Task {
                    await SyncBridge.forceFullSync()
                    SyncBridge.endBackgroundFullSync()
                    await loadContent()
                }
            }
            try? await Task.sleep(for: .milliseconds(600))
        }
    }

    // MARK: - Playlists (Auto + User)

    private var playlistsSection: some View {
        librarySection(title: "Playlists", count: playlists.count) {
            ForEach(autoPlaylists) { info in
                autoPlaylistCell(info: info)
                    .pressable(
                        onTap: { openAutoPlaylist(info) },
                        // La lista del partido no tiene menu: el de las otras tarjetas trabaja con las canciones guardadas en el movil.
                        onLongPress: { if info.id != "match", info.id != "year" { autoMenu = info } }
                    )
            }

            ForEach(playlists, id: \.id) { playlist in
                itemCell(
                    url: playlist.thumbnailUrl,
                    title: ServerText.localize(playlist.name),
                    subtitle: playlistSongCounts[playlist.id].map { CountText.songs($0) }
                )
                .pressableItem(
                    .playlist(PlaylistItem(entity: playlist)),
                    onTap: {
                        // Las listas propias (sin sincronizar) se abren sin red; las de YouTube Music necesitan conexion.
                        if playlist.browseId == nil || NetworkMonitor.shared.requireConnection() {
                            router.libraryPath.append(DetailRoute.playlist(playlistId: playlist.id))
                        }
                    },
                    onNavigate: { router.libraryPath.append($0) },
                    onDelete: playlist.isEditable ? { playlistToDelete = playlist } : nil
                )
            }
        }
        .sheet(item: $autoMenu) { info in
            AutoPlaylistMenuSheet(info: info)
        }
    }

    /// "Tus nuevos episodios" y "Episodios guardados": listas de YouTube Music con episodios de varios podcasts.
    private var episodeLists: [AutoPlaylistInfo] {
        [
            AutoPlaylistInfo(
                id: "newEpisodes", title: "Your New Episodes", icon: "sparkles.rectangle.stack.fill",
                subtitle: nil, route: nil, detailRoute: .podcast(browseId: "VLRDPN")
            ),
            AutoPlaylistInfo(
                id: "savedEpisodes", title: "Saved Episodes", icon: "bookmark.fill",
                subtitle: nil, route: nil, detailRoute: .podcast(browseId: "VLSE")
            )
        ]
    }

    private func openAutoPlaylist(_ info: AutoPlaylistInfo) {
        if let detailRoute = info.detailRoute {
            router.libraryPath.append(detailRoute)
        } else if let route = info.route {
            router.libraryPath.append(DetailRoute.autoPlaylist(route))
        }
    }

    // MARK: - Artists

    private var artistsSection: some View {
        librarySection(title: "Artists", count: artists.count) {
            ForEach(artists, id: \.id) { artist in
                artistCell(
                    url: artist.thumbnailUrl,
                    name: artist.name
                )
                .pressableItem(
                    .artist(ArtistItem(entity: artist)),
                    onTap: {
                        if NetworkMonitor.shared.requireConnection() {
                            router.libraryPath.append(DetailRoute.artist(browseId: artist.id))
                        }
                    },
                    onNavigate: { router.libraryPath.append($0) }
                )
            }
        }
    }

    // MARK: - Albums

    private var albumsSection: some View {
        librarySection(title: "Albums", count: albums.count) {
            ForEach(albums, id: \.id) { album in
                itemCell(
                    url: album.thumbnailUrl,
                    title: album.title,
                    subtitle: album.songCount > 0 ? CountText.songs(album.songCount) : nil
                )
                .pressableItem(
                    .album(AlbumItem(entity: album)),
                    onTap: {
                        if NetworkMonitor.shared.requireConnection() {
                            router.libraryPath.append(DetailRoute.album(browseId: album.id))
                        }
                    },
                    onNavigate: { router.libraryPath.append($0) }
                )
            }
        }
    }

    // MARK: - Podcasts

    private var podcastsSection: some View {
        librarySection(title: "Podcasts", count: podcasts.count) {
            // Como en YouTube Music: arriba, las dos listas de episodios sueltos.
            ForEach(episodeLists) { info in
                autoPlaylistCell(info: info)
                    .pressable(onTap: { openAutoPlaylist(info) })
            }

            ForEach(podcasts, id: \.id) { podcast in
                itemCell(
                    url: podcast.thumbnailUrl,
                    title: podcast.name,
                    subtitle: nil
                )
                .pressableItem(
                    .podcast(PodcastItem(
                        browseId: podcast.id,
                        title: ServerText.localize(podcast.name),
                        author: nil,
                        thumbnailUrl: podcast.thumbnailUrl
                    )),
                    onTap: {
                        if NetworkMonitor.shared.requireConnection() {
                            router.libraryPath.append(DetailRoute.podcast(browseId: podcast.id))
                        }
                    },
                    onNavigate: { router.libraryPath.append($0) }
                )
            }
        }
    }

    // MARK: - Components

    private func librarySection<Content: View>(
        title: String,
        count: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.sectionSpacing) {
            sectionTitle(title, count: count)

            LazyVGrid(columns: gridColumns, spacing: 16) {
                content()
            }
            .padding(.horizontal, DesignTokens.screenHPadding)
        }
        .padding(.bottom, 24)
    }

    private func sectionTitle(_ title: String, count: Int? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(LocalizedStringKey(title))
                .font(.title3)
                .fontWeight(.bold)
            Spacer()
            if let count {
                Text("\(count)")
                    .font(.callout)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, DesignTokens.screenHPadding)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func autoPlaylistCell(info: AutoPlaylistInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(autoPlaylistGradient(for: info))
                    .aspectRatio(1, contentMode: .fill)
                Image(systemName: info.icon)
                    .font(.largeTitle)
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)

            Text(LocalizedStringKey(info.title))
                .lineLimit(1)
                .font(.callout)
            if let subtitle = info.subtitle {
                Text(LocalizedStringKey(subtitle))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    /// Cada lista automatica con su color (rosa, azul, ambar...): ya no son todas del color de acento, que en el modo neutro es gris.
    private func autoPlaylistGradient(for info: AutoPlaylistInfo) -> LinearGradient {
        switch info.id {
        case "year":
            return LinearGradient(
                colors: [SonarPalette.purple, SonarPalette.pink, SonarPalette.coral],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case "liked": return SonarPalette.gradient(SonarPalette.pink)
        case "downloads": return SonarPalette.gradient(SonarPalette.blue)
        case "top100": return SonarPalette.gradient(SonarPalette.amber)
        case "match": return SonarPalette.gradient(SonarPalette.green)
        default: return SonarPalette.gradient(SonarPalette.color(for: info.id))
        }
    }

    private func itemCell(url: String?, title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImageView(url: url)
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(title).lineLimit(1).font(.callout)
            if let subtitle {
                Text(subtitle).font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private func artistCell(url: String?, name: String) -> some View {
        VStack(spacing: 8) {
            AsyncImageView(url: url)
                .frame(width: 120, height: 120)
                .clipShape(Circle())
            Text(name).lineLimit(1).font(.callout)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Loading Skeleton

    private var librarySkeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ShimmerChips(count: 4, width: 88)

                ForEach(0..<2, id: \.self) { _ in
                    ShimmerSectionTitle(width: 130)
                        .padding(.top, 8)
                        .padding(.bottom, 4)

                    LazyVGrid(columns: gridColumns, spacing: 16) {
                        ForEach(0..<6, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 6) {
                                ShimmerFill(radius: 12)
                                    .aspectRatio(1, contentMode: .fit)
                                ShimmerBlock(width: 110, height: 15, radius: 4)
                                ShimmerBlock(width: 70, height: 12, radius: 4)
                            }
                        }
                    }
                    .padding(.horizontal, DesignTokens.screenHPadding)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Data Loading

    private func loadContent() async {
        let started = Date()
        defer { DiagLog.event("carga", "biblioteca: datos locales en \(Int(Date().timeIntervalSince(started) * 1000)) ms", important: true) }
        do {
            async let artistsFetch = DatabaseService.shared.fetchAll(
                ArtistEntity.self,
                sql: "SELECT * FROM artist WHERE bookmarked_at IS NOT NULL ORDER BY name LIMIT 50"
            )
            async let playlistsFetch = DatabaseService.shared.fetchAll(
                PlaylistEntity.self,
                sql: "SELECT * FROM playlist WHERE bookmarked_at IS NOT NULL ORDER BY name LIMIT 50"
            )
            async let albumsFetch = DatabaseService.shared.fetchAllAlbums()
            async let podcastsFetch = DatabaseService.shared.fetchAllPodcasts()
            async let countFetch = DatabaseService.shared.fetchAllLikedSongCount()
            artists = try await artistsFetch
            playlists = try await playlistsFetch
            albums = try await albumsFetch
            podcasts = try await podcastsFetch
            likedSongCount = try await countFetch

            let rows: [(String, Int)] = try await DatabaseService.shared.read { db in
                try Row.fetchAll(
                    db,
                    sql: "SELECT playlist_id, COUNT(*) as cnt "
                        + "FROM playlist_song_map "
                        + "WHERE EXISTS (SELECT 1 FROM song WHERE id = song_id) "
                        + "GROUP BY playlist_id"
                )
                .map { ($0["playlist_id"] as String, $0["cnt"] as Int) }
            }
            playlistSongCounts = Dictionary(uniqueKeysWithValues: rows)

            isLoading = false
        } catch {
            Log.libraryView.error("Failed to load: \(error)")
            isLoading = false
        }
    }

    private func deletePlaylist(_ playlist: PlaylistEntity) async {
        do {
            try await SyncBridge.mutations.deletePlaylist(playlistId: playlist.id)
            await loadContent()
        } catch {
            Log.libraryView.error("Failed to delete playlist: \(error)")
        }
    }
}

// MARK: - Create Playlist Dialog

struct CreatePlaylistDialog: View {
    @Environment(SettingsStore.self) private var settings
    @Binding var isPresented: Bool
    let onCreated: () async -> Void

    @State private var name = ""
    @State private var syncWithYouTube = false
    @State private var isCreating = false
    @State private var error: Error?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text("New Playlist")
                .font(.title3)
                .fontWeight(.bold)
                .padding(.top, 24)
                .padding(.bottom, 20)

            TextField("Playlist name", text: $name)
                .font(.body)
                .focused($isFocused)
                .padding(.horizontal, DesignTokens.screenHPadding)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.systemGray6))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isFocused ? settings.accentColor : Color(.systemGray4), lineWidth: 1)
                )
                .autocorrectionDisabled()
                .padding(.horizontal, 24)
                .padding(.bottom, 20)

            // Sync toggle
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync playlist")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Text("Syncs with your YouTube Music account. This cannot be changed later.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(2)
                }

                Spacer(minLength: 12)

                Toggle("", isOn: $syncWithYouTube)
                    .labelsHidden()
                    .tint(settings.toggleTint)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)

            if let error {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                    Text(error.localizedDescription)
                        .font(.caption)
                }
                .foregroundColor(.red)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }

            Divider()
                .padding(.bottom, 4)

            HStack(spacing: 12) {
                                Button(action: { isPresented = false }, label: {
                    Text("Cancel")
                        .font(.body.weight(.medium))
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.systemGray6))
                        )
                })
                .buttonStyle(PressableButtonStyle())

                Button(action: {
                    guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    Task {
                        isCreating = true
                        do {
                            try await createPlaylist()
                            await onCreated()
                            isPresented = false
                        } catch {
                            self.error = error
                        }
                        isCreating = false
                    }
                }, label: {
                    HStack(spacing: 6) {
                        if isCreating {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.8)
                        }
                        Text("Create")
                            .font(.body.weight(.semibold))
                    }
                    .foregroundColor(settings.accentOnColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(name.trimmingCharacters(in: .whitespaces).isEmpty ? settings.accentColor.opacity(0.4) : settings.accentColor)
                    )
                })
                .buttonStyle(PressableButtonStyle())
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isCreating)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .frame(width: 320)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 30, y: 10)
        .onTapGesture { }
        .onAppear { isFocused = true }
    }

    private func createPlaylist() async throws {
        let title = name.trimmingCharacters(in: .whitespaces)
        if syncWithYouTube {
            _ = try await SyncBridge.mutations.createPlaylist(title: title)
        } else {
            let id = UUID().uuidString
            let entity = PlaylistEntity(
                id: id,
                browseId: nil,
                name: title,
                thumbnailUrl: nil,
                isEditable: true,
                bookmarkedAt: Date(),
                remoteSongCount: 0
            )
            try await DatabaseService.shared.insert(entity)
        }
    }
}

// MARK: - AutoPlaylist Info

struct AutoPlaylistInfo: Identifiable {
    let id: String
    let title: String
    let icon: String
    let subtitle: String?
    let route: AutoPlaylistRoute?
    var detailRoute: DetailRoute?
}
