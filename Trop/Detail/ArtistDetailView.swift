//
//  ArtistDetailView.swift
//  Trop
//
//  Created by 686udjie on 03/07/2026.
//

import Nuke
import SwiftUI

// MARK: - View Model

@MainActor
@Observable
final class ArtistDetailViewModel {
    let browseId: String
    var artist: ArtistDetailInfo?
    var isLoading = true
    var error: Error?


    init(browseId: String) {
        self.browseId = browseId
    }

    /// Fetches artist browse page from InnerTube and parses the response.
    func load() async {
        isLoading = true
        error = nil

        do {
            let json = try await YouTubeRead.browse(browseId: browseId)
            let parsed = Self.parseArtistDetail(from: json, browseId: browseId)
            Self.preloadHeroArtwork(for: parsed.thumbnailUrl)
            artist = parsed
            isLoading = false
        } catch {
            self.error = error
            isLoading = false
        }
    }
}

// MARK: - Parser

extension ArtistDetailViewModel {
    /// Parses InnerTube browse JSON into an ArtistDetailInfo.
    /// Handles both musicImmersiveHeaderRenderer and musicResponsiveHeaderRenderer for the header,
    /// then extracts top songs from musicShelfRenderer and albums, singles, videos,
    /// playlists and related artists from musicCarouselShelfRenderer shelves.
    static func parseArtistDetail(from json: [String: Any], browseId: String) -> ArtistDetailInfo {
        var name = "Unknown Artist"
        var thumbnailUrl: String?
        var subscriberCountText: String?
        var descriptionText: String?
        var isSubscribed = false
        var songs: [SongItem] = []
        var buckets = ArtistCarouselBuckets()
        var monthlyListenersText: String?
        var mix: (playlistId: String, videoId: String?)?
        var songsTitle: String?
        var songsMoreId: String?
        var shelves: [ArtistShelf] = []

        // --- Header ---
        // Artist pages can use either an immersive header (large background image)
        // or a responsive header (smaller, more compact).
        if let header = json["header"] as? [String: Any] {
            if let immersive = header["musicImmersiveHeaderRenderer"] as? [String: Any] {
                name = InnerTubeJSON.runsText(immersive["title"] as? [String: Any]) ?? "Unknown Artist"
                thumbnailUrl = InnerTubeJSON.musicThumbnailURL(immersive)
                let subscription = extractSubscriptionDetails(from: immersive)
                isSubscribed = subscription.isSubscribed ?? false
                subscriberCountText = subscription.subscriberCountText
                monthlyListenersText = InnerTubeJSON.runsText(immersive["monthlyListenerCount"] as? [String: Any])
                descriptionText = InnerTubeJSON.runsText(immersive["description"] as? [String: Any])
                mix = extractMix(from: immersive)
            } else if let responsive = header["musicResponsiveHeaderRenderer"] as? [String: Any] {
                name = InnerTubeJSON.runsText(responsive["title"] as? [String: Any]) ?? "Unknown Artist"
                thumbnailUrl = InnerTubeJSON.musicThumbnailURL(responsive)
                let subscription = extractSubscriptionDetails(from: responsive)
                isSubscribed = subscription.isSubscribed ?? false
                subscriberCountText = subscription.subscriberCountText
            }
        }

        if name == "Unknown Artist" || thumbnailUrl == nil,
           let microformat = json["microformat"] as? [String: Any],
           let mfRenderer = microformat["microformatDataRenderer"] as? [String: Any] {
            if name == "Unknown Artist", let mfTitle = mfRenderer["title"] as? String {
                name = mfTitle
            }
            if thumbnailUrl == nil, let thumb = mfRenderer["thumbnail"] as? [String: Any],
               let thumbnails = thumb["thumbnails"] as? [[String: Any]],
               let last = thumbnails.last,
               let url = last["url"] as? String {
                thumbnailUrl = url
            }
            if descriptionText == nil, let desc = mfRenderer["description"] as? String {
                descriptionText = desc
            }
        }

        // --- Sections ---
        if let sections = BrowseLens.browseSections(json) {

            for sectionDict in sections {
                // musicShelfRenderer typically contains a list of songs
                if let shelf = sectionDict["musicShelfRenderer"] as? [String: Any],
                   let items = shelf["contents"] as? [[String: Any]] {
                    songsTitle = InnerTubeJSON.runsText(shelf["title"] as? [String: Any])
                    songsMoreId = HomePageParser.extractShelfMoreBrowseId(shelf)
                    for itemDict in items {
                        if let renderer = itemDict["musicResponsiveListItemRenderer"] as? [String: Any],
                           let song = SongItem.from(renderer) {
                            songs.append(song)
                        }
                    }
                }

                // musicCarouselShelfRenderer holds albums, singles, videos,
                // playlists and related artists — classified per shelf below.
                if let carousel = sectionDict["musicCarouselShelfRenderer"] as? [String: Any],
                   let items = carousel["contents"] as? [[String: Any]] {
                    let shelfTitle = extractCarouselTitle(carousel)
                    for itemDict in items {
                        guard let twoRow = itemDict["musicTwoRowItemRenderer"] as? [String: Any] else { continue }
                        classifyCarouselItem(twoRow, shelfTitle: shelfTitle, buckets: &buckets)
                    }
                    if let shelf = parseShelf(carousel, title: shelfTitle, items: items) {
                        shelves.append(shelf)
                    }
                }

                // Algunas paginas traen la descripcion como una seccion mas.
                if descriptionText == nil,
                   let about = sectionDict["musicDescriptionShelfRenderer"] as? [String: Any] {
                    descriptionText = InnerTubeJSON.runsText(about["description"] as? [String: Any])
                }
            }
        }

        return ArtistDetailInfo(
            name: name,
            thumbnailUrl: thumbnailUrl,
            subscriberCountText: subscriberCountText,
            descriptionText: descriptionText,
            isSubscribed: isSubscribed,
            browseId: browseId,
            songs: songs,
            albums: buckets.albums,
            singles: buckets.singles,
            videos: buckets.videos,
            playlists: buckets.playlists,
            relatedArtists: buckets.relatedArtists,
            monthlyListenersText: monthlyListenersText,
            songsTitle: songsTitle,
            songsMoreId: songsMoreId,
            mixPlaylistId: mix?.playlistId,
            mixVideoId: mix?.videoId,
            shelves: shelves
        )
    }

