//
//  TasteProfileView.swift
//  Trop
//
//  "Tus gustos": a quien escuchas mas (minutos del historial local, ultimos 30 dias), que canciones tiene la app en descanso (se pueden recuperar) y que
//  artistas salen menos (se pueden olvidar). La "foto" de cada artista es la caratula de su cancion mas oida, como en "Tu año": no se pide nada a YouTube.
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

struct TasteProfileView: View {
    @State private var artists: [HeardArtist] = []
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
                    podium
                    if artists.count > podiumCount {
                        header("Who You Listen To Most")
                        ForEach(Array(artists.enumerated()).dropFirst(podiumCount), id: \.element.id) { index, artist in
                            artistRow(artist, color: palette[index % palette.count])
                        }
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
        let top = max(artists.first?.milliseconds ?? 1, 1)
        let share = CGFloat(Double(artist.milliseconds) / Double(top))
        let counts = summary.artists[artist.id]
        return HStack(spacing: 12) {
            photo(artist.cover, size: 46, ring: color)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(artist.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(artist.time).font(.footnote).foregroundStyle(.secondary)
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.1))
                        Capsule().fill(color).frame(width: max(6, geometry.size.width * share))
                    }
                }
                .frame(height: 6)
                if let counts, let text = countsText(counts) {
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func countsText(_ counts: TasteArtist) -> String? {
        var parts: [String] = []
        if counts.whole == 1 { parts.append(localized("1 full song")) }
        if counts.whole > 1 { parts.append(localized("%d full songs", counts.whole)) }
        if counts.skipped == 1 { parts.append(localized("1 skipped")) }
        if counts.skipped > 1 { parts.append(localized("%d skipped", counts.skipped)) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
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

    /// Los minutos salen de la tabla `event` (canciones oidas 30 s o mas); la musica de dormir no cuenta.
    private func load() async {
        reloadSummary()
        let rows = (try? await DatabaseService.shared.fetchEventRows(since: periodStart)) ?? []
        var perSong: [String: Int64] = [:]
        for row in rows where !SleepFilter.shared.isSleep(videoId: row.songId) {
            perSong[row.songId, default: 0] += row.milliseconds
        }
        let info = (try? await DatabaseService.shared.songInfo(ids: Array(perSong.keys))) ?? [:]
        var totals: [String: (name: String, milliseconds: Int64, best: Int64, cover: String?)] = [:]
        for (id, milliseconds) in perSong {
            guard let song = info[id] else { continue }
            let name = song.artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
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
        artists = totals
            .map { HeardArtist(id: $0.key, name: $0.value.name, milliseconds: $0.value.milliseconds, cover: $0.value.cover) }
            .filter { $0.milliseconds >= 60_000 }
            .sorted { $0.milliseconds > $1.milliseconds }
            .prefix(12)
            .map { $0 }
        loading = false
    }
}
