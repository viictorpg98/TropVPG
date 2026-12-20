//
//  YearInReview.swift
//  Trop
//
//  Los datos de "Tu año": se calculan del historial local (tabla `event`: una fila por cancion oida 30 s o mas) y de los contadores de por vida
//  (ListeningCounters, para la radio y los saltos). La musica de dormir NO entra en los tops ni en las horas (si no, la de cada noche seria siempre
//  la primera): tiene su propia tarjeta. Nada se inventa: lo que no tiene datos no sale.
//

import GRDB
import SwiftUI

enum YearReviewPeriod: String, CaseIterable, Identifiable {
    case thisYear
    case last30
    case all

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .thisYear: return "This Year"
        case .last30: return "Last 30 Days"
        case .all: return "All Time"
        }
    }

    /// Desde cuando cuenta el periodo (nil = todo el historial).
    var start: Date? {
        let calendar = Calendar.current
        switch self {
        case .thisYear: return calendar.date(from: calendar.dateComponents([.year], from: Date()))
        case .last30: return calendar.date(byAdding: .day, value: -30, to: Date())
        case .all: return nil
        }
    }

    var label: String {
        switch self {
        case .thisYear: return String(Calendar.current.component(.year, from: Date()))
        case .last30: return NSLocalizedString("Last 30 Days", comment: "")
        case .all: return NSLocalizedString("All Time", comment: "")
        }
    }
}

struct YearReviewSong: Identifiable {
    let id: String
    let title: String
    let artist: String
    let thumbnail: String?
    let plays: Int
    let firstPlay: Date
}

struct YearReviewArtist: Identifiable {
    var id: String { name }
    let name: String
    let plays: Int
    let thumbnail: String?
}

struct YearReview {
    var period: YearReviewPeriod = .thisYear
    var label = ""
    /// El primer dia con historial (si es mucho despues del inicio del periodo, las tarjetas lo dicen).
    var firstEvent: Date?
    var startsLate = false
    var plays = 0
    var distinctSongs = 0
    var awakeSeconds = 0.0
    var topSongs: [YearReviewSong] = []
    var topArtists: [YearReviewArtist] = []
    /// Que parte de lo oido son los cinco artistas de arriba (0 a 1).
    var topArtistShare = 0.0
    /// Segundos oidos por dia de la semana (0 = lunes).
    var weekdaySeconds = Array(repeating: 0.0, count: 7)
    var strongestWeekday: Int?
    var peakHour: Int?
    var longestStreak = 0
    var nights = 0
    var sleepTopTitle: String?
    var counters = ListeningCounters.Month()
    var countersSince: Date?
    var topRequest: String?
    /// Las portadas de las canciones y artistas de arriba, ya cargadas (para dibujarlas y para compartir la tarjeta como imagen).
    var covers: [String: UIImage] = [:]

    var hasData: Bool { plays >= 5 }
    var hours: Int { Int((awakeSeconds / 3600).rounded()) }
}

/// Una fila del historial: una cancion oida, cuando y cuanto (ms).
struct EventRow: Sendable {
    let songId: String
    let date: Date
    let milliseconds: Int64
}

struct SongInfoRow: Sendable {
    let title: String
    let artist: String
    let thumbnail: String?
}

extension DatabaseService {
    func fetchEventRows(since: Date?) async throws -> [EventRow] {
        try await dbPool.read { db -> [EventRow] in
            let sql: String
            let arguments: StatementArguments
            if let since {
                sql = "SELECT song_id, timestamp, play_time FROM event WHERE timestamp >= ?"
                arguments = [since]
            } else {
                sql = "SELECT song_id, timestamp, play_time FROM event"
                arguments = []
            }
            var rows: [EventRow] = []
            let cursor = try Row.fetchCursor(db, sql: sql, arguments: arguments)
            while let row = try cursor.next() {
                let id: String? = row["song_id"]
                let date: Date? = row["timestamp"]
                let milliseconds: Int64? = row["play_time"]
                guard let id, let date else { continue }
                rows.append(EventRow(songId: id, date: date, milliseconds: milliseconds ?? 0))
            }
            return rows
        }
    }

    /// Cuantas canciones se han oido desde una fecha (la cabecera de Ajustes).
    func eventCount(since: Date) async throws -> Int {
        try await dbPool.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM event WHERE timestamp >= ?", arguments: [since]) ?? 0
        }
    }

    func firstEventDate() async throws -> Date? {
        try await dbPool.read { db in
            try Date.fetchOne(db, sql: "SELECT MIN(timestamp) FROM event")
        }
    }

    func songInfo(ids: [String]) async throws -> [String: SongInfoRow] {
        try await dbPool.read { db -> [String: SongInfoRow] in
            var result: [String: SongInfoRow] = [:]
            var index = 0
            while index < ids.count {
                let chunk = Array(ids[index ..< min(index + 400, ids.count)])
                for song in try SongEntity.fetchAll(db, keys: chunk) {
                    result[song.id] = SongInfoRow(title: song.title, artist: song.artistName ?? "", thumbnail: song.thumbnailUrl)
                }
                index += 400
            }
            return result
        }
    }
}

