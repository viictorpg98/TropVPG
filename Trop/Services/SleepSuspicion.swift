//
//  SleepSuspicion.swift
//  Trop
//
//  Canciones marcadas "de dormir" que quiza se marcaron sin querer: de un artista que oyes de dia o al que das muchos "me gusta", sin ninguna
//  palabra de dormir en el titulo; o la misma cancion que, en otra subida, oyes de dia o te gusta. No quita nada solo: se revisan a mano.
//

import Foundation
import GRDB

/// Lo justo de cada cancion guardada para comparar por titulo y artista.
struct SongKeyRow: Sendable {
    let id: String
    let title: String
    let artist: String
    let liked: Bool
}

extension DatabaseService {
    func songKeyRows() async throws -> [SongKeyRow] {
        try await dbPool.read { db -> [SongKeyRow] in
            try Row.fetchAll(db, sql: "SELECT id, title, artist_name, liked FROM song").compactMap { row -> SongKeyRow? in
                let id: String? = row["id"]
                let title: String? = row["title"]
                let artist: String? = row["artist_name"]
                let liked: Bool? = row["liked"]
                guard let id else { return nil }
                return SongKeyRow(id: id, title: title ?? "", artist: artist ?? "", liked: liked ?? false)
            }
        }
    }
}

struct SleepSuspect: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let reason: String
}

enum SleepSuspicion {
    /// Palabras con las que no se duda de una marca (mas amplias que las del filtro: aqui solo sirven para no preguntar).
    private static let sleepWords = "slow|sleep|rain|lofi|lo-fi|lo fi|reverb|dorm|relax|ambient|beat|piano|night|dream|moon"
    private static let dayPlaysByArtist = 8
    private static let likesByArtist = 3

    /// El titulo sin parentesis y el primer artista: la misma cancion aunque sea otra subida.
    static func songKey(title: String, artist: String) -> String {
        RadioBlocklist.dedupeKey(title: title, artist: firstArtist(artist))
    }

    private static func firstArtist(_ names: String) -> String {
        names.components(separatedBy: ",").first ?? names
    }

    private static func artistKey(_ names: String) -> String {
        HiddenArtists.normalize(firstArtist(names))
    }

    /// Las marcas dudosas, lo ultimo marcado primero.
    static func find() async -> [SleepSuspect] {
        let marks = SleepFilter.shared.allMarks.filter { !SleepFilter.shared.isConfirmed($0.id) }
        guard !marks.isEmpty else { return [] }
        let rows = (try? await DatabaseService.shared.songKeyRows()) ?? []
        let events = (try? await DatabaseService.shared.fetchEventRows(since: nil)) ?? []
        let likedIds = await MainActor.run { Set(LikeStore.shared.liked.filter { $0.value }.keys) }

        let calendar = Calendar.current
        var dayById: [String: Int] = [:]
        for event in events {
            let hour = calendar.component(.hour, from: event.date)
            if hour >= 6, hour < 23 { dayById[event.songId, default: 0] += 1 }
        }

        var dayByArtist: [String: Int] = [:]
        var likesByArtistName: [String: Int] = [:]
        // Por cancion (titulo y artista), contando solo las subidas que no son de dormir.
        var dayByKey: [String: Int] = [:]
        var likedKeys = Set<String>()
        for row in rows {
            let artist = artistKey(row.artist)
            guard !artist.isEmpty else { continue }
            let liked = row.liked || likedIds.contains(row.id)
            if liked { likesByArtistName[artist, default: 0] += 1 }
            guard !SleepFilter.shared.isSleep(videoId: row.id) else { continue }
            let plays = dayById[row.id] ?? 0
            dayByArtist[artist, default: 0] += plays
            let key = songKey(title: row.title, artist: row.artist)
            dayByKey[key, default: 0] += plays
            if liked { likedKeys.insert(key) }
        }

        var found: [SleepSuspect] = []
        for mark in marks.reversed() {
            let artist = artistKey(mark.artist)
            guard !artist.isEmpty else { continue }
            let text = (mark.title + " " + mark.artist).lowercased()
            if text.range(of: sleepWords, options: .regularExpression) != nil { continue }
            let key = songKey(title: mark.title, artist: mark.artist)
            let name = firstArtist(mark.artist)
            let reason: String
            if likedKeys.contains(key) {
                reason = NSLocalizedString("You like this same song in another upload", comment: "")
            } else if (dayByKey[key] ?? 0) >= 2 {
                reason = NSLocalizedString("You play this same song during the day in another upload", comment: "")
            } else if (likesByArtistName[artist] ?? 0) >= likesByArtist {
                reason = String(format: NSLocalizedString("You have %d liked songs by %@", comment: ""), likesByArtistName[artist] ?? 0, name)
            } else if (dayByArtist[artist] ?? 0) >= dayPlaysByArtist {
                reason = String(format: NSLocalizedString("You listen to %@ during the day (%d times)", comment: ""), name, dayByArtist[artist] ?? 0)
            } else {
                continue
            }
            found.append(SleepSuspect(id: mark.id, title: mark.title, artist: mark.artist, reason: reason))
        }
        return found
    }
}
