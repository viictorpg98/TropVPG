//
//  TasteProfileView.swift
//  Trop
//
//  "Tus gustos": tu estilo, las canciones que tienes en bucle, los artistas nuevos, donde das mas "me gusta", a quien escuchas mas, que canciones tiene
//  la app en descanso (se pueden recuperar) y que artistas salen menos (se pueden olvidar). La "foto" de cada artista es la caratula de su cancion mas
//  oida, como en "Tu año": no se pide nada a YouTube. La musica de dormir no cuenta.
//

import SwiftUI

private let lime = Color(red: 0.78, green: 0.95, blue: 0.24)
private let skyBlue = Color(red: 0.36, green: 0.74, blue: 1.0)
private let hotPink = Color(red: 1.0, green: 0.42, blue: 0.62)
private let lilac = Color(red: 0.72, green: 0.6, blue: 1.0)
private let peach = Color(red: 1.0, green: 0.72, blue: 0.5)
private let sunny = Color(red: 1.0, green: 0.86, blue: 0.3)

private let palette = [lime, skyBlue, hotPink, lilac, peach, sunny]

private func localized(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: arguments)
}

/// Lo que se ha oido de un artista en el periodo.
private struct HeardArtist: Identifiable {
    let id: String
    let name: String
    let milliseconds: Int64
    let cover: String?

    var time: String {
        let minutes = Int(milliseconds / 60_000)
        return minutes >= 60 ? localized("%d h %d min", minutes / 60, minutes % 60) : localized("%d min", minutes)
    }
}

/// Una cancion que se repite en el periodo.
private struct LoopSong: Identifiable {
    let id: String
    let title: String
    let artist: String
    let cover: String?
    let plays: Int
    let days: Int
}

/// Un artista con su numero (me gusta, o reproducciones si es nuevo).
private struct CountedArtist: Identifiable {
    let id: String
    let name: String
    let cover: String?
    let count: Int
}

private struct StyleShare: Identifiable {
    let id: String
    let share: Double
}

private func firstArtistName(_ names: String) -> String {
    names.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
}

