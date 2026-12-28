//
//  DetailRoute.swift
//  Trop
//
//  Created by 686udjie on 03/07/2026.
//

import Foundation
import SwiftUI

/// Route destinations for detail view navigation.
/// Used with NavigationStack + NavigationPath to push detail screens.
enum DetailRoute: Hashable, Identifiable {
    var id: String {
        switch self {
        case .album(let browseId): return "album_\(browseId)"
        case .artist(let browseId): return "artist_\(browseId)"
        case .playlist(let playlistId): return "playlist_\(playlistId)"
        case .podcast(let browseId): return "podcast_\(browseId)"
        case .autoPlaylist(let route): return "autoPlaylist_\(String(describing: route))"
        case .history: return "history"
        case .settings: return "settings"
        case .downloads: return "downloads"
        case .matchPlaylist: return "matchPlaylist"
        case .sleep: return "sleep"
        case .yearInReview: return "yearInReview"
        case .tasteProfile: return "tasteProfile"
        case .browseList(let browseId, let params, _): return "browseList_\(browseId)_\(params ?? "")"
        }
    }

    case album(browseId: String)
    case artist(browseId: String)
    case playlist(playlistId: String)
    case podcast(browseId: String)
    case autoPlaylist(AutoPlaylistRoute)
    case history
    case settings
    case downloads
    /// "Lista del partido": la lista de canciones del equipo (se llena desde la web de Franciscans).
    case matchPlaylist
    /// "Dormir": las canciones de dormir y la sesion de dormir.
    case sleep
    /// "Tu año": el resumen de lo escuchado, en tarjetas.
    case yearInReview
    /// "Lo que sabe la radio de ti": los artistas que la app cree que te gustan y los que evita.
    case tasteProfile
    /// El "Mas" de una seccion (todos los discos de un artista...): una pagina de YouTube en cuadricula.
    case browseList(browseId: String, params: String?, title: String)
}

/// Shared view resolving a `DetailRoute` to its target destination view.
struct DetailRouteDestinationView: View {
    let route: DetailRoute

    var body: some View {
        screen
            .diagScreen("detalle: " + String(String(describing: route).prefix { $0 != "(" }))
    }

    @ViewBuilder
    private var screen: some View {
        switch route {
        case .album(let browseId):
            AlbumDetailView(browseId: browseId)
        case .artist(let browseId):
            ArtistDetailView(browseId: browseId)
        case .playlist(let playlistId):
            // "Nuevos episodios" y "Episodios para mas tarde" son listas de episodios, no de canciones.
            if PodcastDetailViewModel.isEpisodeListId(playlistId) {
                PodcastDetailView(browseId: playlistId.hasPrefix("VL") ? playlistId : "VL\(playlistId)")
            } else {
                PlaylistDetailView(playlistId: playlistId)
            }
        case .podcast(let browseId):
            PodcastDetailView(browseId: browseId)
        case .autoPlaylist(let autoRoute):
            PlaylistDetailView(autoPlaylistRoute: autoRoute)
        case .history:
            HistoryScreenView()
        case .settings:
            SettingsView()
        case .downloads:
            DownloadsView()
        case .matchPlaylist:
            MatchPlaylistView()
        case .sleep:
            SleepView()
        case .yearInReview:
            YearReviewScreen()
        case .tasteProfile:
            TasteProfileView()
        case .browseList(let browseId, let params, let title):
            BrowseListView(browseId: browseId, params: params, title: title)
        }
    }
}

enum AutoPlaylistRoute: Hashable {
    case likedSongs
    case topSongs(limit: Int)
}

/// Dispatches a tapped `YTItem` to playback or a pushed detail route.
/// Collapses the per-tab `handleItemTap`/`openItem` switches (Home/Search/Explore).
enum YTItemRouter {
    @MainActor
    static func route(
        _ item: YTItem,
        playSong: (SongItem) -> Void,
        appendRoute: (DetailRoute) -> Void
    ) {
        let network = NetworkMonitor.shared
        // Sin conexion lo descargado suena y lo demas avisa, en vez de fallar en silencio.
        func canPlay(_ videoId: String) -> Bool {
            DownloadManager.shared.isDownloaded(videoId: videoId)
                || network.requireConnection(NSLocalizedString("No connection: this song isn't downloaded.", comment: ""))
        }
        switch item {
        case .song(let s):
            if canPlay(s.videoId) { playSong(s) }
        case .episode(let e):
            if canPlay(e.videoId) { playSong(e.toSongItem()) }
        case .album(let a):
            if network.requireConnection() { appendRoute(.album(browseId: a.browseId)) }
        case .artist(let a):
            if network.requireConnection() { appendRoute(.artist(browseId: a.browseId)) }
        case .playlist(let p):
            if network.requireConnection() { appendRoute(.playlist(playlistId: p.id)) }
        case .podcast(let p):
            if network.requireConnection() { appendRoute(.podcast(browseId: p.browseId)) }
        }
    }
}

enum TopPeriod: String, CaseIterable, Hashable, Identifiable {
    case allTime = "All Time"
    case year = "Past Year"
    case month = "Past Month"
    case day = "Past 24 Hours"

    var id: String { rawValue }
    var displayName: String { rawValue }

    var dateFrom: Date {
        let now = Date()
        switch self {
        case .allTime: return Date.distantPast
        case .year: return Calendar.current.date(byAdding: .year, value: -1, to: now) ?? now
        case .month: return Calendar.current.date(byAdding: .month, value: -1, to: now) ?? now
        case .day: return Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now
        }
    }
}
