//
//  YouTubeGridItemView.swift
//  Trop
//
//  Created by 686udjie on 01/07/2026.
//

import SwiftUI

struct YouTubeGridItemView: View {
    var item: YTItem
    var onTap: () -> Void
    var onNavigate: ((DetailRoute) -> Void)?

    @State private var durations = DurationResolver()
    @State private var network = NetworkMonitor.shared
    private let artworkSize: CGFloat = 160

    private var videoId: String? {
        switch item {
        case .song(let s): return s.videoId
        case .episode(let e): return e.videoId
        default: return nil
        }
    }

    /// Los mixes ("Mi supermix"...) llevan debajo los artistas que incluyen, en hasta dos lineas, como en YouTube Music.
    private var subtitleLines: Int {
        if case .playlist = item { return 2 }
        return 1
    }

    private var subtitleText: String {
        switch item {
        case .playlist(let p):
            if PlaylistDetailViewModel.isAutoMix(p.id), let artists = p.author, !artists.isEmpty {
                return ServerText.localizeArtistList(artists)
            }
            return p.subtitle.map(ServerText.localizeSubtitle) ?? ""
        case .song(let s):
            return s.subtitleLine(duration: durations.effectiveDuration(known: s.duration, videoId: videoId))
        case .episode(let e):
            return e.toSongItem().subtitleLine(duration: durations.effectiveDuration(known: e.duration, videoId: videoId))
        case .album(let a):
            return a.subtitle.map(ServerText.localizeSubtitle) ?? a.artists.map(\.name).joined(separator: ", ")
        case .artist(let a):
            return a.subtitle.map(ServerText.localizeSubtitle) ?? ""
        default:
            return ""
        }
    }

    /// Las reproducciones que van en la tarjeta de una cancion, si se saben.
    private var playsSong: SongItem? {
        guard let song = menuSong, song.viewCount != nil else { return nil }
        return song
    }

    /// Canciones y episodios: el menu de opciones al mantener pulsado.
    private var menuSong: SongItem? {
        switch item {
        case .song(let s): return s
        case .episode(let e): return e.toSongItem()
        default: return nil
        }
    }

    /// Sin conexion, lo que no esta descargado (y todo lo que no es una cancion) se ve apagado.
    private var unavailableOffline: Bool {
        guard !network.isOnline else { return false }
        guard let videoId else { return true }
        return !DownloadManager.shared.isDownloaded(videoId: videoId)
    }

    private func handleTap() {
        if let videoId {
            if DownloadManager.shared.isDownloaded(videoId: videoId) {
                onTap()
            } else if network.requireConnection(NSLocalizedString("No connection: this song isn't downloaded.", comment: "")) {
                onTap()
            }
        } else if network.requireConnection() {
            onTap()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AsyncImageView(url: AudioCounterpartStore.shared.thumbnailURL(for: item), keepsVideoFrame: item.keepsVideoFrame)
                .aspectRatio(1, contentMode: .fill)
                .frame(width: artworkSize, height: artworkSize)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .downloadedBadge(videoId: videoId)

            Text(item.title)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.primary)
                .lineLimit(2)

            if let song = playsSong {
                PlaysLine(
                    lead: song.artistNamesDisplay,
                    tail: PlayCountStore.tail(
                        videoId: nil,
                        known: song.viewCount,
                        after: durations.effectiveDuration(known: song.duration, videoId: videoId).formattedDuration
                    )
                )
                .font(.caption2)
                .foregroundColor(.secondary)
            } else if !subtitleText.isEmpty {
                Text(subtitleText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(subtitleLines)
            }
        }
        .frame(width: artworkSize, height: 220, alignment: .top)
        .accessibilityAddTraits(.isButton)
        .opacity(unavailableOffline ? 0.4 : 1)
        .pressableItem(item, onTap: handleTap, onNavigate: onNavigate)
        .onReceive(NotificationCenter.default.publisher(for: .durationDidUpdate)) { notification in
            durations.handleUpdate(notification, videoId: videoId)
        }
    }
}

struct YouTubeListItemView: View {
    @Environment(SettingsStore.self) private var settings
    var item: YTItem
    var onTap: () -> Void
    var onNavigate: ((DetailRoute) -> Void)?
    var detailed: Bool = false

    private var songItem: SongItem? {
        switch item {
        case .song(let s): return s
        case .episode(let e): return e.toSongItem()
        default: return nil
        }
    }

    var body: some View {
        if let song = songItem {
            SongRowView(
                song: song,
                artSize: detailed ? 56 : 48,
                onTap: onTap,
                onNavigate: onNavigate,
                detailed: detailed
            )
        } else {
            HStack(spacing: 12) {
                AsyncImageView(url: AudioCounterpartStore.shared.thumbnailURL(for: item), keepsVideoFrame: item.keepsVideoFrame)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: isArtist ? 24 : 4))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    Text(albumSubtitleText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let url = item.webUrl {
                    Button {
                        UIPasteboard.general.string = url
                    } label: {
                        Text("⋮")
                            .font(.body.weight(.black))
                            .foregroundStyle(settings.accentColor)
                    }
                }
            }
            .pressableItem(item, onTap: onTap, onNavigate: onNavigate)
            .padding(.horizontal, detailed ? 0 : 16)
            .padding(.vertical, 6)
        }
    }

    private var isArtist: Bool {
        if case .artist = item { return true }
        return false
    }

    /// Como en YouTube: "Album • artista • año", los oyentes de un artista, el autor y las visitas de una lista.
    private var albumSubtitleText: String {
        switch item {
        case .album(let a):
            return a.subtitle.map(ServerText.localizeSubtitle) ?? a.artists.map(\.name).joined(separator: ", ")
        case .artist(let a):
            return a.subtitle.map(ServerText.localizeSubtitle) ?? ""
        case .playlist(let p):
            return p.subtitle.map(ServerText.localizeSubtitle) ?? p.author ?? ""
        default:
            return ""
        }
    }
}
