//
//  LyricsPlusProvider.swift
//  Trop
//
//  LyricsPlus: servidores de voluntarios con letra silaba a silaba. Adaptado de BitChord (GPL-3.0).
//

import Foundation

struct LyricsPlusProvider: LyricsProvider {
    let id = "lyricsplus"
    let name = "LyricsPlus"

    /// Se prueban en orden; solo se pasa al siguiente si uno falla (los dos contestaban o habian contestado en diciembre de 2026).
    private static let mirrors = ["https://lyricsplus.binimum.org", "https://lyricsplus.prjktla.my.id"]

    func fetch(query: LyricsQuery) async throws -> [LyricLine] {
        for mirror in Self.mirrors {
            guard var components = URLComponents(string: mirror + "/v2/lyrics/get") else { continue }
            var items = [URLQueryItem(name: "title", value: query.title), URLQueryItem(name: "artist", value: query.artist)]
            if query.durationSeconds > 0 { items.append(URLQueryItem(name: "duration", value: String(query.durationSeconds))) }
            if let album = query.album, !album.isEmpty { items.append(URLQueryItem(name: "album", value: album)) }
            components.queryItems = items
            guard let url = components.url else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            guard let json = try? await LyricsHTTP.getJSON(request) else {
                try Task.checkCancellation()
                continue
            }
            return try parse(json, query: query)
        }
        throw LyricsError.notFound
    }

    private func parse(_ json: [String: Any], query: LyricsQuery) throws -> [LyricLine] {
        // Dice de que cancion es: si no es la pedida (u otra version), no vale.
        if let metadata = json["metadata"] as? [String: Any],
           let title = metadata["title"] as? String, !title.isEmpty,
           let artist = metadata["artist"] as? String, !artist.isEmpty,
           !LyricsMatching.sameRecording(query, title: title, artist: artist, duration: 0, tolerance: 0) {
            throw LyricsError.notFound
        }
        guard let rows = json["lyrics"] as? [[String: Any]] else { throw LyricsError.notFound }
        let lines = rows.compactMap { row -> LyricLine? in
            guard let time = (row["time"] as? NSNumber)?.doubleValue else { return nil }
            let syllables = row["syllabus"] as? [[String: Any]] ?? []
            var lead: [LyricRun] = [], backing: [LyricRun] = []
            for syllable in syllables {
                guard let text = syllable["text"] as? String, let at = (syllable["time"] as? NSNumber)?.doubleValue else { continue }
                let length = (syllable["duration"] as? NSNumber)?.doubleValue ?? 0
                let run = LyricRun(start: at / 1000, end: (at + length) / 1000, raw: text)
                if syllable["isBackground"] as? Bool == true { backing.append(run) } else { lead.append(run) }
            }
            // Aqui las palabras se separan con un espacio al final de su ultima silaba.
            let words = LyricsRuns.words(from: lead)
            if let first = words.first {
                return LyricLine(
                    text: words.map(\.text).joined(separator: " "), startTime: min(time / 1000, first.start),
                    words: words, endTime: words.last?.end, backing: LyricsRuns.words(from: backing)
                )
            }
            guard let text = (row["text"] as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
            let length = (row["duration"] as? NSNumber)?.doubleValue ?? 0
            return LyricLine(text: text, startTime: time / 1000, endTime: length > 0 ? (time + length) / 1000 : nil)
        }
        guard !lines.isEmpty else { throw LyricsError.notFound }
        return lines.sorted { ($0.startTime ?? 0) < ($1.startTime ?? 0) }
    }
}
