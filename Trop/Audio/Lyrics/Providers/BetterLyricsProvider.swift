//
//  BetterLyricsProvider.swift
//  Trop
//
//  Adaptado del Trop original. Devuelve la letra sincronizada en TTML.
//

import Foundation

struct BetterLyricsProvider: LyricsProvider {
    let id = "betterlyrics"
    let name = "Better Lyrics"

    func fetch(query: LyricsQuery) async throws -> [LyricLine] {
        guard var components = URLComponents(string: "https://lyrics-api.boidu.dev/getLyrics") else { throw LyricsError.invalidURL }
        var items = [URLQueryItem(name: "s", value: query.title), URLQueryItem(name: "a", value: query.artist)]
        if let album = query.album, !album.isEmpty { items.append(URLQueryItem(name: "al", value: album)) }
        if query.durationSeconds > 0 { items.append(URLQueryItem(name: "d", value: String(query.durationSeconds))) }
        components.queryItems = items
        guard let url = components.url else { throw LyricsError.invalidURL }
        let json = try await LyricsHTTP.getJSON(URLRequest(url: url))
        guard let ttml = json["ttml"] as? String else { throw LyricsError.notFound }
        let lines = LyricsMarkup.parseAny(ttml)
        guard !lines.isEmpty else { throw LyricsError.notFound }
        return lines
    }
}