    /// Una seccion tal como la da YouTube: su titulo, sus tarjetas en orden y su "Mas".
    private static func parseShelf(_ carousel: [String: Any], title: String, items: [[String: Any]]) -> ArtistShelf? {
        let tiles = items.compactMap { itemDict -> ArtistTile? in
            let twoRow = itemDict["musicTwoRowItemRenderer"] as? [String: Any]
            // Los canales de usuario no los reconoce el lector general.
            let channel = twoRow.flatMap { row -> YTItem? in
                HomePageParser.extractPageType(row) == "MUSIC_PAGE_TYPE_USER_CHANNEL" ? ArtistItem.from(row).map(YTItem.artist) : nil
            }
            guard let item = channel ?? twoRow.flatMap(HomePageParser.parseTwoRowItem) ?? HomePageParser.parseItems(from: [itemDict]).first
            else { return nil }
            // Sin podcasts.
            switch item {
            case .podcast, .episode: return nil
            default: break
            }
            let subtitle = InnerTubeJSON.runsText(twoRow?["subtitle"] as? [String: Any]) ?? ""
            let ratio = twoRow?["aspectRatio"] as? String ?? ""
            return ArtistTile(item: item, subtitle: subtitle, isWide: ratio.contains("16_9"))
        }
        guard !tiles.isEmpty else { return nil }
        let header = (carousel["header"] as? [String: Any])?["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any]
        let more = header.flatMap(HomePageParser.extractBrowseEndpoint)
        return ArtistShelf(title: title, tiles: tiles, moreBrowseId: more?.browseId, moreParams: more?.params)
    }

    /// El boton "Mix" (la radio del artista) de la cabecera.
    private static func extractMix(from header: [String: Any]) -> (playlistId: String, videoId: String?)? {
        let button = (header["startRadioButton"] as? [String: Any])?["buttonRenderer"] as? [String: Any]
        let endpoint = button?["navigationEndpoint"] as? [String: Any]
        let watch = (endpoint?["watchPlaylistEndpoint"] as? [String: Any]) ?? (endpoint?["watchEndpoint"] as? [String: Any])
        guard let playlistId = watch?["playlistId"] as? String else { return nil }
        return (playlistId, watch?["videoId"] as? String)
    }

    /// Buckets for one artist page's carousel shelves.
    private struct ArtistCarouselBuckets {
        var albums: [AlbumItem] = []
        var singles: [AlbumItem] = []
        var videos: [SongItem] = []
        var playlists: [PlaylistItem] = []
        var relatedArtists: [ArtistItem] = []
    }

    /// Routes one carousel tile into albums, singles, videos, playlists or
    /// related artists based on its page type (and shelf/subtitle hints for
    /// singles & EPs, which share the album page type).
    private static func classifyCarouselItem(
        _ twoRow: [String: Any],
        shelfTitle: String,
        buckets: inout ArtistCarouselBuckets
    ) {
        let pageType = HomePageParser.extractPageType(twoRow)
        switch pageType {
        case "MUSIC_PAGE_TYPE_ALBUM", "MUSIC_PAGE_TYPE_AUDIOBOOK":
            guard let albumItem = AlbumItem.from(twoRow) else { return }
            if isSingleOrEP(shelfTitle: shelfTitle, renderer: twoRow) {
                buckets.singles.append(albumItem)
            } else {
                buckets.albums.append(albumItem)
            }
        case "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL":
            if let artistItem = ArtistItem.from(twoRow) {
                buckets.relatedArtists.append(artistItem)
            }
        case "MUSIC_PAGE_TYPE_PLAYLIST":
            if let playlistItem = PlaylistItem.from(twoRow) {
                buckets.playlists.append(playlistItem)
            }
        default:
            // Music videos expose a watch endpoint instead of a browse page.
            // Las de "De tu biblioteca" son canciones ("Song • Artista"), no videos.
            if pageType == "MUSIC_PAGE_TYPE_VIDEO" || HomePageParser.hasWatchEndpoint(twoRow),
               InnerTubeJSON.runsTexts(twoRow["subtitle"] as? [String: Any]).first != "Song",
               let video = SongItem.from(twoRow) {
                buckets.videos.append(video)
            }
        }
    }

    /// Singles & EPs share the album page type, so the shelf title
    /// ("Singles & EPs") or subtitle ("Single • 2024") decides.
    private static let singleOrEPWords: Set<String> = ["single", "singles", "ep", "eps"]

    private static func words(in text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
    }

    private static func isSingleOrEP(shelfTitle: String, renderer: [String: Any]) -> Bool {
        if words(in: shelfTitle).contains(where: singleOrEPWords.contains) {
            return true
        }
        let subtitleWords = InnerTubeJSON.runsTexts(renderer["subtitle"] as? [String: Any])
            .flatMap { words(in: $0) }
        return subtitleWords.contains(where: singleOrEPWords.contains)
    }

    /// Warms Nuke's cache before the artist screen appears, avoiding a second
    /// visible loading state for the immersive header artwork.
    private static func preloadHeroArtwork(for thumbnailUrl: String?) {
        guard let artworkURL = ArtworkURLs.sized(thumbnailUrl, width: 1200, height: 1200),
              let url = URL(string: artworkURL) else {
            return
        }

        ArtworkLoader.warm(url)
    }

    /// YouTube Music subscription payloads vary: the subscribed state is in `subscriptionButton`, 
    /// the count in `subscriptionButton2`, and older responses include a notification toggle.
    private static func extractSubscriptionDetails(
        from header: [String: Any]
    ) -> (isSubscribed: Bool?, subscriberCountText: String?) {
        var isSubscribed: Bool?
        var subscriberCountText: String?

        let buttons = ["subscriptionButton2", "subscriptionButton"]
            .compactMap { header[$0] as? [String: Any] }

        for button in buttons {
            if let subscribe = button["subscribeButtonRenderer"] as? [String: Any] {
                if isSubscribed == nil {
                    isSubscribed = subscribe["subscribed"] as? Bool
                }

                if subscriberCountText == nil {
                    for key in ["subscriberCountWithSubscribeText", "longSubscriberCountText", "shortSubscriberCountText"] {
                        if let count = InnerTubeJSON.runsText(subscribe[key] as? [String: Any]), !count.isEmpty {
                            subscriberCountText = count
                            break
                        }
                    }
                }
            }

            if let toggle = button["subscriptionNotificationToggleButtonRenderer"] as? [String: Any] {
                if isSubscribed == nil {
                    isSubscribed = toggle["subscribed"] as? Bool
                }
                if subscriberCountText == nil,
                   let count = InnerTubeJSON.runsText(toggle["subscribedText"] as? [String: Any]),
                   !count.isEmpty {
                    subscriberCountText = count
                }
            }
        }

        return (isSubscribed, subscriberCountText)
    }

    /// Extracts the title from a musicCarouselShelfBasicHeaderRenderer.
    private static func extractCarouselTitle(_ carousel: [String: Any]) -> String {
        guard let header = carousel["header"] as? [String: Any],
              let basicHeader = header["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any],
              let title = InnerTubeJSON.runsText(basicHeader["title"] as? [String: Any]) else {
            return "Unknown"
        }
        return title
    }
}

// MARK: - View

struct ArtistDetailView: View {
    let browseId: String
    @State private var viewModel: ArtistDetailViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var scrollOffset: CGFloat = 0
    @State private var linkCopied = false
    @State private var linkResetTask: Task<Void, Never>?
    @State private var pendingRoute: DetailRoute?
    @State private var menuSong: SongItem?
    @State private var loadingMix = false
    @State private var aboutExpanded = false

    private static let barFadeStart: CGFloat = 80
    private static let barFadeDistance: CGFloat = 120

    private var barProgress: CGFloat {
        min(max((scrollOffset - Self.barFadeStart) / Self.barFadeDistance, 0), 1)
    }

    init(browseId: String) {
        self.browseId = browseId
        _viewModel = State(initialValue: ArtistDetailViewModel(browseId: browseId))
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                DetailStateContainer(
                    isLoading: viewModel.isLoading,
                    error: viewModel.error,
                    data: viewModel.artist,
                    noun: "artist",
                    emptyIcon: "music.mic"
                ) { artist in
                    artistContent(for: artist)
                }
            }
            .scrollDisabled(viewModel.isLoading || viewModel.error != nil || viewModel.artist == nil)
            .miniPlayerTracksScroll()
            .onScrollGeometryChange(
                for: CGFloat.self,
                of: { $0.contentOffset.y },
                action: { _, newOffset in
                    scrollOffset = newOffset
                }
            )
            .ignoresSafeArea(edges: .top)
            .toolbar(.hidden, for: .navigationBar)
            .task {
                guard viewModel.isLoading else { return }
                await viewModel.load()
            }
            .reloadWhenBackOnline(hasError: viewModel.error != nil) { await viewModel.load() }
            .detailRouteSheet(item: $pendingRoute)
            .sheet(isPresented: Binding(get: { menuSong != nil }, set: { if !$0 { menuSong = nil } })) {
                if let menuSong {
                    SongMenuSheet(song: menuSong, onNavigate: { pendingRoute = $0 })
                }
            }

            customTopBar
        }
        .onDisappear { linkResetTask?.cancel() }
    }

