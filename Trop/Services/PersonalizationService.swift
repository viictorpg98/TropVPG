//
//  PersonalizationService.swift
//  Trop
//
//  Created by 686udjie on 01/07/2026.
//

import Foundation

actor PersonalizationService {
    nonisolated static let shared = PersonalizationService()
    private let db = DatabaseService.shared

    private var enrichmentTasks: [Task<Void, Never>] = []

    // Lo que se vuelve a pedir a YouTube sin necesidad: una radio (1,6 MB cada una) y las secciones de Inicio que dependen de
    // ellas. Se guardan un rato (10 min las radios, 30 las secciones).
    private typealias RadioResult = (songs: [SongItem], currentIndex: Int, chips: [QueueChip])
    private var radioCache: [String: (date: Date, value: RadioResult)] = [:]
    private var dailyDiscoverCache: (date: Date, section: HomeSection)?
    private var similarCache: (date: Date, sections: [HomeSection])?

    // MARK: - Phase 1: Local sections (fast, load immediately)

    /// Las ultimas Selecciones rapidas (para refrescar sus datos sin elegir otras).
    private var lastQuickPicks: [SongItem] = []

    /// Con el algoritmo de "Para ti" (lo que mas escuchas y descubrimiento, sin dormir). Sin historial todavia: tus "Me gusta" al azar, como antes.
    func buildQuickPicks(limit: Int = 12) async -> HomeSection {
        let own = await ParaTiMix.picks(count: max(limit, 1), awaitRadios: false, avoidRecent: true)
        if own.count >= 5 {
            lastQuickPicks = own
            return .quickPicks(items: own.map { YTItem.song($0) })
        }
        guard let songs = try? await db.fetchLikedSongs(), !songs.isEmpty else {
            return .quickPicks(items: [])
        }
        let picked = songs.shuffled().prefix(max(limit, 1))
        let initialItems = picked.toSongItems().map(YTItem.song)
        let section = HomeSection.quickPicks(items: Array(initialItems))
        let task = Task { [weak self] in
            guard let self else { return }
            await self.enrichLikedSongs(songs: Array(picked))
        }
        recordEnrichment(task)
        return section
    }

    /// Las mismas canciones de Selecciones rapidas (sin elegir otras al azar), con los datos que se hayan completado despues.
    func buildQuickPicks(ids: [String]) async -> HomeSection {
        if !lastQuickPicks.isEmpty {
            let byOwnId = Dictionary(lastQuickPicks.map { ($0.videoId, $0) }, uniquingKeysWith: { first, _ in first })
            let ordered = ids.compactMap { byOwnId[$0] }
            if !ordered.isEmpty { return .quickPicks(items: ordered.map { YTItem.song($0) }) }
        }
        guard let songs = try? await db.fetchLikedSongs(), !songs.isEmpty else {
            return .quickPicks(items: [])
        }
        let byId = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = ids.compactMap { byId[$0] }
        return .quickPicks(items: ordered.toSongItems().map(YTItem.song))
    }

    func buildKeepListening() async -> HomeSection {
        var items: [YTItem] = []
        var recentSongs: [SongEntity] = []

        if let fetched = try? await db.fetchRecentSongs(days: 30, limit: 12) {
            recentSongs = fetched
            for song in fetched where items.count < 12 {
                items.append(.song(SongItem(entity: song)))
            }
        }

        if let albums = try? await db.fetchAlbums(limit: 4) {
            for album in albums where items.count < 16 {
                items.append(.album(AlbumItem(entity: album)))
            }
        }

        if let artists = try? await db.fetchArtists(limit: 4) {
            for artist in artists where items.count < 20 {
                items.append(.artist(ArtistItem(entity: artist)))
            }
        }

        let section = HomeSection.keepListening(items: items)
        let task = Task { [weak self] in
            guard let self else { return }
            await self.enrichLikedSongs(songs: recentSongs)
        }
        recordEnrichment(task)
        return section
    }

    private func enrichLikedSongs(songs: [SongEntity]) async {
        for entity in songs where entity.title.isEmpty {
            guard let metadata = try? await fetchSongMetadata(videoId: entity.id),
                  !metadata.title.isEmpty else { continue }
            let enriched = SongEntity(sync: SyncSong.merging(entity.toSync(), with: metadata))
            try? await db.save(enriched)
        }
    }

    func buildForgottenFavorites() async -> HomeSection {
        guard let songs = try? await db.fetchForgottenFavorites(days: 60, limit: 20), !songs.isEmpty else {
            return .forgottenFavorites(items: [])
        }
        let initialItems = songs.toSongItems().map(YTItem.song)
        let section = HomeSection.forgottenFavorites(items: initialItems)
        let task = Task { [weak self] in
            guard let self else { return }
            await self.enrichForgottenFavorites()
        }
        recordEnrichment(task)
        return section
    }

    private func enrichForgottenFavorites() async {
        guard let songs = try? await db.fetchForgottenFavorites(days: 60, limit: 20) else { return }
        let toEnrich = songs.filter { $0.title.isEmpty }.prefix(3)
        guard !toEnrich.isEmpty else { return }
        var didEnrich = false
        for entity in toEnrich {
            guard let metadata = try? await fetchSongMetadata(videoId: entity.id),
                  !metadata.title.isEmpty else { continue }
            let enriched = SongEntity(sync: SyncSong.merging(entity.toSync(), with: metadata))
            try? await db.save(enriched)
            didEnrich = true
        }
        if didEnrich {
            await MainActor.run {
                NotificationCenter.default.post(name: .personalizationDataUpdated, object: nil)
            }
        }
    }

    // MARK: - Phase 2: API-based sections (load in background)

    func buildAccountPlaylists() async -> HomeSection {
        guard await isLoggedIn() else { return .accountPlaylists(items: []) }
        do {
            let json = try await YouTubeRead.browse(browseId: "FEmusic_liked_playlists")
            let playlists = LibraryBrowseParser.parsePlaylists(from: json)
            let items = playlists.map {
                YTItem.playlist(PlaylistItem(
                    id: $0.browseId, title: $0.title,
                    author: nil, thumbnailUrl: $0.thumbnailUrl,
                    songCount: $0.songCount
                ))
            }
            return .accountPlaylists(items: items)
        } catch {
            return .accountPlaylists(items: [])
        }
    }

    func buildDailyDiscover() async -> HomeSection {
        if let cached = dailyDiscoverCache, Date().timeIntervalSince(cached.date) < 1800 { return cached.section }
        guard await isLoggedIn() else { return .dailyDiscover(items: []) }
        guard let likedSongs = try? await db.fetchLikedSongs(), !likedSongs.isEmpty else {
            return .dailyDiscover(items: [])
        }

        let seeds = likedSongs.shuffled().prefix(3)
        var seenIds = Set<String>()
        var discovered: [YTItem] = []

        for song in seeds {
            guard discovered.count < 10 else { break }
            guard let radio = try? await fetchRadio(videoId: song.id),
                  !radio.songs.isEmpty else { continue }
            let related = radio.songs.map { YTItem.song($0) }
            for item in related {
                if let videoId = item.videoId, !seenIds.contains(videoId) {
                    seenIds.insert(videoId)
                    discovered.append(item)
                }
                if discovered.count >= 10 { break }
            }
        }

        let section = HomeSection.dailyDiscover(items: discovered)
        if !discovered.isEmpty { dailyDiscoverCache = (Date(), section) }
        return section
    }

    func buildSimilarRecommendations() async -> [HomeSection] {
        if let cached = similarCache, Date().timeIntervalSince(cached.date) < 1800 { return cached.sections }
        guard await isLoggedIn() else { return [] }
        guard let topArtists = try? await db.fetchArtists(limit: 3), !topArtists.isEmpty else {
            return []
        }

        var sections: [HomeSection] = []
        for artist in topArtists.prefix(3) {
            guard sections.count < 3 else { break }
            guard let related = await artistPage(artist.id),
                  let items = parseRelatedItems(from: related), !items.isEmpty else { continue }
            let title = String(
                format: NSLocalizedString("Similar to %@", comment: "Similar artist section title"),
                artist.name
            )
            sections.append(.similarRecommendation(items: items, title: title))
        }
        if !sections.isEmpty { similarCache = (Date(), sections) }
        return sections
    }

    func buildFromTheCommunity() async -> HomeSection {
        guard await isLoggedIn() else { return .fromTheCommunity(items: []) }
        guard let topArtists = try? await db.fetchArtists(limit: 3), !topArtists.isEmpty else {
            return .fromTheCommunity(items: [])
        }

        var seenIds = Set<String>()
        var communityPlaylists: [YTItem] = []

        for artist in topArtists {
            guard communityPlaylists.count < 5 else { break }
            guard let json = await artistPage(artist.id) else { continue }
            let playlists = LibraryBrowseParser.extractCommunityPlaylists(from: json)
            for playlist in playlists {
                let pid = LibraryBrowseParser.normalizePlaylistId(playlist.browseId)
                guard !seenIds.contains(pid) else { continue }
                seenIds.insert(pid)
                communityPlaylists.append(.playlist(PlaylistItem(
                    id: pid, title: playlist.title,
                    author: nil, thumbnailUrl: playlist.thumbnailUrl,
                    songCount: playlist.songCount
                )))
                if communityPlaylists.count >= 5 { break }
            }
        }

        return .fromTheCommunity(items: communityPlaylists)
    }

    // MARK: - Helpers

    private var artistPageTasks: [String: (date: Date, task: Task<[String: Any]?, Never>)] = [:]

    /// "Parecido a..." y "De la comunidad" necesitan la pagina de los mismos artistas y se piden a la vez:
    /// se pide una sola vez y se comparte (durante dos minutos).
    private func artistPage(_ id: String) async -> [String: Any]? {
        artistPageTasks = artistPageTasks.filter { Date().timeIntervalSince($0.value.date) < 120 }
        if let entry = artistPageTasks[id] { return await entry.task.value }
        let task = Task { try? await YouTubeRead.browse(browseId: id) }
        artistPageTasks[id] = (Date(), task)
        return await task.value
    }

    /// Tracks a background enrichment task so `drainEnrichments()` can
    /// wait for it to complete.
    private func recordEnrichment(_ task: Task<Void, Never>) {
        enrichmentTasks.append(task)
        Task { [weak self] in
            await task.value
            await self?.removeEnrichment(task)
        }
    }

    private func removeEnrichment(_ task: Task<Void, Never>) {
        enrichmentTasks.removeAll { $0 == task }
    }

    /// Awaits all in-flight background enrichment tasks. Use this before
    /// re-reading derived state so the next query sees freshly-saved data.
    func drainEnrichments() async {
        let tasks = enrichmentTasks
        for task in tasks { await task.value }
    }

    private func fetchSongMetadata(videoId: String) async throws -> SongMetadata? {
        let json: [String: Any]
        do {
            json = try await YouTubeRead.player(videoId: videoId)
        } catch {
            return nil
        }
        guard let videoDetails = json["videoDetails"] as? [String: Any] else { return nil }
        let title = videoDetails["title"] as? String ?? ""
        let author = videoDetails["author"] as? String
        if let views = (videoDetails["viewCount"] as? String).flatMap({ Int64($0) }) { PlayCountStore.note(views, for: videoId, onlyIfMissing: true) }
        let lengthSeconds = videoDetails["lengthSeconds"] as? String
        let duration = lengthSeconds.flatMap { Int($0) } ?? 0
        var thumbnailUrl: String?
        if let thumbs = videoDetails["thumbnail"] as? [String: Any],
           let list = thumbs["thumbnails"] as? [[String: Any]] {
            thumbnailUrl = list.last?["url"] as? String
        }
        guard !title.isEmpty else { return nil }
        return SongMetadata(title: title, artistName: author, thumbnailUrl: thumbnailUrl, duration: duration, albumName: nil)
    }

    private func isLoggedIn() async -> Bool {
        let store = CookieStore()
        return await store.isLoggedIn()
    }

    func fetchRadio(videoId: String) async throws -> (songs: [SongItem], currentIndex: Int, chips: [QueueChip]) {
        try await fetchRadio(videoId: videoId, options: .default)
    }

    /// `playlistId`: la radio de uno de los botones de la cola (Familiar, Descubrir...); sin el, la radio normal.
    func fetchRadio(
        videoId: String,
        options: RadioOptions,
        playlistId: String? = nil
    ) async throws -> (songs: [SongItem], currentIndex: Int, chips: [QueueChip]) {
        let playlistId = playlistId ?? "RDAMVM\(videoId)"
        let cacheKey = "\(videoId)|\(playlistId)|\(options.style.rawValue)|\(options.limit)|\(options.allowExplicit)|\(HiddenArtists.shared.all.count)"
        // Se guarda la lista sin ordenar por gustos: asi una cancion que acabas de saltar no vuelve desde la cache.
        if let cached = radioCache[cacheKey], Date().timeIntervalSince(cached.date) < 600 {
            return try arranged(cached.value, seed: videoId, limit: options.limit)
        }
        let json = try await YouTubeRead.next(videoId: videoId, playlistId: playlistId)
        let panel = try extractPlaylistPanel(from: json)
        var songs: [(SongItem, Bool)] = []
        for entry in panel.contents {
            guard songs.count < 50 else { break }
            if let parsed = panelEntry(entry, seedId: videoId) { songs.append((parsed.song, parsed.selected)) }
        }
        guard !songs.isEmpty else { throw NSError(domain: "fetchRadio", code: 1, userInfo: [:]) }
        let currentIndex = songs.firstIndex(where: { $0.1 }) ?? 0
        var resultSongs = songs.map(\.0)
        if let automixItems = await tryResolveAutomix(from: panel, seedId: videoId) {
            let deduped = automixItems.filter { a in !resultSongs.contains(where: { $0.videoId == a.videoId }) }
            resultSongs += deduped
        }
        switch options.style {
        case .similar:
            break
        case .variety:
            if resultSongs.count > 2 {
                let head = Array(resultSongs.prefix(2))
                let tail = Array(resultSongs.dropFirst(2)).shuffled()
                resultSongs = head + tail
            }
        case .deepCuts:
            if resultSongs.count > 5 {
                resultSongs = Array(resultSongs.dropFirst(3))
            }
        }
        if !options.allowExplicit {
            resultSongs = resultSongs.filter { !$0.isExplicit }
        }
        // Los artistas ocultos no salen en las radios (salvo la cancion de la que parte).
        resultSongs = resultSongs.filter { $0.videoId == videoId || !HiddenArtists.shared.isHidden($0) }
        guard !resultSongs.isEmpty else { throw NSError(domain: "fetchRadio", code: 1, userInfo: [:]) }
        let unsorted: RadioResult = (resultSongs, currentIndex, panel.chips)
        radioCache[cacheKey] = (Date(), unsorted)
        if radioCache.count > 24 {
            let oldest = radioCache.sorted { $0.value.date < $1.value.date }.prefix(radioCache.count - 24).map { $0.key }
            for key in oldest { radioCache.removeValue(forKey: key) }
        }
        return try arranged(unsorted, seed: videoId, limit: options.limit)
    }

    /// Ordena la radio por lo que sabemos de tus gustos (ver RadioMemory.demoteStale) y la corta al tamaño pedido.
    private func arranged(_ raw: RadioResult, seed: String, limit: Int) throws -> RadioResult {
        let keeping = raw.songs.firstIndex(where: { $0.videoId == seed }).map { $0 + 1 } ?? min(raw.currentIndex + 1, raw.songs.count)
        let demotion = RadioMemory.demoteStale(raw.songs, keeping: keeping)
        if demotion.demoted > 0 {
            PlaybackReport.record("radio de YouTube de \(seed): \(demotion.demoted) de \(raw.songs.count) canciones bajan o no se proponen")
        }
        let songs = Array(demotion.songs.prefix(max(1, limit)))
        guard !songs.isEmpty else { throw NSError(domain: "fetchRadio", code: 1, userInfo: [:]) }
        return (songs, min(raw.currentIndex, songs.count - 1), raw.chips)
    }

    /// Las canciones de una mezcla de YouTube (el boton "Mix" de un artista): se piden como las radios, por `next`.
    func fetchMix(playlistId: String, videoId: String?) async throws -> [SongItem] {
        let json = try await YouTubeRead.next(videoId: videoId, playlistId: playlistId)
        let panel = try extractPlaylistPanel(from: json)
        return panel.contents
            .compactMap { panelEntry($0, seedId: videoId ?? "")?.song }
            .filter { !HiddenArtists.shared.isHidden($0) }
    }

    private struct PlaylistPanel {
        let contents: [[String: Any]]
        let chips: [QueueChip]
    }

    private func extractPlaylistPanel(from json: [String: Any]) throws -> PlaylistPanel {
        guard let contents = json["contents"] as? [String: Any],
              let singleColumn = contents["singleColumnMusicWatchNextResultsRenderer"] as? [String: Any],
              let tabbed = singleColumn["tabbedRenderer"] as? [String: Any],
              let watchNext = tabbed["watchNextTabbedResultsRenderer"] as? [String: Any],
              let tabs = watchNext["tabs"] as? [[String: Any]],
              let firstTab = tabs.first,
              let tabRenderer = firstTab["tabRenderer"] as? [String: Any],
              let content = tabRenderer["content"] as? [String: Any],
              let queueRenderer = content["musicQueueRenderer"] as? [String: Any],
              let queueContent = queueRenderer["content"] as? [String: Any],
              let playlistPanel = queueContent["playlistPanelRenderer"] as? [String: Any],
              let panelContents = playlistPanel["contents"] as? [[String: Any]] else {
            throw NSError(domain: "fetchRadio", code: 2, userInfo: [:])
        }
        return PlaylistPanel(contents: panelContents, chips: Self.queueChips(in: queueRenderer))
    }

    /// Los botones de la cola que YouTube manda con la radio: cada uno trae la orden de pedir la radio con otro caracter.
    private static func queueChips(in queueRenderer: [String: Any]) -> [QueueChip] {
        guard let subHeader = queueRenderer["subHeaderChipCloud"] as? [String: Any],
              let cloud = subHeader["chipCloudRenderer"] as? [String: Any],
              let chips = cloud["chips"] as? [[String: Any]] else { return [] }
        return chips.compactMap { chip -> QueueChip? in
            guard let renderer = chip["chipCloudChipRenderer"] as? [String: Any],
                  let title = InnerTubeJSON.runsText(renderer["text"] as? [String: Any]), !title.isEmpty else { return nil }
            let endpoint = renderer["navigationEndpoint"] as? [String: Any]
            let update = endpoint?["queueUpdateCommand"] as? [String: Any]
            let fetch = update?["fetchContentsCommand"] as? [String: Any]
            let watch = fetch?["watchEndpoint"] as? [String: Any]
            return QueueChip(
                title: title,
                playlistId: watch?["playlistId"] as? String,
                params: watch?["params"] as? String
            )
        }
    }

    /// Un elemento de la lista de reproduccion. Si trae version de audio y de video (elemento "envoltorio"), se elige la de
    /// audio, como hace YouTube Music por defecto; la cancion de la que parte la radio se conserva tal cual.
    private func panelEntry(_ entry: [String: Any], seedId: String) -> (song: SongItem, selected: Bool)? {
        if let renderer = entry["playlistPanelVideoRenderer"] as? [String: Any],
           let song = parsePlaylistPanelVideoRenderer(renderer) {
            return (song, renderer["selected"] as? Bool ?? false)
        }
        guard let wrapper = entry["playlistPanelVideoWrapperRenderer"] as? [String: Any] else { return nil }
        var renderers: [[String: Any]] = []
        if let primary = (wrapper["primaryRenderer"] as? [String: Any])?["playlistPanelVideoRenderer"] as? [String: Any] {
            renderers.append(primary)
        }
        for counterpart in (wrapper["counterpart"] as? [[String: Any]]) ?? [] {
            if let renderer = (counterpart["counterpartRenderer"] as? [String: Any])?["playlistPanelVideoRenderer"] as? [String: Any] {
                renderers.append(renderer)
            }
        }
        let parsed = renderers.compactMap { renderer in
            parsePlaylistPanelVideoRenderer(renderer).map { ($0, renderer["selected"] as? Bool ?? false) }
        }
        let chosen = parsed.first(where: { $0.0.videoId == seedId })
            ?? parsed.first(where: { $0.0.musicVideoType == "MUSIC_VIDEO_TYPE_ATV" })
            ?? parsed.first
        guard let chosen else { return nil }
        return (chosen.0, parsed.contains { $0.1 })
    }

    private func tryResolveAutomix(from panel: PlaylistPanel, seedId: String) async -> [SongItem]? {
        guard let lastEntry = panel.contents.last,
              let automix = lastEntry["automixPreviewVideoRenderer"] as? [String: Any],
              let content = automix["content"] as? [String: Any],
              let autoRenderer = content["automixPlaylistVideoRenderer"] as? [String: Any],
              let navEndpoint = autoRenderer["navigationEndpoint"] as? [String: Any],
              let watchPlaylist = navEndpoint["watchPlaylistEndpoint"] as? [String: Any],
              let playlistId = watchPlaylist["playlistId"] as? String else { return nil }
        let autoVideoId = watchPlaylist["videoId"] as? String
        guard let autoJson = try? await YouTubeRead.next(videoId: autoVideoId, playlistId: playlistId),
              let autoPanel = try? extractPlaylistPanel(from: autoJson) else { return nil }
        var songs: [SongItem] = []
        for entry in autoPanel.contents {
            guard songs.count < 50 else { break }
            if let parsed = panelEntry(entry, seedId: seedId) { songs.append(parsed.song) }
        }
        return songs.isEmpty ? nil : songs
    }

    private func parsePlaylistPanelVideoRenderer(_ renderer: [String: Any]) -> SongItem? {
        guard let vid = renderer["videoId"] as? String else { return nil }
        let title = InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? "Unknown"
        let bylineRuns = InnerTubeJSON.rawRuns(renderer["longBylineText"] as? [String: Any] ?? renderer["shortBylineText"] as? [String: Any])
        let artists = parseArtists(from: bylineRuns)
        // El disco viene en la misma linea (un enlace MPREb_): se apunta solo para los gustos, sin cambiar la cancion.
        let release = bylineRuns.first { run in
            let endpoint = (run["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
            return (endpoint?["browseId"] as? String)?.hasPrefix("MPREb_") == true
        }
        if let album = release?["text"] as? String { TasteMemory.shared.noteAlbum(videoId: vid, name: album) }
        let thumbnail = InnerTubeJSON.nestedThumbnailURL(renderer)
        let duration = DurationFormat.parseRendererDuration(renderer)
        return SongItem(
            videoId: vid, title: title, artists: artists, duration: duration,
            thumbnailUrl: thumbnail, isExplicit: hasExplicitBadge(renderer), musicVideoType: VideoAvailability.rowMusicVideoType(renderer)
        )
    }

    private func parseArtists(from bylineRuns: [[String: Any]]) -> [YTArtist] {
        ArtistCredits.parse(runs: bylineRuns).map { YTArtist(name: $0.name, id: $0.browseId) }
    }

    private func parseRelatedItems(from json: [String: Any]) -> [YTItem]? {
        guard let sections = BrowseLens.browseSections(json) else { return nil }

        var items: [YTItem] = []
        for section in sections {
            guard let shelf = section["musicShelfRenderer"] as? [String: Any],
                  let contents = shelf["contents"] as? [[String: Any]] else { continue }
            for entry in contents {
                if items.count >= 10 { break }
                if let renderer = entry["musicResponsiveListItemRenderer"] as? [String: Any] {
                    if let song = SongItem.from(renderer) {
                        items.append(.song(song))
                    }
                }
            }
        }
        return items.isEmpty ? nil : items
    }
}
