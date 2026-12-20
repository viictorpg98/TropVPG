//
//  SimpMusicProvider.swift
//  Trop
//
//  Adaptado del Trop original. Letras sincronizadas buscadas por el identificador del video de YouTube (sin adivinar por texto).
//

import Foundation

struct SimpMusicProvider: LyricsProvider {
    let id = "simpmusic"
    let name = "SimpMusic"

    func fetch(query: LyricsQuery) async throws -> [LyricLine] {
        guard let videoId = query.videoId, !videoId.isEmpty,
              let url = URL(string: "https://api-lyrics.simpmusic.org/v1/\(videoId)") else { throw LyricsError.notFound }
        var request = URLRequest(url: url)
        request.setValue("SimpMusicLyrics/1.0", forHTTPHeaderField: "User-Agent")
        let json = try await LyricsHTTP.getJSON(request)
        guard (json["type"] as? String) == "success", let data = json["data"] as? [[String: Any]] else { throw LyricsError.notFound }
        let candidates = data.compactMap { item -> (String, Int)? in
            // syncedLyrics es LRC limpio por lineas; richSyncLyrics lleva marcas por palabra y solo se usa si falta la otra.
            let raw = [item["syncedLyrics"], item["richSyncLyrics"]].compactMap { $0 as? String }.first { !$0.isEmpty }
            guard let raw else { return nil }
            return (raw, item["durationSeconds"] as? Int ?? 0)
        }
        let wanted = query.durationSeconds
        guard let best = candidates.min(by: { abs($0.1 - wanted) < abs($1.1 - wanted) }) else { throw LyricsError.notFound }
        let lines = LyricsParsing.parseLrc(best.0)
        guard !lines.isEmpty else { throw LyricsError.notFound }
        return lines
    }
}