    private var customTopBar: some View {
        HStack(spacing: 8) {
            topBarBackButton

            if let artist = viewModel.artist {
                Text(artist.name)
                    .font(.headline)
                    .lineLimit(1)
                    .opacity(barProgress)
            }

            Spacer(minLength: 0)

            topBarCopyLinkButton
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            Color(.systemBackground)
                .opacity(barProgress)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        )
        .overlay(alignment: .bottom) {
            Divider()
                .opacity(barProgress)
        }
    }

    private var topBarBackButton: some View {
        topBarCircleButton(
            systemName: "chevron.left",
            accessibilityLabel: "Back",
            action: { dismiss() }
        )
    }

    private var topBarCopyLinkButton: some View {
        topBarCircleButton(
            systemName: linkCopied ? "checkmark" : "link",
            fadedColor: linkCopied ? Color.accentColor : .primary,
            accessibilityLabel: linkCopied ? "Artist link copied" : "Copy artist link",
            action: { copyArtistLink() }
        )
        .disabled(viewModel.artist == nil)
    }

    /// Round top-bar button matching the back chevron: white with shadow over
    /// the banner artwork, crossfading to `fadedColor` as the bar fills in.
    private func topBarCircleButton(
        systemName: String,
        fadedColor: Color = .primary,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action, label: {
            ZStack {
                Image(systemName: systemName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                    .opacity(1 - barProgress)
                Image(systemName: systemName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(fadedColor)
                    .opacity(barProgress)
            }
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
        })
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }

    private func copyArtistLink() {
        guard let artist = viewModel.artist,
              let url = URL(string: "https://music.youtube.com/channel/\(artist.browseId)") else { return }
        UIPasteboard.general.string = url.absoluteString
        linkCopied = true
        linkResetTask?.cancel()
        linkResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            linkCopied = false
        }
    }

