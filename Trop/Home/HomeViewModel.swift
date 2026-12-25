//
//  HomeViewModel.swift
//  Trop
//
//  Created by 686udjie on 01/07/2026.
//

import Foundation
import SwiftUI

/// La estanteria de novedades de la portada de YouTube Music, tal como la cargo Inicio (llega en las paginas siguientes, no en la primera). La usa la radio
/// "para ti" sin pedir nada mas.
@MainActor
enum HomeNewReleases {
    private(set) static var items: [YTItem] = []

    static func remember(_ sections: [HomePage.Section]) {
        let found = sections.first { section in
            let title = section.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return title.contains("new release") || title.contains("novedades") || title.contains("nuevos lanzamientos")
        }
        // Si esta vez no llego esa estanteria, se conserva la anterior.
        if let found, !found.items.isEmpty { items = found.items }
    }
}

@MainActor
@Observable
final class HomeViewModel {
    var homePage: HomePage?
    var homeSections: [HomeSection] = []
    var isLoading = true
    var isRefreshing = false
    var selectedChip: HomePage.Chip?
    /// Mientras llega la portada del chip elegido (la lista se vacia y se muestra una carga).
    var isChipLoading = false
    var error: Error?
    /// `true` si lo que se ve es la ultima portada guardada (sin conexion o con la peticion fallida).
    var isShowingCachedHome = false
    var cachedHomeDate: Date?
    @ObservationIgnored private var homeFetchFailure: Error?

    var isLoggedIn = false

    var hideExplicit = false {
        didSet { mergeSections(stable: false) }
    }

    /// Mientras carga (primera vez o al recargar) la lista no se toca: se publica una sola vez, al terminar. Antes, lo de
    /// segundo plano (secciones propias y de la cuenta) la publicaba incompleta y, al llegar la portada, se reordenaba entera.
    @ObservationIgnored private var holdMerges = false
    @ObservationIgnored private var lastPublishedIds: [String] = []
    @ObservationIgnored private var lastPublishedSignature: [String: String] = [:]
    private var isHomeDataLoaded = false
    private var isLoadingMore = false
    /// Cuando se busco sin exito la seccion Quick Picks del servidor (hasta 3 paginas extra, ~2 MB cada una): no se repite
    /// en cada carga; se usan las locales.
    private var quickPicksSearchFailedAt: Date?
    /// Las Quick Picks del servidor, ya preparadas, de la ultima vez que se encontraron (estan en la 2.a o 3.a pagina de la
    /// portada: pedirlas en cada visita eran 2-3 peticiones de ~2 MB). Se guardan 30 minutos.
    private var serverQuickPicks: (date: Date, section: HomeSection)?
    private var loadGeneration = 0
    private var previousHomePage: HomePage?
    private let cookieStore = CookieStore()
    private let personalization = PersonalizationService.shared

    private var cachedLocalSections: [HomeSection] = []
    private var cachedPhase2Sections: [HomeSection] = []

    private let cleanup = HomeViewModelCleanup()

    deinit {
        if let observer = cleanup.notificationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        cleanup.chipTask?.cancel()
    }

    init() {
        hideExplicit = SettingsStore.shared.hideExplicit
        if let existing = cleanup.notificationObserver {
            NotificationCenter.default.removeObserver(existing)
        }
        cleanup.notificationObserver = NotificationCenter.default.addObserver(
            forName: .personalizationDataUpdated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshLocalSections()
        }
    }

