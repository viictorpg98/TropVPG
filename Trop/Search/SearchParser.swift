//
//  SearchParser.swift
//  Trop
//
//  Created by 686udjie on 03/07/2026.
//

import Foundation

struct SearchSection: Identifiable {
    let id = UUID()
    var title: String
    var items: [YTItem]
}

enum SearchParser {

    /// Las secciones de la respuesta de busqueda (en las dos formas en que YouTube Music las manda).
    private static func sectionListContents(from json: [String: Any]) -> [[String: Any]]? {
        guard let contents = json["contents"] as? [String: Any] else { return nil }

        if let tabbed = contents["tabbedSearchResultsRenderer"] as? [String: Any],
           let tabs = tabbed["tabs"] as? [[String: Any]],
           let firstTab = tabs.first,
           let tabRenderer = firstTab["tabRenderer"] as? [String: Any],
           let content = tabRenderer["content"] as? [String: Any],
           let slr = content["sectionListRenderer"] as? [String: Any] {
            return slr["contents"] as? [[String: Any]]
        }
        if let slr = contents["sectionListRenderer"] as? [String: Any] {
            return slr["contents"] as? [[String: Any]]
        }
        return nil
    }

    /// El "mejor resultado" (la tarjeta de arriba): cancion, artista, album... segun lo que YouTube Music considere que se pidio. `nil` si no hay
    /// tarjeta. No depende del titulo de la seccion (que sale traducido segun el idioma).
    static func topResult(from json: [String: Any]) -> YTItem? {
        for sectionDict in sectionListContents(from: json) ?? [] {
            if let cardShelf = sectionDict["musicCardShelfRenderer"] as? [String: Any] {
                return parseTopResult(from: cardShelf)
            }
        }
        return nil
    }

    static func parseSearchResults(from json: [String: Any]) -> [SearchSection] {
        let allSections = rawSections(from: json)
        let sectionOrder = [
            "Top result",
            "Songs",
            "Albums",
            "Artists",
            "Videos",
            "Playlists",
            "Podcasts",
            "Episodes",
            "Profiles"
        ]

        let grouped = Dictionary(grouping: allSections, by: { $0.title })

        let merged = grouped.map { key, value in
            SearchSection(title: key, items: value.flatMap { $0.items })
        }
        .sorted {
            (sectionOrder.firstIndex(of: $0.title) ?? 999) <
            (sectionOrder.firstIndex(of: $1.title) ?? 999)
        }
        return merged
    }

    /// Las secciones tal cual las manda YouTube Music: en su orden (la tarjeta de mejor resultado primero) y con sus titulos. Solo se juntan las que
    /// repiten titulo. La pantalla de Buscar usa esta; el resto de la app sigue con `parseSearchResults` (orden fijo).
    static func parsePage(from json: [String: Any]) -> [SearchSection] {
        var order: [String] = []
        var byTitle: [String: [YTItem]] = [:]
        for section in rawSections(from: json) {
            if byTitle[section.title] == nil { order.append(section.title) }
            byTitle[section.title, default: []] += section.items
        }
        return order.map { SearchSection(title: $0, items: byTitle[$0] ?? []) }
    }

    /// Una pagina de una busqueda con filtro (solo canciones, solo albumes...) o su continuacion: todos los elementos, la tarjeta de "mejor resultado" (ella y sus
    /// filas; vacia si no hay) y el token de la pagina siguiente. La cancion buscada puede venir SOLO en la tarjeta.
    static func parseFilterPage(from json: [String: Any]) -> (items: [YTItem], card: [YTItem], continuation: String?) {
        var items: [YTItem] = []
        var card: [YTItem] = []
        var continuation: String?
        func take(_ shelf: [String: Any]) {
            for dict in shelf["contents"] as? [[String: Any]] ?? [] {
                if let renderer = dict["musicResponsiveListItemRenderer"] as? [String: Any],
                   let item = YTItem.fromResponsiveListItem(renderer) {
                    items.append(item)
                } else if continuation == nil,
                          let token = (((dict["continuationItemRenderer"] as? [String: Any])?["continuationEndpoint"] as? [String: Any])?["continuationCommand"] as? [String: Any])?["token"] as? String {
                    continuation = token
                }
            }
            if continuation == nil,
               let next = ((shelf["continuations"] as? [[String: Any]])?.first?["nextContinuationData"] as? [String: Any])?["continuation"] as? String {
                continuation = next
            }
        }
        for sectionDict in sectionListContents(from: json) ?? [] {
            if let cardShelf = sectionDict["musicCardShelfRenderer"] as? [String: Any] {
                if let top = parseTopResult(from: cardShelf) { card.append(top) }
                for dict in cardShelf["contents"] as? [[String: Any]] ?? [] {
                    if let renderer = dict["musicResponsiveListItemRenderer"] as? [String: Any],
                       let item = YTItem.fromResponsiveListItem(renderer) {
                        card.append(item)
                    }
                }
            }
            if let shelf = sectionDict["musicShelfRenderer"] as? [String: Any] { take(shelf) }
            if let section = sectionDict["itemSectionRenderer"] as? [String: Any] { take(section) }
        }
        if let next = (json["continuationContents"] as? [String: Any])?["musicShelfContinuation"] as? [String: Any] { take(next) }
        return (items, card, continuation)
    }

