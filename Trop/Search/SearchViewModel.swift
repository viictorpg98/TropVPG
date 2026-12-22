//
//  SearchViewModel.swift
//  Trop
//
//  Created by 686udjie on 03/07/2026.
//

import Foundation
import SwiftUI

/// Result ordering for the search screen.
enum SearchSort: String, CaseIterable {
    case relevant
    case date
    case recent
    case rating

    var title: String {
        switch self {
        case .relevant: return "Most Relevant"
        case .date: return "Date Released"
        case .recent: return "Recently Played"
        case .rating: return "Rating"
        }
    }
}
/// Drives the search screen.
///
/// Results belong to the last *submitted* query and stay visible until a
/// new submission replaces them.
@MainActor
@Observable
final class SearchViewModel {

    // MARK: - Phase

    enum Phase {
        /// Nothing submitted yet: recent searches / empty state.
        case idle
        /// Fetching results for the submitted query.
        case loading
        /// Showing results for the submitted query.
        case results
        /// Submitted query returned nothing.
        case noResults
        /// Submission failed.
        case failed
    }

    private(set) var phase: Phase = .idle

    // MARK: - Field & results

    /// Live text of the search field.
    var fieldText = "" {
        didSet {
            guard fieldText != oldValue else { return }
            handleFieldTextChange()
        }
    }

    /// Query whose results are currently held (if any).
    private(set) var submittedQuery = ""

    private(set) var results: [SearchSection] = []

    // MARK: - Local matches (populated per submission, for Library filter)

    var localSongs: [SongEntity] = []
    var localArtists: [ArtistEntity] = []
    var localAlbums: [AlbumEntity] = []
    var localPlaylists: [PlaylistEntity] = []

    // MARK: - Filtering & sorting

    var selectedSectionFilter: String? {
        didSet {
            guard selectedSectionFilter != oldValue else { return }
            startFilterIfNeeded()
        }
    }
    var isShowingLibrary = false

    // MARK: - Busqueda con filtro (Canciones, Albumes...): pide a YouTube Music SOLO ese tipo, con todas sus paginas

    struct FilterPage {
        var items: [YTItem] = []
        var continuation: String?
        var isLoading = false
        var loaded = false
    }

    private(set) var filterPages: [String: FilterPage] = [:]
    @ObservationIgnored private var filterTasks: [String: Task<Void, Never>] = [:]

    /// El `params` de la busqueda de YouTube Music para ese tipo de resultado (el mismo que usa ytmusicapi); `nil` si no hay filtro para esa seccion.
    static func searchFilter(for title: String) -> String? {
        let tail = "AWoMEA4QChADEAQQCRAF"
        switch title {
        case "Songs": return "EgWKAQII" + tail
        case "Videos": return "EgWKAQIQ" + tail
        case "Albums": return "EgWKAQIY" + tail
        case "Artists": return "EgWKAQIg" + tail
        case "Playlists", "Featured playlists", "Community playlists": return "Eg-KAQwIABAAGAAgACgBMABCAggBagoQBBADEAkQBRAK"
        case "Podcasts": return "EgWKAQJQ" + tail
        case "Episodes": return "EgWKAQJI" + tail
        default: return nil
        }
    }

    /// "Featured playlists" y "Community playlists" son la misma pestana: Playlists.
    static func canonicalFilterTitle(_ title: String) -> String {
        title == "Featured playlists" || title == "Community playlists" ? "Playlists" : title
    }

    private static func filterKey(_ title: String) -> String { canonicalFilterTitle(title) }

    /// `true` con una pestana elegida que se pide a YouTube (no con la de Biblioteca ni con una seccion sin filtro).
    var isNetworkFilterActive: Bool {
        guard !isShowingLibrary, let title = selectedSectionFilter else { return false }
        return Self.searchFilter(for: title) != nil
    }

    var activeFilterIsLoading: Bool {
        guard isNetworkFilterActive, let title = selectedSectionFilter else { return false }
        return filterPages[Self.filterKey(title)]?.isLoading ?? false
    }

    private func startFilterIfNeeded() {
        guard let title = selectedSectionFilter, !isShowingLibrary, let params = Self.searchFilter(for: title),
              !submittedQuery.isEmpty else { return }
        let key = Self.filterKey(title)
        if let page = filterPages[key], page.loaded || page.isLoading { return }
        loadFilterPage(params, key: key, continuation: nil)
    }

    /// Al llegar cerca del final de la lista, la pagina siguiente.
    func loadMoreIfNeeded(current item: YTItem) {
        guard isNetworkFilterActive, let title = selectedSectionFilter, let params = Self.searchFilter(for: title) else { return }
        let key = Self.filterKey(title)
        guard let page = filterPages[key], !page.isLoading, let token = page.continuation,
              let index = page.items.firstIndex(where: { $0.id == item.id }), index >= page.items.count - 6 else { return }
        loadFilterPage(params, key: key, continuation: token)
    }