@MainActor
enum YearReviewBuilder {
    static func build(period: YearReviewPeriod) async -> YearReview {
        var review = YearReview()
        review.period = period
        review.label = period.label
        let start = period.start
        guard let rows = try? await DatabaseService.shared.fetchEventRows(since: start) else { return review }
        review.firstEvent = try? await DatabaseService.shared.firstEventDate()
        if let first = review.firstEvent, let start, first.timeIntervalSince(start) > 14 * 86_400 { review.startsLate = true }

        let calendar = Calendar.current
        var sleepCache: [String: Bool] = [:]
        func isSleep(_ id: String) -> Bool {
            if let known = sleepCache[id] { return known }
            let value = SleepFilter.shared.isSleep(videoId: id)
            sleepCache[id] = value
            return value
        }

        var perSong: [String: (plays: Int, milliseconds: Int64, first: Date)] = [:]
        var sleepPlays: [String: Int] = [:]
        var weekdaySeconds = Array(repeating: 0.0, count: 7)
        var hours = Array(repeating: 0, count: 24)
        var days = Set<Date>()
        var nightDays = Set<Date>()
        var awakeSeconds = 0.0
        var total = 0
        for row in rows {
            let hour = calendar.component(.hour, from: row.date)
            if isSleep(row.songId) {
                sleepPlays[row.songId, default: 0] += 1
                nightDays.insert(calendar.startOfDay(for: row.date.addingTimeInterval(-6 * 3600)))
                continue
            }
            if hour >= 23 || hour < 6 {
                nightDays.insert(calendar.startOfDay(for: row.date.addingTimeInterval(-6 * 3600)))
            }
            total += 1
            let seconds = Double(row.milliseconds) / 1000
            awakeSeconds += seconds
            let weekday = (calendar.component(.weekday, from: row.date) + 5) % 7
            weekdaySeconds[weekday] += seconds
            hours[hour] += 1
            days.insert(calendar.startOfDay(for: row.date))
            var entry = perSong[row.songId] ?? (plays: 0, milliseconds: 0, first: row.date)
            entry.plays += 1
            entry.milliseconds += row.milliseconds
            entry.first = min(entry.first, row.date)
            perSong[row.songId] = entry
        }
        review.plays = total
        review.distinctSongs = perSong.count
        review.awakeSeconds = awakeSeconds
        review.weekdaySeconds = weekdaySeconds
        if weekdaySeconds.contains(where: { $0 > 0 }) {
            review.strongestWeekday = weekdaySeconds.indices.max { weekdaySeconds[$0] < weekdaySeconds[$1] }
        }
        if hours.contains(where: { $0 > 0 }) {
            review.peakHour = hours.indices.max { hours[$0] < hours[$1] }
        }
        review.nights = nightDays.count
        review.longestStreak = longestStreak(of: days, calendar: calendar)

        var ids = Array(perSong.keys)
        if let sleepTop = sleepPlays.max(by: { $0.value < $1.value })?.key { ids.append(sleepTop) }
        let info = (try? await DatabaseService.shared.songInfo(ids: ids)) ?? [:]
        if let sleepTop = sleepPlays.max(by: { $0.value < $1.value })?.key {
            review.sleepTopTitle = info[sleepTop]?.title
        }

        let rankedSongs = perSong.sorted { ($0.value.plays, $0.value.milliseconds) > ($1.value.plays, $1.value.milliseconds) }
        review.topSongs = rankedSongs.prefix(5).compactMap { entry in
            guard let row = info[entry.key] else { return nil }
            return YearReviewSong(
                id: entry.key, title: row.title, artist: row.artist, thumbnail: row.thumbnail,
                plays: entry.value.plays, firstPlay: entry.value.first
            )
        }

        var artistPlays: [String: Int] = [:]
        var artistCover: [String: (plays: Int, thumbnail: String?)] = [:]
        for entry in rankedSongs {
            guard let row = info[entry.key] else { continue }
            let name = row.artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !name.isEmpty else { continue }
            artistPlays[name, default: 0] += entry.value.plays
            if (artistCover[name]?.plays ?? 0) < entry.value.plays { artistCover[name] = (entry.value.plays, row.thumbnail) }
        }
        let rankedArtists = artistPlays.sorted { $0.value > $1.value }.prefix(5)
        review.topArtists = rankedArtists.map { YearReviewArtist(name: $0.key, plays: $0.value, thumbnail: artistCover[$0.key]?.thumbnail) }
        if total > 0 { review.topArtistShare = Double(rankedArtists.reduce(0) { $0 + $1.value }) / Double(total) }

        if period != .last30 {
            let year: Int? = period == .thisYear ? calendar.component(.year, from: Date()) : nil
            review.counters = ListeningCounters.total(year: year)
            review.countersSince = ListeningCounters.since
            review.topRequest = ListeningCounters.topRequests(limit: 1).first?.text
        }

        review.covers = await loadCovers(for: review)
        return review
    }

    private static func longestStreak(of days: Set<Date>, calendar: Calendar) -> Int {
        let sorted = days.sorted()
        var best = 0
        var run = 0
        var previous: Date?
        for day in sorted {
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == day { run += 1 } else { run = 1 }
            best = max(best, run)
            previous = day
        }
        return best
    }

    /// Las portadas de las tarjetas, ya descargadas. Si no llegan a tiempo (mala cobertura), las tarjetas salen sin ellas.
    private static func loadCovers(for review: YearReview) async -> [String: UIImage] {
        var urls: [String] = []
        for song in review.topSongs.prefix(3) { if let url = song.thumbnail { urls.append(url) } }
        for artist in review.topArtists { if let url = artist.thumbnail, !urls.contains(url) { urls.append(url) } }
        let wanted = urls
        let loaded = await SonarMix.withTimeout(seconds: 8) { () async -> [String: UIImage]? in
            await withTaskGroup(of: (String, UIImage?).self) { group in
                for string in wanted {
                    group.addTask {
                        guard let url = URL(string: string) else { return (string, nil) }
                        return (string, try? await ArtworkLoader.image(for: url))
                    }
                }
                var result: [String: UIImage] = [:]
                for await (string, image) in group { if let image { result[string] = image } }
                return result
            }
        }
        return loaded ?? [:]
    }
}