    /// Como venia una respuesta de busqueda, en una linea y para el informe: cada bloque con sus filas leidas y recibidas, y la tarjeta de mejor resultado.
    static func describe(_ json: [String: Any]) -> String {
        guard let list = sectionListContents(from: json) else { return "respuesta sin lista" }
        func text(_ value: Any?) -> String {
            ((value as? [String: Any])?["runs"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
        }
        /// Todo el texto que haya dentro de un bloque: el formato de los avisos de la busqueda varia.
        func allText(_ value: Any) -> [String] {
            if let dictionary = value as? [String: Any] {
                return dictionary.sorted { $0.key < $1.key }.flatMap { entry -> [String] in
                    if entry.key == "text" || entry.key == "simpleText", let string = entry.value as? String { return [string] }
                    return allText(entry.value)
                }
            }
            if let array = value as? [Any] { return array.flatMap { allText($0) } }
            return []
        }
        let parts = list.map { section -> String in
            guard let key = section.keys.first(where: { $0.hasSuffix("Renderer") }), let block = section[key] as? [String: Any] else {
                return section.keys.sorted().joined(separator: "+")
            }
            let rows = block["contents"] as? [[String: Any]] ?? []
            var read = 0
            var unread = Set<String>()
            var notices: [String] = []
            for row in rows {
                if row["musicResponsiveListItemRenderer"] == nil { notices += allText(row) }
                if let renderer = row["musicResponsiveListItemRenderer"] as? [String: Any], YTItem.fromResponsiveListItem(renderer) != nil {
                    read += 1
                } else {
                    unread.formUnion(row.keys)
                }
            }
            var line = "\(key) \(read)/\(rows.count)"
            if !unread.isEmpty { line += " (sin leer: \(unread.sorted().joined(separator: ",")))" }
            if !notices.isEmpty { line += " (dice: \(notices.joined(separator: " ").prefix(200)))" }
            if key == "musicCardShelfRenderer" { line += " «\(text(block["title"]))» [\(text(block["subtitle"]))]" }
            return line
        }
        return parts.isEmpty ? "vacia" : parts.joined(separator: "; ")
    }

    private static func rawSections(from json: [String: Any]) -> [SearchSection] {
        guard let list = sectionListContents(from: json) else { return [] }

        var allSections: [SearchSection] = []

        for sectionDict in list {

            // MARK: Top result
            if let cardShelf = sectionDict["musicCardShelfRenderer"] as? [String: Any] {

                let basicHeader = (cardShelf["header"] as? [String: Any])?["musicCardShelfHeaderBasicRenderer"] as? [String: Any]
                let title = runsText(basicHeader?["title"]) ?? "Top result"

                var items: [YTItem] = []

                if let top = parseTopResult(from: cardShelf) {
                    items.append(top)
                }

                if let cardContents = cardShelf["contents"] as? [[String: Any]] {
                    for itemDict in cardContents {
                        if let renderer = itemDict["musicResponsiveListItemRenderer"] as? [String: Any],
                           let item = YTItem.fromResponsiveListItem(renderer),
                           items.first?.id != item.id {
                            items.append(item)
                        }
                    }
                }

                if !items.isEmpty {
                    allSections.append(SearchSection(title: title, items: items))
                }
            }

            // MARK: Shelf
            if let shelf = sectionDict["musicShelfRenderer"] as? [String: Any] {

                let items: [YTItem] = (shelf["contents"] as? [[String: Any]] ?? []).compactMap { dict in
                    guard let renderer = dict["musicResponsiveListItemRenderer"] as? [String: Any] else {
                        return nil
                    }
                    return YTItem.fromResponsiveListItem(renderer)
                }

                guard !items.isEmpty else { continue }

                if let title = runsText(shelf["title"]) {
                    allSections.append(SearchSection(title: title, items: items))
                } else {
                    allSections.append(contentsOf: groupItemsByType(items))
                }
            }

            // MARK: Fallback section
            if let itemSection = sectionDict["itemSectionRenderer"] as? [String: Any] {

                let items: [YTItem] = (itemSection["contents"] as? [[String: Any]] ?? []).compactMap { dict in
                    guard let renderer = dict["musicResponsiveListItemRenderer"] as? [String: Any] else {
                        return nil
                    }
                    return YTItem.fromResponsiveListItem(renderer)
                }

                if !items.isEmpty {
                    allSections.append(contentsOf: groupItemsByType(items))
                }
            }
        }
        return allSections
    }

    // MARK: - Private

    private static func groupItemsByType(_ items: [YTItem]) -> [SearchSection] {
        var groups: [String: [YTItem]] = [:]

        for item in items {
            let key: String

            switch item {
            case .song(let s): key = s.isMusicVideo ? "Videos" : "Songs"
            case .album: key = "Albums"
            case .artist: key = "Artists"
            case .playlist: key = "Playlists"
            case .podcast: key = "Podcasts"
            case .episode: key = "Episodes"
            }

            groups[key, default: []].append(item)
        }

        return ["Songs", "Albums", "Artists", "Videos", "Playlists", "Podcasts", "Episodes"].compactMap { name in
            guard let items = groups[name], !items.isEmpty else { return nil }
            return SearchSection(title: name, items: items)
        }
    }

    private static func parseTopResult(from cardShelf: [String: Any]) -> YTItem? {

        // ✅ FIX: no ?? operator (avoids tuple parsing crash)
        var nav: [String: Any]?

        if let onTap = cardShelf["onTap"] as? [String: Any] {
            nav = onTap
        } else if let navigationEndpoint = cardShelf["navigationEndpoint"] as? [String: Any] {
            nav = navigationEndpoint
        }

        let title = runsText(cardShelf["title"]) ?? "Unknown"
        let thumbnailUrl = InnerTubeJSON.musicThumbnailURL(cardShelf)
        let subtitle = InnerTubeJSON.runsText(cardShelf["subtitle"] as? [String: Any])

        if let watch = nav?["watchEndpoint"] as? [String: Any],
           let videoId = watch["videoId"] as? String {
            // La tarjeta trae artistas, duracion y tipo en su subtitulo ("Song • Artista • 3:05"): sin ellos no se puede saber si es la cancion pedida.
            let runs = (cardShelf["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
            let texts = runs.compactMap { ($0["text"] as? String)?.trimmingCharacters(in: .whitespaces) }
            var duration = 0
            if let clock = texts.last(where: { $0.range(of: #"^\d{1,2}(:\d{2}){1,2}$"#, options: .regularExpression) != nil }) {
                duration = clock.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            }
            // La tarjeta tambien trae las reproducciones en el subtitulo (ver `PlayCountStore`).
            let plays = PlayCountStore.count(in: cardShelf)
            if let plays { PlayCountStore.note(plays, for: videoId) }
            return .song(SongItem(
                videoId: videoId,
                title: title,
                artists: ArtistCredits.parse(runs: runs).map { YTArtist(name: $0.name, id: $0.browseId) },
                album: nil,
                duration: duration,
                thumbnailUrl: thumbnailUrl,
                isExplicit: hasExplicitBadge(cardShelf),
                playlistId: watch["playlistId"] as? String,
                viewCount: plays,
                isVideo: texts.first?.lowercased() == "video" ? true : nil,
                musicVideoType: VideoAvailability.rowMusicVideoType(["navigationEndpoint": nav ?? [:]])
            ))
        }

        guard let browse = nav?["browseEndpoint"] as? [String: Any],
              let browseId = browse["browseId"] as? String else { return nil }

        let supportedConfigs = browse["browseEndpointContextSupportedConfigs"] as? [String: Any]
        let musicConfig = supportedConfigs?["browseEndpointContextMusicConfig"] as? [String: Any]
        let pageType = musicConfig?["pageType"] as? String

        switch pageType {
        case "MUSIC_PAGE_TYPE_ALBUM", "MUSIC_PAGE_TYPE_AUDIOBOOK":
            return .album(AlbumItem(
                browseId: browseId,
                title: title,
                artists: [],
                year: nil,
                thumbnailUrl: thumbnailUrl,
                playlistId: nil,
                isExplicit: false,
                subtitle: subtitle
            ))

        case "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL":
            return .artist(ArtistItem(
                browseId: browseId,
                name: title,
                thumbnailUrl: thumbnailUrl,
                isSubscribed: false,
                subtitle: subtitle
            ))

        case "MUSIC_PAGE_TYPE_PLAYLIST":
            return .playlist(PlaylistItem(
                id: browseId.replacingOccurrences(of: "VL", with: ""),
                title: title,
                author: nil,
                thumbnailUrl: thumbnailUrl,
                songCount: nil,
                subtitle: subtitle
            ))

        case "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE":
            return .podcast(PodcastItem(
                browseId: browseId,
                title: title,
                author: nil,
                thumbnailUrl: thumbnailUrl
            ))

        default:
            if browseId.hasPrefix("VL") {
                return .playlist(PlaylistItem(
                    id: browseId.replacingOccurrences(of: "VL", with: ""),
                    title: title,
                    author: nil,
                    thumbnailUrl: thumbnailUrl,
                    songCount: nil
                ))
            } else if browseId.hasPrefix("UC") || browseId.hasPrefix("MPCH") {
                return .artist(ArtistItem(
                    browseId: browseId,
                    name: title,
                    thumbnailUrl: thumbnailUrl,
                    isSubscribed: false
                ))
            } else if browseId.hasPrefix("MPREb_") {
                return .album(AlbumItem(
                    browseId: browseId,
                    title: title,
                    artists: [],
                    year: nil,
                    thumbnailUrl: thumbnailUrl,
                    playlistId: nil,
                    isExplicit: false
                ))
            }

            return nil
        }
    }

    private static func runsText(_ value: Any?) -> String? {
        guard let dict = value as? [String: Any],
              let runs = dict["runs"] as? [[String: Any]],
              let first = runs.first else { return nil }

        return first["text"] as? String
    }
}