    private func loadFilterPage(_ params: String, key: String, continuation: String?) {
        let query = submittedQuery
        var page = filterPages[key] ?? FilterPage()
        page.isLoading = true
        filterPages[key] = page
        filterTasks[key]?.cancel()
        filterTasks[key] = Task { [weak self] in
            do {
                let json = try await SearchService.shared.search(query: query, params: params, continuation: continuation)
                guard let self, query == self.submittedQuery else { return }
                let parsed = SearchParser.parseFilterPage(from: json)
                var page = self.filterPages[key] ?? FilterPage()
                // El "mejor resultado" de la primera pagina tambien es del filtro: a veces es la unica vez que sale lo buscado.
                let found = continuation == nil ? Self.addingCard(parsed.card, to: parsed.items, key: key) : parsed.items
                var seen = Set(page.items.map(\.id))
                page.items += found.filter { seen.insert($0.id).inserted }
                page.continuation = parsed.continuation
                page.isLoading = false
                page.loaded = true
                self.filterPages[key] = page
                PlaybackReport.record("busqueda \"\(query)\": \(key) +\(parsed.items.count) (en total \(page.items.count)), mas paginas: \(parsed.continuation != nil ? "si" : "no")")
            } catch {
                guard let self, query == self.submittedQuery else { return }
                var page = self.filterPages[key] ?? FilterPage()
                page.isLoading = false
                if Self.isCancellation(error) {
                    // Se cancelo (otra busqueda): se podra volver a pedir.
                    page.loaded = false
                } else {
                    page.loaded = true
                    page.continuation = nil
                    PlaybackReport.record("busqueda \"\(query)\": \(key) fallo (\(error.localizedDescription))")
                }
                self.filterPages[key] = page
            }
        }
    }

    /// La tarjeta de mejor resultado, la primera de la lista, si es de lo que se esta mirando.
    private static func addingCard(_ card: [YTItem], to items: [YTItem], key: String) -> [YTItem] {
        let top = card.first { item in
            switch item {
            case .song(let song): return key == (song.isMusicVideo ? "Videos" : "Songs")
            case .album: return key == "Albums"
            case .artist: return key == "Artists"
            case .playlist: return key == "Playlists"
            case .podcast: return key == "Podcasts"
            case .episode: return key == "Episodes"
            }
        }
        guard let top else { return items }
        var result = items
        // Si tambien viene en las filas, gana la fila (trae mas datos).
        if let index = result.firstIndex(where: { $0.id == top.id }) {
            result.insert(result.remove(at: index), at: 0)
        } else {
            result.insert(top, at: 0)
        }
        return result
    }

    /// Active result ordering (persisted).
    var sort: SearchSort {
        didSet {
            guard sort != oldValue else { return }
            UserDefaults.standard.set(sort.rawValue, forKey: Self.sortKey)
            if sort == .recent {
                preloadRecencyMap()
            }
        }
    }

    /// Artist hero for artist queries (top result is an artist).
    private(set) var heroArtist: ArtistItem?
    private(set) var heroSongs: [SongItem] = []

    /// Latest play timestamp per videoId, for Recently Played sorting.
    /// Shared across instances — the search view model is recreated on tab
    /// visits, and without this every visit refetched + relogged.
    private static var sharedRecencyMap: [String: Date]?
    private static var recencyFetchInFlight = false
    private var recencyMap: [String: Date]? {
        get { Self.sharedRecencyMap }
        set { Self.sharedRecencyMap = newValue }
    }

    // MARK: - Submission outcome

    var error: Error?

    // MARK: - History

    var searchHistory: [SearchHistoryEntity] = []

    private var fetchTask: Task<Void, Never>?

