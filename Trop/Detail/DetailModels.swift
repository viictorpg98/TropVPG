//
//  DetailModels.swift
//  Trop
//
//  Created by 686udjie on 03/07/2026.
//

import Foundation

/// Parsed detail data for an album page.
struct AlbumDetailInfo {
    var title: String
    var artists: [YTArtist]
    var year: Int?
    var songCount: Int
    var duration: Int
    var thumbnailUrl: String?
    var playlistId: String?
    var browseId: String
    var songs: [SongItem]
}

/// Parsed detail data for an artist page.
struct ArtistDetailInfo {
    var name: String
    var thumbnailUrl: String?
    var subscriberCountText: String?
    var descriptionText: String?
    var isSubscribed: Bool
    var browseId: String
    var songs: [SongItem]
    var albums: [AlbumItem]
    var singles: [AlbumItem] = []
    var videos: [SongItem] = []
    var playlists: [PlaylistItem] = []
    var relatedArtists: [ArtistItem] = []
    var monthlyListenersText: String? = nil
    var songsTitle: String? = nil
    var songsMoreId: String? = nil
    var mixPlaylistId: String? = nil
    var mixVideoId: String? = nil
    /// Las secciones de la pagina, en el orden y con los titulos de YouTube: es lo que se pinta.
    var shelves: [ArtistShelf] = []
}

struct ArtistShelf {
    var title: String
    var tiles: [ArtistTile]
    var moreBrowseId: String?
    var moreParams: String?
}

struct ArtistTile {
    var item: YTItem
    var subtitle: String
    /// Video (caratula apaisada).
    var isWide: Bool
}

/// Parsed detail data for a playlist page.
struct PlaylistDetailInfo {
    var title: String
    var authorName: String?
    var authorBrowseId: String?
    var authorAvatarUrl: String?
    var descriptionText: String?
    var songCount: Int
    var duration: Int
    var thumbnailUrl: String?
    var playlistId: String
    var songs: [SongItem]
    /// YouTube solo manda la cabecera "editable" en las listas propias.
    var isEditable = false
    /// El identificador de cada entrada dentro de la lista (mismo orden que `songs`; vacio si no vino).
    var setVideoIds: [String] = []
    /// `false` mientras siguen llegando paginas.
    var isComplete = true
}

/// Parsed detail data for a podcast page.
struct PodcastDetailInfo {
    var title: String
    var author: String?
    var descriptionText: String?
    var thumbnailUrl: String?
    var browseId: String
    var isSubscribed: Bool
    var episodes: [EpisodeItem]
}