    private nonisolated func refreshLocalSections() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let settings = SettingsStore.shared
            async let qp: HomeSection = settings.showQuickPicks
                ? await personalization.buildQuickPicks(limit: settings.topListsLength)
                : .quickPicks(items: [])
            async let kl: HomeSection = await personalization.buildKeepListening()
            async let ff: HomeSection = await personalization.buildForgottenFavorites()
            let (qpResult, klResult, ffResult) = await (qp, kl, ff)
            var local: [HomeSection] = []
            if !qpResult.items.isEmpty { local.append(qpResult) }
            if !klResult.items.isEmpty { local.append(klResult) }
            if !ffResult.items.isEmpty { local.append(ffResult) }
            self.cachedLocalSections = local
            self.mergeSections()
            await self.personalization.drainEnrichments()
            let refreshed = await (
                self.personalization.buildForgottenFavorites(),
                self.personalization.buildKeepListening()
            )
            var merged = local
            merged.removeAll { section in
                switch section {
                case .forgottenFavorites, .keepListening: return true
                default: return false
                }
            }
            if !refreshed.0.items.isEmpty { merged.append(refreshed.0) }
            if !refreshed.1.items.isEmpty { merged.append(refreshed.1) }
            self.cachedLocalSections = merged
            self.mergeSections()
        }
    }

    /// Re-reads settings that affect the feed (explicit filter, quick picks).
    func syncSettings() {
        let settings = SettingsStore.shared
        hideExplicit = settings.hideExplicit
    }

    func loadHomeData() {
        guard !isHomeDataLoaded else { return }
        isHomeDataLoaded = true
        PlaybackReport.record("inicio: empieza la carga a los \(LaunchClock.ms()) ms")
        Task { await load() }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        // Con un chip elegido se recarga lo de ese chip (antes salia la portada normal con el chip aun marcado).
        if let chip = selectedChip {
            let generation = loadGeneration
            if let page = await fetchChipPage(chip),
               !Task.isCancelled, generation == loadGeneration, selectedChip?.title == chip.title {
                applyChipPage(page, chip: chip)
            }
            return
        }
        // Las secciones de la cuenta se conservan hasta que lleguen las nuevas (la lista no se encoge mientras tanto).
        cachedLocalSections = []
        await load()
    }

    func restoreSession() async {
        let loggedIn = await cookieStore.isLoggedIn()
        isLoggedIn = loggedIn
        guard loggedIn else { return }
        await InnerTubeClient.tropShared.loadState(from: cookieStore)
    }

    func handleSessionChange(loggedIn: Bool) {
        // Si ya se sabia (al arrancar, la pantalla restaura la sesion y avisa del mismo valor), no se repite el trabajo.
        guard loggedIn != isLoggedIn else { return }
        isLoggedIn = loggedIn
        if loggedIn {
            Task {
                await InnerTubeClient.tropShared.loadState(from: cookieStore)
                await loadPhase2Sections()
            }
        } else {
            cachedPhase2Sections = []
            mergeSections(stable: false)
        }
    }

    // MARK: - Home Data Loading

    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        holdMerges = true
        error = nil
        homeFetchFailure = nil

        await storeLocalSections()
        guard generation == loadGeneration else { return }

        // Lo lento (completar los datos de las canciones y las secciones de la cuenta) va en segundo plano:
        // la portada se ensena en cuanto llega, y esto se va anadiendo.
        let background = Task { await self.finishBackground(generation: generation) }

        await fetchHomePage(generation: generation)
        guard generation == loadGeneration else { return }
        await ensureQuickPicksAvailable(generation: generation)
        guard generation == loadGeneration else { return }

        // Si la portada no llego, se espera a lo demas por si hay algo que ensenar.
        if homePage == nil, homeFetchFailure != nil {
            await background.value
            guard generation == loadGeneration else { return }
        }
        // El error solo se ensena si no hay nada que ensenar: ni portada guardada ni secciones propias.
        if homePage == nil, let failure = homeFetchFailure, cachedLocalSections.isEmpty, cachedPhase2Sections.isEmpty {
            error = failure
        }
        homeFetchFailure = nil
        holdMerges = false
        mergeSections()
        isLoading = false
    }

    /// Completa los datos de las canciones propias y carga las secciones de la cuenta, y lo va poniendo en la lista.
    private func finishBackground(generation: Int) async {
        async let phase2: Void = loadPhase2Sections()
        await personalization.drainEnrichments()
        if generation == loadGeneration {
            // Las mismas canciones de Selecciones rapidas, con sus datos ya completos (si se volvieran a elegir al azar, lo
            // que se ve cambiaria nada mas pintarse).
            await storeLocalSectionsKeepingPicks()
            mergeSections(freshContent: true)
        }
        await phase2
    }

    private func ensureQuickPicksAvailable(generation: Int) async {
        guard SettingsStore.shared.showQuickPicks else { return }
        if let cached = serverQuickPicks, Date().timeIntervalSince(cached.date) < 1800 {
            mergeSections()
            return
        }
        if let failed = quickPicksSearchFailedAt, Date().timeIntervalSince(failed) < 1800 { return }
        var attempts = 0
        while attempts < 3,
              generation == loadGeneration,
              !hasQuickPicksServerSection(),
              !isLoadingMore,
              let continuation = homePage?.continuation {
            attempts += 1
            isLoadingMore = true
            do {
                let json = try await YouTubeRead.browse(continuation: continuation)
                guard let (newSections, next) = await Self.parseContinuation(json) else {
                    isLoadingMore = false
                    break
                }
                homePage?.sections.append(contentsOf: newSections)
                homePage?.continuation = next
                mergeSections()
                isLoadingMore = false
            } catch {
                isLoadingMore = false
                break
            }
        }
        if hasQuickPicksServerSection() {
            quickPicksSearchFailedAt = nil
            for (index, section) in (homePage?.sections ?? []).enumerated() {
                let mapped = mapServerSection(section, index: index)
                if case .quickPicks = mapped, !mapped.items.isEmpty {
                    serverQuickPicks = (Date(), mapped)
                    break
                }
            }
        } else if attempts >= 3 {
            quickPicksSearchFailedAt = Date()
        }
    }

    private func hasQuickPicksServerSection() -> Bool {
        homePage?.sections.contains { section in
            if case .quickPicks = mapServerSection(section, index: 0) { return true }
            return false
        } ?? false
    }

    private func fetchHomePage(generation: Int) async {
        // Sin conexion no se espera a que la peticion falle (y reintente): directo a lo guardado.
        guard NetworkMonitor.shared.hasConnection else {
            await useCachedHome(orFail: URLError(.notConnectedToInternet), generation: generation)
            return
        }
        do {
            let json = try await YouTubeRead.browse(browseId: "FEmusic_home")
            guard let page = await Self.parseHome(json) else {
                await useCachedHome(orFail: InnerTubeError.decodingFailed, generation: generation)
                return
            }
            HomeCache.save(json)
            isShowingCachedHome = false
            cachedHomeDate = nil
            homePage = page
            PlaybackReport.record("inicio: portada del servidor a los \(LaunchClock.ms()) ms (\(page.sections.count) secciones)")
        } catch {
            await useCachedHome(orFail: error, generation: generation)
        }
    }

    /// Enseña la ultima portada guardada; si no hay ninguna, apunta el fallo para enseñarlo solo si no hay nada mas.
    private func useCachedHome(orFail failure: Error, generation: Int) async {
        guard generation == loadGeneration else { return }
        if let cached = HomeCache.load(), var page = await Self.parseHome(cached.json) {
            page.chips = []          // los chips piden datos nuevos a YouTube
            page.continuation = nil
            homePage = page
            isShowingCachedHome = true
            cachedHomeDate = cached.date
        } else {
            homeFetchFailure = failure
        }
    }

    private func storeLocalSectionsKeepingPicks() async {
        var pickedIds: [String] = []
        for section in cachedLocalSections {
            if case .quickPicks(let items) = section {
                pickedIds = items.compactMap { item in
                    if case .song(let song) = item { return song.videoId }
                    return nil
                }
            }
        }
        guard !pickedIds.isEmpty else {
            await storeLocalSections()
            return
        }
        let settings = SettingsStore.shared
        async let qp: HomeSection = settings.showQuickPicks
            ? personalization.buildQuickPicks(ids: pickedIds)
            : .quickPicks(items: [])
        async let kl: HomeSection = personalization.buildKeepListening()
        async let ff: HomeSection = personalization.buildForgottenFavorites()
        let (qpResult, klResult, ffResult) = await (qp, kl, ff)
        var local: [HomeSection] = []
        if !qpResult.items.isEmpty { local.append(qpResult) }
        if !klResult.items.isEmpty { local.append(klResult) }
        if !ffResult.items.isEmpty { local.append(ffResult) }
        cachedLocalSections = local
    }

    private func storeLocalSections() async {
        let settings = SettingsStore.shared
        async let qp: HomeSection = settings.showQuickPicks
            ? personalization.buildQuickPicks(limit: settings.topListsLength)
            : .quickPicks(items: [])
        async let kl: HomeSection = personalization.buildKeepListening()
        async let ff: HomeSection = personalization.buildForgottenFavorites()

        let (qpResult, klResult, ffResult) = await (qp, kl, ff)

        var local: [HomeSection] = []
        if !qpResult.items.isEmpty { local.append(qpResult) }
        if !klResult.items.isEmpty { local.append(klResult) }
        if !ffResult.items.isEmpty { local.append(ffResult) }
        cachedLocalSections = local
    }

    private func loadPhase2Sections() async {
        guard isLoggedIn, NetworkMonitor.shared.hasConnection else { return }

        async let ap: HomeSection = personalization.buildAccountPlaylists()
        async let dd: HomeSection = personalization.buildDailyDiscover()
        async let ct: HomeSection = personalization.buildFromTheCommunity()
        async let sr: [HomeSection] = personalization.buildSimilarRecommendations()

        let (apResult, ddResult, ctResult, srResults) = await (ap, dd, ct, sr)
        var phase2: [HomeSection] = []
        if !apResult.items.isEmpty { phase2.append(apResult) }
        if !ddResult.items.isEmpty { phase2.append(ddResult) }
        if !ctResult.items.isEmpty { phase2.append(ctResult) }
        phase2.append(contentsOf: srResults)
        cachedPhase2Sections = phase2

        mergeSections(freshContent: true)
    }

    private static func plainText(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Los chips de arriba, sin el de podcasts (los podcasts solo estan en Biblioteca).
    /// El de Dormir no puede faltar (es la unica forma de encender la sesion de dormir): si YouTube no lo da, se pone uno propio.
    var visibleChips: [HomePage.Chip] {
        var chips = (homePage?.chips ?? []).filter { !Self.plainText($0.title).contains("podcast") }
        if !chips.contains(where: Self.isSleepChip) {
            chips.append(HomePage.Chip(title: NSLocalizedString("Sleep", comment: ""), params: nil))
        }
        return chips
    }

    /// El chip "Sleep" / "Dormir" de YouTube: su portada se rehace con tus canciones de dormir marcadas y otras parecidas.
    static func isSleepChip(_ chip: HomePage.Chip) -> Bool {
        let title = plainText(chip.title)
        return title.contains("sleep") || title.contains("dormir")
    }

    func toggleChip(_ chip: HomePage.Chip?) {
        cleanup.chipTask?.cancel()
        if chip == nil || chip?.title == selectedChip?.title {
            homePage = previousHomePage
            previousHomePage = nil
            selectedChip = nil
            SleepSession.shared.sleepChipOpen = false
            isChipLoading = false
            mergeSections(stable: false)
            return
        }

        if selectedChip == nil {
            previousHomePage = homePage
        }

        selectedChip = chip
        SleepSession.shared.sleepChipOpen = chip.map(Self.isSleepChip) ?? false
        // Como en YouTube Music: al elegir un chip la portada se vacia al momento y se rellena con lo
        // que YouTube devuelve para ese chip (sin las secciones propias de la app).
        isChipLoading = true
        let generation = loadGeneration
        guard let chip else { return }
        cleanup.chipTask = Task {
            let page = await fetchChipPage(chip)
            guard !Task.isCancelled, generation == loadGeneration, selectedChip?.title == chip.title else { return }
            if let page {
                applyChipPage(page, chip: chip)
            } else {
                restoreAfterChipFailure()
            }
        }
    }

    /// La portada del chip, en el idioma del dispositivo (asi los titulos de podcasts no llegan traducidos al ingles).
    private func fetchChipPage(_ chip: HomePage.Chip) async -> HomePage? {
        if Self.isSleepChip(chip) {
            if let page = await buildSleepPage() { return page }
            // El chip propio y sin canciones marcadas todavia: solo el interruptor.
            if chip.params == nil { return HomePage(chips: [], sections: [], continuation: nil) }
        }
        do {
            let json = try await YouTubeRead.browse(
                browseId: "FEmusic_home",
                params: chip.params,
                locale: .deviceLanguage
            )
            return await Self.parseHome(json, chipMode: true)
        } catch {
            return nil
        }
    }

    private func applyChipPage(_ page: HomePage, chip: HomePage.Chip) {
        // Para el informe: que secciones trae YouTube para este chip.
        let summary = page.sections
            .map { "\($0.title.isEmpty ? "-" : $0.title)(\($0.items.count))" }
            .joined(separator: ", ")
        PlaybackReport.record("chip \(chip.title): \(summary)")
        homePage?.sections = page.sections
        // The filtered feed carries its own continuation; reusing
        // the unfiltered one would page wrong sections in below.
        homePage?.continuation = page.continuation
        isChipLoading = false
        mergeSections(stable: false)
    }

    /// La portada del chip Dormir: 40 de tus canciones marcadas al azar (otras cada vez) y, de cada una de unas pocas, las parecidas (su radio de YouTube) y los albumes de esas radios.
    /// Con el mismo aspecto que cualquier otro chip. `nil` si no hay marcadas: se usa la portada de YouTube.
    private func buildSleepPage() async -> HomePage? {
        let marks = SleepFilter.shared.allMarks
        guard !marks.isEmpty else { return nil }
        func item(_ mark: SleepMark) -> SongItem {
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
        let own = marks.shuffled().prefix(40).map { YTItem.song(item($0)) }
        var sections = [HomePage.Section(title: NSLocalizedString("Your sleep songs", comment: ""), items: own)]
        var seeds: [SleepMark] = []
        var seedArtists = Set<String>()
        for mark in marks.shuffled() {
            let key = mark.artist.lowercased()
            if !key.isEmpty, !seedArtists.insert(key).inserted { continue }
            seeds.append(mark)
            if seeds.count == 3 { break }
        }
        var seen = Set(marks.map(\.id))
        var albums: [YTItem] = []
        var seenAlbums = Set<String>()
        let allowExplicit = !SettingsStore.shared.hideExplicit
        for seed in seeds {
            guard let radio = try? await PersonalizationService.shared.fetchRadio(
                videoId: seed.id,
                options: RadioOptions(style: .similar, limit: 30, allowExplicit: allowExplicit),
                playlistId: nil
            ) else { continue }
            var songs: [YTItem] = []
            for song in radio.songs where seen.insert(song.videoId).inserted {
                songs.append(.song(song))
                if let albumId = song.albumId, let title = song.album, !title.isEmpty, seenAlbums.insert(albumId).inserted {
                    albums.append(.album(AlbumItem(
                        browseId: albumId, title: title, artists: song.artists, year: nil,
                        thumbnailUrl: song.thumbnailUrl, playlistId: nil, isExplicit: song.isExplicit
                    )))
                }
            }
            if songs.count >= 3 {
                let title = String(format: NSLocalizedString("Similar to %@", comment: ""), seed.title)
                sections.append(HomePage.Section(title: title, items: Array(songs.prefix(24))))
            }
        }
        if albums.count >= 3 {
            sections.append(HomePage.Section(title: NSLocalizedString("Albums like these", comment: ""), items: Array(albums.prefix(20))))
        }
        PlaybackReport.record("chip dormir: \(marks.count) marcadas, \(sections.count) secciones, \(albums.count) albumes")
        return HomePage(chips: [], sections: sections, continuation: nil)
    }

    /// Si el chip no se puede cargar, se vuelve a la portada normal.
    private func restoreAfterChipFailure() {
        homePage = previousHomePage
        previousHomePage = nil
        selectedChip = nil
        SleepSession.shared.sleepChipOpen = false
        isChipLoading = false
        mergeSections(stable: false)
    }

    func loadMoreIfNeeded(currentIndex: Int, total: Int) {
        guard total - currentIndex <= 3,
              let continuation = homePage?.continuation,
              !isLoadingMore else { return }
        isLoadingMore = true
        Task {
            defer { isLoadingMore = false }
            do {
                let json = try await YouTubeRead.browse(
                    continuation: continuation,
                    locale: selectedChip != nil ? YouTubeLocale.deviceLanguage : nil
                )
                if let (newSections, newContinuation) = await Self.parseContinuation(json) {
                    homePage?.sections.append(contentsOf: newSections)
                    homePage?.continuation = newContinuation
                    mergeSections()
                }
            } catch {
                Log.homeViewModel.error("Continuation error: \(error)")
            }
        }
    }

    // El JSON de la portada es grande: se interpreta fuera del hilo principal para no frenar el desplazamiento.
    nonisolated private static func parseHome(_ json: [String: Any], chipMode: Bool = false) async -> HomePage? {
        await Task.detached(priority: .userInitiated) {
            HomePageParser.parseHomePage(from: json, chipMode: chipMode)
        }.value
    }

    nonisolated private static func parseContinuation(
        _ json: [String: Any]
    ) async -> (sections: [HomePage.Section], continuation: String?)? {
        await Task.detached(priority: .userInitiated) {
            HomePageParser.parseContinuationSections(from: json)
        }.value
    }

    // MARK: - Section Management

    /// `stable: true` (por defecto): una vez mostrada la portada, lo que ya se ve conserva su orden y su
    /// contenido, y lo que llega despues (secciones de segundo plano, paginas siguientes) se anade al
    /// final. Asi nada salta ni cambia mientras se desliza. Se pone a `false` cuando el cambio es
    /// intencionado (filtros, chips, cerrar sesion).
    private func mergeSections(stable: Bool = true, freshContent: Bool = false) {
        if selectedChip == nil { HomeNewReleases.remember(homePage?.sections ?? []) }
        if selectedChip != nil {
            // Con un chip elegido se muestra lo que YouTube devuelve para ese chip, en su orden y con el mismo aspecto que en
            // la portada normal (sus Selecciones rapidas, su Acceso rapido...), no las secciones propias de la app.
            var seenIds = Set<String>()
            homeSections = (homePage?.sections ?? []).enumerated().compactMap { index, section in
                let filtered = applyFilters(mapServerSection(section, index: index))
                // Dos secciones del servidor pueden caer en la misma (p. ej. dos "Acceso rapido"): una sola.
                guard !filtered.items.isEmpty, seenIds.insert(filtered.id).inserted else { return nil }
                return filtered
            }
            return
        }
        if holdMerges { return }
        let serverSections = homePage?.sections.enumerated().map { mapServerSection($1, index: $0) } ?? []
        // Si la portada de ahora no trae las Quick Picks del servidor, se usan las guardadas (la seccion repetida se resuelve
        // sola: de dos con el mismo id queda la que tiene mas canciones).
        var savedQuickPicks: [HomeSection] = []
        if let cached = serverQuickPicks, Date().timeIntervalSince(cached.date) < 1800,
           SettingsStore.shared.showQuickPicks, !hasQuickPicksServerSection() {
            savedQuickPicks = [cached.section]
        }
        // Cada seccion lleva apuntado si viene de YouTube: si trae canciones, manda sobre la propia de la app (que solo es el relleno
        // cuando YouTube no la trae), aunque la propia tenga mas.
        var all: [TaggedSection] = cachedLocalSections.map { TaggedSection(section: $0, fromServer: false) }
        all += (serverSections + savedQuickPicks).map { TaggedSection(section: $0, fromServer: true) }
        all += cachedPhase2Sections.map { TaggedSection(section: $0, fromServer: false) }
        let merged = orderSections(all)
        homeSections = stable ? stabilized(merged, freshContent: freshContent) : merged
        // El widget de portadas enseña lo mismo que el inicio (solo la portada normal: arriba, con un chip, ya se ha vuelto).
        WidgetDataStore.shared.homeChanged(homeSections)
        // Se apunta cada vez que cambia lo que se ve (orden o contenido de alguna seccion), con cuales cambian.
        let ids = homeSections.map(\.id)
        var signature: [String: String] = [:]
        for section in homeSections where signature[section.id] == nil {
            let firstIds = section.items.prefix(3).map(\.id)
            signature[section.id] = "\(section.items.count)|" + firstIds.joined(separator: ",")
        }
        if ids != lastPublishedIds || signature != lastPublishedSignature {
            let changed = signature.filter { lastPublishedSignature[$0.key] != $0.value }.keys.sorted()
            lastPublishedIds = ids
            lastPublishedSignature = signature
            // Cuantas canciones trae cada seccion y de donde sale (YouTube o las propias de la app): asi se ve si lo de YouTube llega completo.
            let fromServer = (homePage?.sections ?? []).map { "\($0.title.isEmpty ? "-" : $0.title)(\($0.items.count))" }
            let own = cachedLocalSections.map { "\($0.id)(\($0.items.count))" }
            let shown = homeSections.map { "\($0.id)(\($0.items.count))" }
            PlaybackReport.record(
                "inicio: de YouTube [\(fromServer.joined(separator: ", "))] propias [\(own.joined(separator: ", "))] se ven [\(shown.joined(separator: ", "))]"
            )
            PlaybackReport.record(
                "inicio: lista publicada a los \(LaunchClock.ms()) ms (\(ids.count) secciones, cambian: \(changed.joined(separator: " ")))"
            )
        }
    }

    /// `freshContent`: lo que ya se ve conserva su sitio pero toma el contenido nuevo (tras recargar o al terminar
    /// la carga en segundo plano). Sin eso, conserva tambien el contenido.
    private func stabilized(_ fresh: [HomeSection], freshContent: Bool = false) -> [HomeSection] {
        guard !isLoading, !homeSections.isEmpty else { return fresh }
        var freshById: [String: HomeSection] = [:]
        for section in fresh where freshById[section.id] == nil { freshById[section.id] = section }
        let kept = homeSections.compactMap { old -> HomeSection? in
            guard let new = freshById[old.id] else { return nil }
            return freshContent ? new : old
        }
        let keptIds = Set(kept.map(\.id))
        return kept + fresh.filter { !keptIds.contains($0.id) }
    }

    private func mapServerSection(_ section: HomePage.Section, index: Int) -> HomeSection {
        // Sin mayusculas ni acentos, y en español o en ingles (con un chip YouTube manda los titulos en el idioma del movil).
        let title = section.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if HomeSectionTitles.isQuickPicks(section.title) {
            if !SettingsStore.shared.showQuickPicks {
                return .quickPicks(items: [])
            }
            return .quickPicks(items: section.items)
        }
        if HomeSectionTitles.isKeepListening(section.title) {
            return .keepListening(items: section.items)
        }
        if title.contains("forgotten") || title.contains("favorite") || title.contains("favoritos olvidados") {
            return .forgottenFavorites(items: section.items)
        }
        return .homePageSection(section, index: index)
    }

    private struct TaggedSection {
        let section: HomeSection
        let fromServer: Bool
    }

    private func orderSections(_ sections: [TaggedSection]) -> [HomeSection] {
        let filtered = sections.compactMap { entry -> TaggedSection? in
            let f = applyFilters(entry.section)
            if case .quickPicks = f { return TaggedSection(section: f, fromServer: entry.fromServer) }
            return f.items.isEmpty ? nil : TaggedSection(section: f, fromServer: entry.fromServer)
        }

        var byId: [String: TaggedSection] = [:]
        for entry in filtered {
            if let existing = byId[entry.section.id] {
                // Una seccion de YouTube con canciones gana a la propia; entre secciones del mismo origen gana la que tiene mas.
                let replaces: Bool
                if entry.fromServer != existing.fromServer {
                    replaces = entry.fromServer && !entry.section.items.isEmpty
                } else {
                    replaces = entry.section.items.count > existing.section.items.count
                }
                if replaces { byId[entry.section.id] = entry }
            } else {
                byId[entry.section.id] = entry
            }
        }

        return byId.values.map(\.section).sorted { a, b in
            sectionWeight(a) > sectionWeight(b)
        }
    }

    private func applyFilters(_ section: HomeSection) -> HomeSection {
        let disliked = LikeStore.shared.disliked
        // En el chip Dormir se ven las canciones de dormir (es su sitio); en el resto, no.
        let sleepChip = selectedChip.map(Self.isSleepChip) ?? false
        let filteredItems = section.items.filter { item in
            // Los podcasts solo estan en Biblioteca.
            switch item {
            case .podcast, .episode: return false
            default: break
            }
            if case .song(let s) = item, disliked.contains(s.videoId) || (!sleepChip && SleepFilter.shared.isSleep(videoId: s.videoId)) { return false }
            if HiddenArtists.shared.blocks(item) { return false }
            if hideExplicit {
                switch item {
                case .song(let s) where s.isExplicit: return false
                case .album(let a) where a.isExplicit: return false
                default: break
                }
            }
            return true
        }

        switch section {
        case .quickPicks: return .quickPicks(items: filteredItems)
        case .keepListening: return .keepListening(items: filteredItems)
        case .forgottenFavorites: return .forgottenFavorites(items: filteredItems)
        case .homePageSection(let sectionData, let index):
            let filteredSectionItems = sectionData.items.filter { item in
                switch item {
                case .podcast, .episode: return false
                default: break
                }
                if case .song(let s) = item, disliked.contains(s.videoId) || (!sleepChip && SleepFilter.shared.isSleep(videoId: s.videoId)) { return false }
                if HiddenArtists.shared.blocks(item) { return false }
                if hideExplicit {
                    switch item {
                    case .song(let s) where s.isExplicit: return false
                    case .album(let a) where a.isExplicit: return false
                    default: break
                    }
                }
                return true
            }
            var newSection = sectionData
            newSection.items = filteredSectionItems
            return .homePageSection(newSection, index: index)
        case .accountPlaylists: return .accountPlaylists(items: filteredItems)
        case .similarRecommendation(_, let t): return .similarRecommendation(items: filteredItems, title: t)
        case .dailyDiscover: return .dailyDiscover(items: filteredItems)
        case .fromTheCommunity: return .fromTheCommunity(items: filteredItems)
        case .speedDial: return .speedDial(items: filteredItems)
        case .moodAndGenres: return .moodAndGenres(items: filteredItems)
        }
    }

    private func sectionWeight(_ section: HomeSection) -> Int {
        switch section {
        case .quickPicks: return 100
        case .keepListening: return 80
        case .forgottenFavorites: return 60
        case .homePageSection(_, let index): return 40 - index
        case .dailyDiscover: return 50
        case .similarRecommendation: return 35
        case .accountPlaylists: return 30
        case .fromTheCommunity: return 25
        case .speedDial: return 20
        case .moodAndGenres: return 15
        }
    }
}

private final class HomeViewModelCleanup: @unchecked Sendable {
    var chipTask: Task<Void, Never>?
    var notificationObserver: NSObjectProtocol?
}
