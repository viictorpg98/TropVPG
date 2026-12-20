//
//  UnisonProvider.swift
//  Trop
//
//  Adaptado del Trop original. Primero por el identificador del video; si no hay, por texto validando que sea la misma cancion.
//

import Foundation

struct UnisonProvider: LyricsProvider {
    let id = "unison"
    let name = "Unison"

    private let baseURL = "https://unison.boidu.dev"
    private let maxVariantsToCheck = 8

    func fetch(query: LyricsQuery) async throws -> [LyricLine] {
        if let videoId = query.videoId, !videoId.isEmpty, let lines = try? await lyrics(videoId: videoId), !lines.isEmpty {
            return lines
        }
        var items = [URLQueryItem(name: "song", value: query.title), URLQueryItem(name: "artist", value: query.artist)]
        if let album = query.album, !album.isEmpty { items.append(URLQueryItem(name: "album", value: album)) }
        if query.durationSeconds > 0 { items.append(URLQueryItem(name: "duration", value: String(query.durationSeconds))) }
        let data = try await payload(items)
        if let song = data["song"] as? String, !LyricsMatching.titleMatches(query.title, song) { throw LyricsError.notFound }
        if let artist = data["artist"] as? String, !LyricsMatching.artistMatches(query.artist, artist) { throw LyricsError.notFound }
        let lines = parse(data)
        guard !lines.isEmpty else { throw LyricsError.notFound }
        return lines
    }

    private func lyrics(videoId: String) async throws -> [LyricLine] {
        let data = try await payload([URLQueryItem(name: "v", value: videoId)])
        let lines = parse(data)
        guard !lines.isEmpty else { throw LyricsError.notFound }
        guard !lines.contains(where: { $0.startTime != nil }) else { return lines }
        // Unison ordena por votos, y una version sin sincronizar puede ir por delante de una sincronizada: se prefiere esta ultima.
        if let synced = try? await syncedVariant(videoId: videoId) { return synced }
        return lines
    }

    private func syncedVariant(videoId: String) async throws -> [LyricLine] {
        guard let url = URL(string: "\(baseURL)/lyrics/variants/\(videoId)") else { throw LyricsError.invalidURL }
        let json = try await LyricsHTTP.getJSON(URLRequest(url: url))
        guard (json["success"] as? Bool) == true, let variants = json["data"] as? [[String: Any]] else { throw LyricsError.notFound }
        for variant in variants.prefix(maxVariantsToCheck) {
            let lines = parse(variant)
            if lines.contains(where: { $0.startTime != nil }) { return lines }
        }
        throw LyricsError.notFound
    }

    private func payload(_ queryItems: [URLQueryItem]) async throws -> [String: Any] {
        guard var components = URLComponents(string: "\(baseURL)/lyrics") else { throw LyricsError.invalidURL }
        components.queryItems = queryItems
        guard let url = components.url else { throw LyricsError.invalidURL }
        let json = try await LyricsHTTP.getJSON(URLRequest(url: url))
        guard (json["success"] as? Bool) == true, let data = json["data"] as? [String: Any] else { throw LyricsError.notFound }
        return data
    }

    private func parse(_ data: [String: Any]) -> [LyricLine] {
        guard let raw = data["lyrics"] as? String, !raw.isEmpty else { return [] }
        return LyricsMarkup.parseAny(raw)
    }
}