struct TasteProfileView: View {
    @State private var artists: [HeardArtist] = []
    @State private var loops: [LoopSong] = []
    @State private var newArtists: [CountedArtist] = []
    @State private var likedArtists: [CountedArtist] = []
    @State private var styles: [StyleShare] = []
    @State private var loadingStyles = false
    @State private var summary = TasteSummary()
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Last 30 Days").font(.subheadline).foregroundStyle(.secondary)
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                } else if artists.isEmpty {
                    Text("Nothing learned yet.").foregroundStyle(.secondary)
                } else {
                    styleSection
                    loopSection
                    newSection
                    likedSection
                    header("Your Artists")
                    podium
                    if podiumCount == 3, artists.count > podiumCount {
                        otherArtists
                    }
                }
                if !loading {
                    header("Resting")
                    if summary.resting.isEmpty {
                        Text("Nothing resting. Songs you skip early show up here.").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        ForEach(summary.resting) { song in restingRow(song) }
                    }
                    if !summary.lowered.isEmpty {
                        header("Playing Less")
                        ForEach(summary.lowered) { artist in loweredRow(artist) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .navigationTitle("Your Taste")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .task { await load() }
    }

    @ViewBuilder
    private var styleSection: some View {
        if !styles.isEmpty {
            header("Your Style")
            GeometryReader { geometry in
                let width = geometry.size.width - CGFloat(styles.count - 1) * 2
                HStack(spacing: 2) {
                    ForEach(Array(styles.enumerated()), id: \.element.id) { index, style in
                        Rectangle()
                            .fill(palette[index % palette.count])
                            .frame(width: max(3, width * CGFloat(style.share)))
                    }
                }
            }
            .frame(height: 26)
            .clipShape(Capsule())
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 8) {
                ForEach(Array(styles.enumerated()), id: \.element.id) { index, style in
                    HStack(spacing: 6) {
                        Circle().fill(palette[index % palette.count]).frame(width: 10, height: 10)
                        Text(LocalizedStringKey(style.id))
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text("\(Int((style.share * 100).rounded())) %")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } else if loadingStyles {
            header("Your Style")
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var loopSection: some View {
        if !loops.isEmpty {
            header("On Repeat")
            ForEach(Array(loops.enumerated()), id: \.element.id) { index, song in
                HStack(spacing: 12) {
                    AsyncImageView(url: song.cover)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(song.plays)×")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(palette[index % palette.count])
                        Text(song.days == 1 ? localized("1 day") : localized("%d days", song.days))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var newSection: some View {
        if !newArtists.isEmpty {
            header("New These Two Weeks")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(newArtists.enumerated()), id: \.element.id) { index, artist in
                        bubble(artist.cover, name: artist.name, detail: localized("%d plays", artist.count), color: palette[index % palette.count])
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private var likedSection: some View {
        if !likedArtists.isEmpty {
            header("Where You Like the Most")
            let top = max(likedArtists.first?.count ?? 1, 1)
            ForEach(Array(likedArtists.enumerated()), id: \.element.id) { index, artist in
                HStack(spacing: 12) {
                    photo(artist.cover, size: 40, ring: palette[index % palette.count])
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(artist.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 8)
                            Label("\(artist.count)", systemImage: "heart.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(hotPink)
                        }
                        GeometryReader { geometry in
                            Capsule()
                                .fill(palette[index % palette.count])
                                .frame(width: max(6, geometry.size.width * CGFloat(artist.count) / CGFloat(top)))
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
    }

    private var otherArtists: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(artists.enumerated()).dropFirst(podiumCount), id: \.element.id) { index, artist in
                    bubble(artist.cover, name: artist.name, detail: artist.time, color: palette[index % palette.count])
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func bubble(_ cover: String?, name: String, detail: String, color: Color) -> some View {
        VStack(spacing: 4) {
            photo(cover, size: 64, ring: color)
            Text(name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 84)
    }

    private var podiumCount: Int { artists.count >= 3 ? 3 : 0 }

    @ViewBuilder
    private var podium: some View {
        if podiumCount == 3 {
            HStack(alignment: .bottom, spacing: 8) {
                podiumSpot(artists[1], size: 82, color: skyBlue)
                podiumSpot(artists[0], size: 112, color: lime)
                podiumSpot(artists[2], size: 82, color: hotPink)
            }
        } else {
            ForEach(Array(artists.enumerated()), id: \.element.id) { index, artist in
                artistRow(artist, color: palette[index % palette.count])
            }
        }
    }

    private func photo(_ url: String?, size: CGFloat, ring: Color) -> some View {
        AsyncImageView(url: url)
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(ring, lineWidth: 3))
    }

    private func podiumSpot(_ artist: HeardArtist, size: CGFloat, color: Color) -> some View {
        VStack(spacing: 6) {
            photo(artist.cover, size: size, ring: color)
            Text(artist.name)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(artist.time).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 22, weight: .black, design: .rounded))
            .padding(.top, 12)
    }

    private func artistRow(_ artist: HeardArtist, color: Color) -> some View {
        HStack(spacing: 12) {
            photo(artist.cover, size: 46, ring: color)
            Text(artist.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            Text(artist.time).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func restingRow(_ song: TasteSong) -> some View {
        let why = song.occasions >= 2
            ? localized("%@, skipped %d times", song.artist, song.occasions)
            : localized("%@, skipped just now", song.artist)
        return card(title: song.title, detail: why) {
            Button {
                TasteMemory.shared.restore(songKey: song.id)
                reloadSummary()
            } label: {
                Text("Bring Back")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(sunny, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func loweredRow(_ artist: TasteArtist) -> some View {
        let why = artist.whole == 0
            ? localized("%d songs skipped, none in full", artist.skipped)
            : localized("%d songs skipped, %d in full", artist.skipped, artist.whole)
        return card(title: artist.id.capitalized, detail: why) {
            Button {
                TasteMemory.shared.forget(artistKey: artist.id)
                reloadSummary()
            } label: {
                Text("Forget").font(.system(size: 13, weight: .bold)).foregroundStyle(hotPink)
            }
            .buttonStyle(.plain)
        }
    }

    private func card<Action: View>(title: String, detail: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            action()
        }
        .padding(12)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private var periodStart: Date { Date().addingTimeInterval(-30 * 86_400) }

    private func reloadSummary() {
        summary = TasteMemory.shared.summary(since: periodStart)
    }

    /// Todo sale de la tabla `event` (canciones oidas 30 s o mas) y de tus "me gusta"; la musica de dormir no cuenta.
    private func load() async {
        reloadSummary()
        let all = (try? await DatabaseService.shared.fetchEventRows(since: nil)) ?? []
        let rows = all.filter { !SleepFilter.shared.isSleep(videoId: $0.songId) }
        let songRows = (try? await DatabaseService.shared.songKeyRows()) ?? []
        let likedIds = Set(LikeStore.shared.liked.filter { $0.value }.keys)
        let liked = songRows.filter { ($0.liked || likedIds.contains($0.id)) && !SleepFilter.shared.isSleep(videoId: $0.id) }
        let ids = Set(rows.map(\.songId)).union(liked.map(\.id))
        let info = (try? await DatabaseService.shared.songInfo(ids: Array(ids))) ?? [:]

        let start = periodStart
        let recent = rows.filter { $0.date >= start }
        artists = heardArtists(recent, info: info)
        loops = loopSongs(recent, info: info)
        newArtists = discovered(rows, liked: liked, info: info)
        likedArtists = mostLiked(liked, info: info)
        artists = Array(artists.prefix(12))
        loading = false
        await loadStyles(recent, info: info)
    }

    private func heardArtists(_ rows: [EventRow], info: [String: SongInfoRow]) -> [HeardArtist] {
        var perSong: [String: Int64] = [:]
        for row in rows { perSong[row.songId, default: 0] += row.milliseconds }
        var totals: [String: (name: String, milliseconds: Int64, best: Int64, cover: String?)] = [:]
        for (id, milliseconds) in perSong {
            guard let song = info[id] else { continue }
            let name = firstArtistName(song.artist)
            let key = HiddenArtists.normalize(name)
            guard !key.isEmpty else { continue }
            var entry = totals[key] ?? (name: name, milliseconds: 0, best: 0, cover: nil)
            entry.milliseconds += milliseconds
            if milliseconds > entry.best {
                entry.best = milliseconds
                entry.cover = song.thumbnail
            }
            totals[key] = entry
        }
        return totals
            .map { HeardArtist(id: $0.key, name: $0.value.name, milliseconds: $0.value.milliseconds, cover: $0.value.cover) }
            .filter { $0.milliseconds >= 60_000 }
            .sorted { $0.milliseconds > $1.milliseconds }
    }

    /// Las que mas veces han sonado (4 o mas), contando como la misma cancion sus distintas subidas.
    private func loopSongs(_ rows: [EventRow], info: [String: SongInfoRow]) -> [LoopSong] {
        let calendar = Calendar.current
        var plays: [String: Int] = [:]
        var days: [String: Set<Date>] = [:]
        var sample: [String: SongInfoRow] = [:]
        for row in rows {
            guard let song = info[row.songId] else { continue }
            let key = SleepSuspicion.songKey(title: song.title, artist: song.artist)
            plays[key, default: 0] += 1
            days[key, default: []].insert(calendar.startOfDay(for: row.date))
            sample[key] = song
        }
        return plays
            .filter { $0.value >= 4 }
            .compactMap { key, count -> LoopSong? in
                guard let song = sample[key] else { return nil }
                return LoopSong(id: key, title: song.title, artist: song.artist, cover: song.thumbnail, plays: count, days: days[key]?.count ?? 1)
            }
            .sorted { ($0.plays, $0.days, $1.id) > ($1.plays, $1.days, $0.id) }
            .prefix(5)
            .map { $0 }
    }

    /// Artistas que no habian sonado antes de estos 14 dias (y sin "me gusta" de antes). Con menos de un mes de historial todo seria "nuevo": nada.
    private func discovered(_ rows: [EventRow], liked: [SongKeyRow], info: [String: SongInfoRow]) -> [CountedArtist] {
        let cutoff = Date().addingTimeInterval(-14 * 86_400)
        guard let oldest = rows.map(\.date).min(), oldest < Date().addingTimeInterval(-28 * 86_400) else { return [] }
        var old = Set<String>()
        var fresh: [String: (name: String, cover: String?, plays: Int)] = [:]
        let recentIds = Set(rows.filter { $0.date >= cutoff }.map(\.songId))
        for row in rows {
            guard let song = info[row.songId] else { continue }
            let name = firstArtistName(song.artist)
            let key = HiddenArtists.normalize(name)
            guard !key.isEmpty else { continue }
            if row.date < cutoff {
                old.insert(key)
            } else {
                var entry = fresh[key] ?? (name: name, cover: song.thumbnail, plays: 0)
                entry.plays += 1
                fresh[key] = entry
            }
        }
        for song in liked where !recentIds.contains(song.id) {
            old.insert(HiddenArtists.normalize(firstArtistName(song.artist)))
        }
        return fresh
            .filter { !old.contains($0.key) && $0.value.plays >= 2 }
            .map { CountedArtist(id: $0.key, name: $0.value.name, cover: $0.value.cover, count: $0.value.plays) }
            .sorted { ($0.count, $1.id) > ($1.count, $0.id) }
            .prefix(10)
            .map { $0 }
    }

    private func mostLiked(_ liked: [SongKeyRow], info: [String: SongInfoRow]) -> [CountedArtist] {
        var songs: [String: Set<String>] = [:]
        var names: [String: String] = [:]
        var covers: [String: String] = [:]
        for song in liked {
            let name = firstArtistName(song.artist)
            let key = HiddenArtists.normalize(name)
            guard !key.isEmpty else { continue }
            songs[key, default: []].insert(SleepSuspicion.songKey(title: song.title, artist: song.artist))
            names[key] = name
            if covers[key] == nil, let cover = info[song.id]?.thumbnail { covers[key] = cover }
        }
        return songs
            .filter { $0.value.count >= 2 }
            .map { CountedArtist(id: $0.key, name: names[$0.key] ?? $0.key, cover: covers[$0.key], count: $0.value.count) }
            .sorted { ($0.count, $1.id) > ($1.count, $0.id) }
            .prefix(5)
            .map { $0 }
    }

    /// El reparto por estilos, ponderado por minutos. Si se conoce menos de la mitad de lo oido, no se ensena.
    private func loadStyles(_ rows: [EventRow], info: [String: SongInfoRow]) async {
        let heard = heardArtists(rows, info: info)
        guard !heard.isEmpty else { return }
        styles = shares(heard, known: TasteStyles.cached)
        loadingStyles = styles.isEmpty
        let known = await TasteStyles.classify(heard.map { (key: $0.id, name: $0.name) })
        styles = shares(heard, known: known)
        loadingStyles = false
    }

    private func shares(_ heard: [HeardArtist], known: [String: String]) -> [StyleShare] {
        let total = heard.reduce(Int64(0)) { $0 + $1.milliseconds }
        var perStyle: [String: Int64] = [:]
        for artist in heard {
            guard let style = known[artist.id], style != TasteStyles.unknown else { continue }
            perStyle[style, default: 0] += artist.milliseconds
        }
        let classified = perStyle.values.reduce(0, +)
        guard total > 0, classified * 2 >= total else { return [] }
        var sorted = perStyle.filter { $0.key != "Other" }.sorted { $0.value > $1.value }
        let rest = sorted.dropFirst(5).reduce(perStyle["Other"] ?? 0) { $0 + $1.value }
        sorted = Array(sorted.prefix(5))
        var result = sorted.map { StyleShare(id: $0.key, share: Double($0.value) / Double(classified)) }
        if rest > 0 { result.append(StyleShare(id: "Other", share: Double(rest) / Double(classified))) }
        return result
    }
}