    @ViewBuilder
    private func artistContent(for artist: ArtistDetailInfo) -> some View {
        LazyVStack(spacing: 0) {
            header(for: artist)

            if !artist.songs.isEmpty {
                songsSection(for: artist)
            }

            ForEach(Array(artist.shelves.enumerated()), id: \.offset) { _, shelf in
                shelfSection(shelf)
            }

            if let description = artist.descriptionText, !description.isEmpty {
                aboutSection(description: description)
            }

            if artist.songs.isEmpty && artist.shelves.isEmpty {
                VStack(spacing: 8) {
                    Spacer().frame(height: 40)
                    Text("No content found")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func header(for artist: ArtistDetailInfo) -> some View {
        if horizontalSizeClass == .regular {
            GeometryReader { proxy in
                headerBanner(
                    for: artist,
                    size: CGSize(width: proxy.size.width, height: Self.iPadBannerHeight)
                )
            }
            .frame(height: Self.iPadBannerHeight)
            .accessibilityElement(children: .contain)
        } else {
            // iPhone: full-width square banner.
            GeometryReader { proxy in
                headerBanner(for: artist, size: proxy.size)
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityElement(children: .contain)
        }
    }

    private static let iPadBannerHeight: CGFloat = 400

    private func headerBanner(for artist: ArtistDetailInfo, size: CGSize) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color(.systemGray5)

            AsyncImageView(
                url: ArtworkURLs.sized(artist.thumbnailUrl, width: 1200, height: 1200),
                contentMode: .fill
            )
            .frame(width: size.width, height: size.height)
            .clipped()

            LinearGradient(
                colors: [.clear, .black.opacity(0.18), .black.opacity(0.78)],
                startPoint: .center,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(artist.name)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)

                    if let listeners = artist.monthlyListenersText {
                        Text(ServerText.localizeSubtitle(listeners))
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 12) {
                    Button(action: { toggleSubscribe(artist) }, label: {
                        HStack(spacing: 8) {
                            Text(artist.isSubscribed ? "Subscribed" : "Subscribe")
                                .font(.subheadline.weight(.bold))
                            if let count = subscriberCount(artist.subscriberCountText) {
                                Text(verbatim: count)
                                    .font(.subheadline)
                                    .opacity(0.7)
                            }
                        }
                        .foregroundStyle(artist.isSubscribed ? Color.white : Color.black)
                        .padding(.horizontal, 20)
                        .frame(height: 44)
                        .background(
                            Capsule()
                                .fill(artist.isSubscribed ? Color.clear : Color.white)
                        )
                        .overlay(
                            Capsule()
                                .stroke(.white, lineWidth: artist.isSubscribed ? 1.5 : 0)
                        )
                    })
                    .buttonStyle(PressableButtonStyle())

                    Spacer(minLength: 0)

                    if let mix = artist.mixPlaylistId {
                        Button(action: { playMix(mix, videoId: artist.mixVideoId) }, label: {
                            Group {
                                if loadingMix {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "dot.radiowaves.left.and.right")
                                        .font(.title3.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 52, height: 52)
                            .background(Circle().fill(.white.opacity(0.18)))
                        })
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel("Mix")
                    }

                    Button(action: { shufflePlay(artist) }, label: {
                        Image(systemName: "shuffle")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(SettingsStore.shared.accentOnColor)
                            .frame(width: 52, height: 52)
                            .background(Circle().fill(Color.accentColor))
                    })
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("Shuffle artist")
                }
            }
            .padding(.horizontal, horizontalSizeClass == .regular ? 32 : 20)
            .padding(.bottom, 24)
        }
    }

    /// Solo la cifra ("94,4 K"): la palabra ya la dice el boton.
    private func subscriberCount(_ text: String?) -> String? {
        guard let first = text?.split(separator: " ").first else { return nil }
        return ServerText.localizeSubtitle(String(first))
    }

    @ViewBuilder
    private func aboutSection(description: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey("About"))
                .font(.title2)
                .fontWeight(.bold)

            Text(description)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .lineLimit(aboutExpanded ? nil : 4)

            Button(action: { aboutExpanded.toggle() }, label: {
                Text(aboutExpanded ? LocalizedStringKey("Show less") : LocalizedStringKey("More"))
                    .font(.subheadline.weight(.semibold))
            })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
    }

    private func sectionHeader(_ title: String, more: DetailRoute?, moreLabel: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: ServerText.localizeSectionTitle(title))
                .font(.title2)
                .fontWeight(.bold)
            Spacer(minLength: 8)
            if let more {
                NavigationLink(value: more) {
                    Text(moreLabel)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .overlay(Capsule().stroke(Color.secondary.opacity(0.4), lineWidth: 1))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func songsSection(for artist: ArtistDetailInfo) -> some View {
        let title = artist.songsTitle ?? "Top songs"
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader(
                title,
                more: artist.songsMoreId.map { moreRoute(browseId: $0, params: nil, title: title) },
                moreLabel: "Show all"
            )
            .padding(.top, 20)
            .padding(.bottom, 4)

            ForEach(Array(artist.songs.enumerated()), id: \.offset) { _, song in
                SongRowView(
                    song: song,
                    artSize: 48,
                    onTap: { playSong(song) },
                    onNavigate: { pendingRoute = $0 },
                    detailed: true,
                    spellsPlays: true
                )
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private func shelfSection(_ shelf: ArtistShelf) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(
                shelf.title,
                more: shelf.moreBrowseId.map { moreRoute(browseId: $0, params: shelf.moreParams, title: shelf.title) },
                moreLabel: "More"
            )
            .padding(.top, 24)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(shelf.tiles.enumerated()), id: \.offset) { _, tile in
                        tileView(tile, in: shelf)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func tileView(_ tile: ArtistTile, in shelf: ArtistShelf) -> some View {
        switch tile.item {
        case .song(let song):
            Button(action: { play(song, in: shelf) }, label: {
                tileContent(tile, width: tile.isWide ? 220 : 156, height: tile.isWide ? 124 : 156, explicit: song.isExplicit)
            })
            .buttonStyle(PressableButtonStyle())
            .songContextMenu(song) { menuSong = song }
        case .album(let album):
            NavigationLink(value: DetailRoute.album(browseId: album.browseId)) {
                tileContent(tile, width: 156, height: 156, explicit: album.isExplicit)
            }
            .buttonStyle(PressableButtonStyle())
        case .playlist(let playlist):
            NavigationLink(value: DetailRoute.playlist(playlistId: playlist.id)) {
                tileContent(tile, width: 156, height: 156, explicit: false)
            }
            .buttonStyle(PressableButtonStyle())
        case .artist(let related):
            NavigationLink(value: DetailRoute.artist(browseId: related.browseId)) {
                VStack(spacing: 6) {
                    AsyncImageView(url: related.thumbnailUrl)
                        .frame(width: 130, height: 130)
                        .clipShape(Circle())
                    Text(related.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(verbatim: ServerText.localizeSubtitle(tile.subtitle))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                .frame(width: 130)
            }
            .buttonStyle(PressableButtonStyle())
        default:
            EmptyView()
        }
    }

    private func tileContent(_ tile: ArtistTile, width: CGFloat, height: CGFloat, explicit: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // En los videos, su fotograma (no la caratula del audio).
            AsyncImageView(url: tile.isWide ? tile.item.thumbnailUrl : AudioCounterpartStore.shared.thumbnailURL(for: tile.item), keepsVideoFrame: tile.isWide)
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.bottom, 2)
            Text(tile.item.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            HStack(spacing: 4) {
                if explicit {
                    ExplicitBadge()
                }
                Text(verbatim: ServerText.localizeSubtitle(tile.subtitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
    }

    // MARK: - Actions

    private func moreRoute(browseId: String, params: String?, title: String) -> DetailRoute {
        if browseId.hasPrefix("VL") { return .playlist(playlistId: browseId) }
        if browseId.hasPrefix("MPRE") { return .album(browseId: browseId) }
        return .browseList(browseId: browseId, params: params, title: ServerText.localizeSectionTitle(title))
    }

    private func shufflePlay(_ artist: ArtistDetailInfo) {
        PlaybackQueue.playShuffled(artist.songs, log: Log.artistDetail, context: "Shuffle playback")
    }

    private func playSong(_ song: SongItem) {
        guard let artist = viewModel.artist else { return }
        PlaybackQueue.play(song, in: artist.songs, log: Log.artistDetail, context: "Playback")
    }

    private func play(_ song: SongItem, in shelf: ArtistShelf) {
        let songs = shelf.tiles.compactMap { tile -> SongItem? in
            if case .song(let item) = tile.item { return item }
            return nil
        }
        PlaybackQueue.play(song, in: songs, log: Log.artistDetail, context: "Video playback")
    }

    /// El boton "Mix" de YouTube: la mezcla que genera con este artista.
    private func playMix(_ playlistId: String, videoId: String?) {
        guard !loadingMix else { return }
        loadingMix = true
        Task { @MainActor in
            defer { loadingMix = false }
            let songs = (try? await PersonalizationService.shared.fetchMix(playlistId: playlistId, videoId: videoId)) ?? []
            if songs.isEmpty { PlaybackReport.record("mix del artista \(browseId): sin canciones (\(playlistId))") }
            PlaybackQueue.play(songs, log: Log.artistDetail, context: "Artist mix")
        }
    }

    private func toggleSubscribe(_ artist: ArtistDetailInfo) {
        loggedTask(Log.artistDetail, "Subscribe failed") {
            let channelId = artist.browseId
            let entity = ArtistEntity(
                id: artist.browseId,
                name: artist.name,
                thumbnailUrl: artist.thumbnailUrl,
                bookmarkedAt: artist.isSubscribed ? nil : Date(),
                isPodcastChannel: false,
                channelId: channelId
            )
            try await DatabaseService.shared.insertOrReplace(entity)

            if artist.isSubscribed {
                try await SyncBridge.mutations.unsubscribeArtist(channelId: channelId, artistId: artist.browseId)
            } else {
                try await SyncBridge.mutations.subscribeArtist(channelId: channelId, artistId: artist.browseId)
            }

            await MainActor.run {
                if var current = viewModel.artist {
                    current.isSubscribed.toggle()
                    viewModel.artist = current
                }
            }
        }
    }
}
