//
//  PaxSenixProvider.swift
//  Trop
//
//  Los tiempos de Apple Music a traves de lyrics.paxsenix.org. El identificador de la cancion se busca en la busqueda publica de iTunes
//  (sin claves). Adaptado de BitChord (GPL-3.0).
//

import Foundation

struct PaxSenixProvider: LyricsProvider {
    let id = "paxsenix"
    let name = "PaxSenix"

    private struct SearchResponse: Decodable { let results: [Track] }
    private struct Track: Decodable {
        let trackId: Int?
        let trackName: String?
        let artistName: String?
        let trackTimeMillis: Double?
    }

    func fetch(query: LyricsQuery) async throws -> [LyricLine] {
        guard var search = URLComponents(string: "https://itunes.apple.com/search") else { throw LyricsError.invalidURL }
        search.queryItems = [
            URLQueryItem(name: "term", value: "\(query.title) \(query.artist)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "10")
        ]
        guard let searchURL = search.url else { throw LyricsError.invalidURL }
        let found = try await LyricsHTTP.decoded(SearchResponse.self, URLRequest(url: searchURL))
        let match = found.results.first { track in
            guard let title = track.trackName, let artist = track.artistName else { return false }
            return LyricsMatching.sameRecording(
                query, title: title, artist: artist, duration: (track.trackTimeMillis ?? 0) / 1000, tolerance: 4
            )
        }
        guard let trackId = match?.trackId,
              let url = URL(string: "https://lyrics.paxsenix.org/apple-music/lyrics?id=\(trackId)") else { throw LyricsError.notFound }
        let json = try await LyricsHTTP.getJSON(URLRequest(url: url))
        for key in ["ttmlContent", "elrcMultiPerson", "elrc", "lrc"] {
            guard let raw = json[key] as? String, !raw.isEmpty else { continue }
            let lines = LyricsMarkup.parseAny(raw)
            if !lines.isEmpty { return lines }
        }
        throw LyricsError.notFound
    }
}