    private static let historyKey = "Search.history"
    private static let historyNewestFirstKey = "Search.historyNewestFirst"
    private static let sortKey = "Search.sort"
    private static let maxHistoryEntries = 20

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.sortKey)
        sort = SearchSort(rawValue: raw ?? "") ?? .relevant
        loadSearchHistory()
        if sort == .recent {
            preloadRecencyMap()
        }
    }

    // MARK: - Derived content

    /// Canonical display order: songs first, then albums, artists, videos.
    static let displayOrder = ["Songs", "Albums", "Artists", "Videos", "Playlists", "Podcasts", "Episodes"]

    var availableFilters: [String] {
        let titles = Set(results.map(\.title))
        // Las pestanas de siempre salen siempre (cada una pide a YouTube todo lo de su tipo); Podcasts y Episodios, solo si aparecen.
        return ["Library", "Songs", "Videos", "Albums", "Artists", "Playlists"] + ["Podcasts", "Episodes"].filter { titles.contains($0) }
    }

    /// Results ordered for display, with the active sort applied to
    /// Songs/Videos (and Albums for Date Released).
    var displaySections: [SearchSection] {
        // En el orden en que YouTube las manda (el mejor resultado primero).
        results.map { section in
            SearchSection(title: section.title, items: sortedItems(section))
        }
    }

    var filteredResults: [SearchSection] {
        if isShowingLibrary {
            return librarySections
        }
        guard let filter = selectedSectionFilter else { return displaySections }
        if Self.searchFilter(for: filter) != nil {
            let title = Self.canonicalFilterTitle(filter)
            let own = filterPages[Self.filterKey(filter)]?.items ?? []
            // Hasta que llega la pagina del filtro (o si no llega), lo que ya habia de ese tipo en el resumen.
            let items = own.isEmpty
                ? results.filter { Self.canonicalFilterTitle($0.title) == title }.flatMap(\.items)
                : own
            return [SearchSection(title: title, items: sortedItems(SearchSection(title: title, items: items)))]
        }
        return displaySections.filter { $0.title == filter }
    }

    private var librarySections: [SearchSection] {
        var sections: [SearchSection] = []
        if !localSongs.isEmpty {
            sections.append(SearchSection(title: "Songs", items: localSongs.toSongItems().map(YTItem.song)))
        }
        if !localAlbums.isEmpty {
            sections.append(SearchSection(title: "Albums", items: localAlbums.map { YTItem.album(AlbumItem(entity: $0)) }))
        }
        if !localArtists.isEmpty {
            sections.append(SearchSection(title: "Artists", items: localArtists.map { YTItem.artist(ArtistItem(entity: $0)) }))
        }
        if !localPlaylists.isEmpty {
            sections.append(SearchSection(title: "Playlists", items: localPlaylists.map { YTItem.playlist(PlaylistItem(entity: $0)) }))
        }
        return sections
    }

    // MARK: - Sorting

    private func sortedItems(_ section: SearchSection) -> [YTItem] {
        switch section.title {
        case "Songs", "Videos":
            return sortSongs(section.items)
        case "Albums":
            // Only Date Released applies to albums (parsed release year).
            guard sort == .date else { return section.items }
            return stable(section.items) { year(of: $0) > year(of: $1) }
        default:
            return section.items
        }
    }

    private func sortSongs(_ items: [YTItem]) -> [YTItem] {
        switch sort {
        case .relevant:
            return items
        case .rating:
            // Search results expose view counts (not likes) — most-watched first.
            return stable(items) { rating(of: $0) > rating(of: $1) }
        case .date:
            return stable(items) { year(of: $0) > year(of: $1) }
        case .recent:
            return stable(items) { recency(of: $0) > recency(of: $1) }
        }
    }

    /// Stable sort: ties keep their original (relevance) order.
    private func stable(_ items: [YTItem], by areInIncreasingOrder: (YTItem, YTItem) -> Bool) -> [YTItem] {
        items.enumerated()
            .sorted { lhs, rhs in
                if areInIncreasingOrder(lhs.element, rhs.element) { return true }
                if areInIncreasingOrder(rhs.element, lhs.element) { return false }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private func rating(of item: YTItem) -> Int64 {
        switch item {
        case .song(let s): return s.viewCount ?? -1
        default: return -1
        }
    }

    private func year(of item: YTItem) -> Int {
        switch item {
        case .song(let s): return s.year ?? -1
        case .album(let a): return a.year ?? -1
        default: return -1
        }
    }

    private func recency(of item: YTItem) -> Date {
        guard let id = item.videoId, let map = recencyMap else { return .distantPast }
        return map[id] ?? .distantPast
    }

    private func preloadRecencyMap() {
        guard recencyMap == nil, !Self.recencyFetchInFlight else { return }
        Self.recencyFetchInFlight = true
        Task { [weak self] in
            defer { Self.recencyFetchInFlight = false }
            guard let entries = try? await DatabaseService.shared.fetchHistory(limit: 200) else {
                Log.search.error("Recency map failed: history fetch threw")
                return
            }
            var map: [String: Date] = [:]
            for entry in entries {
                let id = entry.event.songId
                let date = entry.event.timestamp
                if let existing = map[id] {
                    map[id] = max(existing, date)
                } else {
                    map[id] = date
                }
            }
            self?.recencyMap = map
        }
    }

    // MARK: - Submission

    /// Submits the given text (or the current field text).
    func submit(_ text: String? = nil) {
        if let text {
            fieldText = text
        }

        let query = fieldText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        Log.search.debug("Submit query='\(query)' sort=\(sort.title)")
        SonarLog.action("busqueda: \"\(query)\"")

        // Enter .loading FIRST so clearing the field below is treated as part
        // of the submission rather than as new composition input.
        phase = .loading
        submittedQuery = query
        error = nil
        selectedSectionFilter = nil
        isShowingLibrary = false
        heroArtist = nil
        heroSongs = []
        resetFilterPages()

        updateHistory(query: query)
        cancelTasks()

        fetchTask = Task { [weak self] in
            await self?.fetchResults(for: query)
        }
    }

    private func fetchResults(for query: String) async {
        do {
            async let localResults = try? SearchService.shared.localSearch(query: query)
            let searchRaw = try await SearchService.shared.search(query: query)
            guard query == submittedQuery else { return }

            if let local = await localResults {
                localSongs = local.songs
                localArtists = local.artists
                localAlbums = local.albums
                localPlaylists = local.playlists
            }

            results = SearchParser.parsePage(from: searchRaw)
            selectedSectionFilter = nil
            isShowingLibrary = false
            extractHero()
            let summary = results.map { "\($0.title):\($0.items.count)" }.joined(separator: ", ")
            Log.search.debug("Results for '\(query)': [\(summary)] hero=\(heroArtist?.name ?? "none") heroSongs=\(heroSongs.count)")
            phase = results.isEmpty && heroArtist == nil ? .noResults : .results
        } catch {
            guard query == submittedQuery else { return }
            if !Self.isCancellation(error) {
                Log.search.error("Submit failed: \(error)")
                self.error = error
                phase = .failed
            }
        }
    }

    /// Artist-first layout: when the top result is an artist, lift it (plus
    /// its top songs from the same card) into the hero and remove them from
    /// the flat sections so nothing shows twice.
    private func extractHero() {
        heroArtist = nil
        heroSongs = []
        guard let index = results.firstIndex(where: { section in
            if case .artist = section.items.first { return true }
            return false
        }) else { return }
        guard case .artist(let artist) = results[index].items.first else { return }
        heroArtist = artist
        heroSongs = results[index].items.dropFirst().compactMap { item in
            if case .song(let song) = item { return song }
            return nil
        }
        let remaining = results[index].items.filter { item in
            if case .artist = item { return false }
            if case .song(let song) = item { return !heroSongs.contains(where: { $0.videoId == song.videoId }) }
            return true
        }
        if remaining.isEmpty {
            results.remove(at: index)
        } else {
            results[index].items = remaining
        }
    }

    // MARK: - Field changes

    private func handleFieldTextChange() {
        // While fetching, the field is owned by the submission flow.
        // Otherwise any edit returns to recent searches — results only
        // ever come from an explicit submission (return key).
        if phase == .loading {
            return
        }
        resetToIdle()
    }

    /// Clears any shown results and returns to the recent-searches state.
    private func resetToIdle() {
        cancelTasks()
        submittedQuery = ""
        results = []
        localSongs = []
        localArtists = []
        localAlbums = []
        localPlaylists = []
        selectedSectionFilter = nil
        isShowingLibrary = false
        heroArtist = nil
        heroSongs = []
        resetFilterPages()
        error = nil
        phase = .idle
    }

    private func resetFilterPages() {
        for task in filterTasks.values { task.cancel() }
        filterTasks = [:]
        filterPages = [:]
    }

    // MARK: - History

    func loadSearchHistory() {
        var queries = UserDefaults.standard.stringArray(forKey: Self.historyKey) ?? []

        if !UserDefaults.standard.bool(forKey: Self.historyNewestFirstKey) {
            queries.reverse()
            UserDefaults.standard.set(queries, forKey: Self.historyKey)
            UserDefaults.standard.set(true, forKey: Self.historyNewestFirstKey)
        }

        searchHistory = queries.map { SearchHistoryEntity(query: $0, timestamp: Date()) }
    }

    func clearSearchHistory() {
        searchHistory = []
        saveHistory()
    }

    func deleteSearchHistoryEntry(_ entry: SearchHistoryEntity) {
        searchHistory.removeAll { $0.query == entry.query }
        saveHistory()
    }

    private func updateHistory(query: String) {
        guard SettingsStore.shared.trackSearchHistory else { return }

        var queries = searchHistory.map(\.query)
        if let index = queries.firstIndex(of: query) {
            queries.remove(at: index)
        }
        queries.insert(query, at: 0)

        if queries.count > Self.maxHistoryEntries {
            queries.removeLast()
        }

        UserDefaults.standard.set(queries, forKey: Self.historyKey)
        UserDefaults.standard.set(true, forKey: Self.historyNewestFirstKey)
        searchHistory = queries.map { SearchHistoryEntity(query: $0, timestamp: Date()) }
    }

    private func saveHistory() {
        UserDefaults.standard.set(searchHistory.map(\.query), forKey: Self.historyKey)
    }

    // MARK: - Private helpers

    private func cancelTasks() {
        fetchTask?.cancel()
    }

    private static func isCancellation(_ error: Error) -> Bool {
        (error as? URLError)?.code == .cancelled || error is CancellationError
    }
}
