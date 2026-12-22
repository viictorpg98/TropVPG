//
//  LRCredProvider.swift
//  Trop
//
//  Adaptado del Trop original. Busca por texto en lrc.red y solo acepta una cancion que coincida en titulo, artista y duracion.
//

import Foundation

struct LRCredProvider: LyricsProvider {
    let id = "lrc.red"
    let name = "lrc.red"

    private struct SearchResponse: Decodable { let results: [Candidate] }
    private struct Candidate: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let lyricsUrl: String?
        let timingType: String?

        enum CodingKeys: String, CodingKey {
            case trackName = "track_name"
            case artistName = "artist_name"
            case duration
            case lyricsUrl
            case timingType = "timing_type"
        }
    }

    func fetch(query: LyricsQuery) async throws -> [LyricLine] {
        guard var components = URLComponents(string: "https://lrc.red/api/v1") else { throw LyricsError.invalidURL }
        var items = [URLQueryItem(name: "track", value: query.title), URLQueryItem(name: "artist", value: query.artist)]
        if query.durationSeconds > 0 { items.append(URLQueryItem(name: "duration", value: String(query.durationSeconds))) }
        components.queryItems = items
        guard let url = components.url else { throw LyricsError.invalidURL }
        let response = try await LyricsHTTP.decoded(SearchResponse.self, URLRequest(url: url))
        let fitting = response.results.filter { candidate in
            guard let title = candidate.trackName, let artist = candidate.artistName else { return false }
            let tolerance: Double = candidate.timingType == "word" ? 3 : 6
            return LyricsMatching.sameRecording(
                query, title: title, artist: artist, duration: candidate.duration ?? 0, tolerance: tolerance
            )
        }
        guard let result = fitting.first(where: { $0.timingType == "word" }) ?? fitting.first, let lyricsURL = result.lyricsUrl,
              let resolvedURL = URL(string: lyricsURL.hasPrefix("/") ? "https://lrc.red\(lyricsURL)" : lyricsURL) else {
            throw LyricsError.notFound
        }
        let raw = try await LyricsHTTP.get(URLRequest(url: resolvedURL))
        guard let text = String(data: raw, encoding: .utf8) else { throw LyricsError.decodingFailed }
        let lines = LyricsMarkup.parseAny(text)
        guard !lines.isEmpty else { throw LyricsError.notFound }
        return lines
    }
}
