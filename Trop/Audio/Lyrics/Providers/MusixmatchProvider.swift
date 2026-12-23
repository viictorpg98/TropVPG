//
//  MusixmatchProvider.swift
//  Trop
//
//  Created by 686udjie on 16/07/2026.
//

// https://github.com/spicetify/cli/blob/main/CustomApps/lyrics-plus/ProviderMusixmatch.js

import Foundation

struct MusixmatchProvider: LyricsProvider {
    let id = "musixmatch"
    let name = "Musixmatch"

    private let baseURL = "https://apic-appmobile.musixmatch.com/ws/1.1/macro.subtitles.get"
    private let tokenURL = "https://apic-appmobile.musixmatch.com/ws/1.1/token.get?app_id=mac-ios-v2.0&"

    // Guest token is fetched once and reused across requests.
    private static var guestToken: String?

    func fetch(query: LyricsQuery) async throws -> [LyricLine] {
        let token = try await fetchToken()
        var components = URLComponents(string: baseURL)!
        let dur = Int(query.duration)
        components.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "namespace", value: "lyrics_richsynched"),
            URLQueryItem(name: "subtitle_format", value: "mxm"),
            URLQueryItem(name: "app_id", value: "mac-ios-v2.0"),
            URLQueryItem(name: "q_track", value: query.title),
            URLQueryItem(name: "q_artist", value: query.artist),
            URLQueryItem(name: "q_artists", value: query.artist),
            URLQueryItem(name: "q_album", value: query.album ?? ""),
            URLQueryItem(name: "q_duration", value: String(dur)),
            URLQueryItem(name: "f_subtitle_length", value: String(dur)),
            URLQueryItem(name: "usertoken", value: token),
            URLQueryItem(name: "optional_calls", value: "track.richsync"),
            URLQueryItem(name: "part", value: "track_lyrics_translation_status,track_structure,track_performer_tagging")
        ]
        // Sin duracion conocida no se manda: un 0 descartaba los subtitulos.
        if dur <= 0 { components.queryItems?.removeAll { $0.name == "q_duration" || $0.name == "f_subtitle_length" } }

        guard let url = components.url else { throw LyricsError.invalidURL }
        var request = URLRequest(url: url)
        applyHeaders(to: &request)

        let json = try await LyricsHTTP.getJSON(request)
        return try parse(json, query: query)
    }

    // MARK: - Token

    private func fetchToken() async throws -> String {
        if let cached = Self.guestToken { return cached }
        guard let url = URL(string: tokenURL) else { throw LyricsError.invalidURL }
        var request = URLRequest(url: url)
        applyHeaders(to: &request)

        let json = try await LyricsHTTP.getJSON(request)
        guard let message = json["message"] as? [String: Any],
              let body = message["body"] as? [String: Any],
              let token = body["user_token"] as? String, !token.isEmpty else {
            throw LyricsError.notFound
        }
        Self.guestToken = token
        return token
    }

    // MARK: - Parsing

    private func parse(_ json: [String: Any], query: LyricsQuery) throws -> [LyricLine] {
        guard let message = json["message"] as? [String: Any],
              let body = message["body"] as? [String: Any],
              let macro = body["macro_calls"] as? [String: Any] else {
            throw LyricsError.notFound
        }

        // Matcher must ==
        guard let matcher = macro["matcher.track.get"] as? [String: Any],
              let mMessage = matcher["message"] as? [String: Any],
              let mHeader = mMessage["header"] as? [String: Any],
              (mHeader["status_code"] as? Int) == 200 else {
            throw LyricsError.notFound
        }

        let mBody = mMessage["body"] as? [String: Any] ?? [:]
        let track = mBody["track"] as? [String: Any] ?? [:]
        // En la segunda busqueda de una version lenta se prueban el titulo y el artista en los dos ordenes, y el buscador de Musixmatch es muy
        // laxo: sin comprobar que es esa cancion se guardaria la letra de otra.
        if query.speedChanged {
            guard let title = track["track_name"] as? String, let artist = track["artist_name"] as? String,
                  LyricsMatching.sameRecording(query, title: title, artist: artist, duration: 0, tolerance: 0) else {
                throw LyricsError.notFound
            }
        }
        if track["instrumental"] as? Bool == true {
            return [LyricLine(text: "♪ Instrumental ♪", startTime: nil)]
        }

        // Restricted lyrics cannot be shown
        if let lyricsCall = macro["track.lyrics.get"] as? [String: Any],
           let lMessage = lyricsCall["message"] as? [String: Any],
           let lBody = lMessage["body"] as? [String: Any],
           let lyrics = lBody["lyrics"] as? [String: Any],
           (lyrics["restricted"] as? Bool) == true {
            throw LyricsError.notFound
        }

        // Palabra a palabra: solo si es la misma grabacion (si no, los tiempos irian corridos).
        if let title = track["track_name"] as? String, let artist = track["artist_name"] as? String,
           LyricsMatching.sameRecording(
               query, title: title, artist: artist, duration: (track["track_length"] as? NSNumber)?.doubleValue ?? 0, tolerance: 4
           ) {
            let words = Self.richsync(macro)
            if !words.isEmpty { return words }
        }

        // Synced
        if let subsCall = macro["track.subtitles.get"] as? [String: Any],
           let sMessage = subsCall["message"] as? [String: Any],
           let sBody = sMessage["body"] as? [String: Any],
           let subList = sBody["subtitle_list"] as? [[String: Any]],
           let first = subList.first,
           let subtitle = first["subtitle"] as? [String: Any],
           let bodyStr = subtitle["subtitle_body"] as? String,
           let data = bodyStr.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let lines = arr.compactMap { item -> LyricLine? in
                guard let text = item["text"] as? String,
                      !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                let time = (item["time"] as? [String: Any])?["total"] as? Double ?? 0
                return LyricLine(text: text, startTime: time > 0 ? time : nil)
            }
            if !lines.isEmpty { return lines }
        }

        // Unsynced
        if let lyricsCall = macro["track.lyrics.get"] as? [String: Any],
           let lMessage = lyricsCall["message"] as? [String: Any],
           let lBody = lMessage["body"] as? [String: Any],
           let lyrics = lBody["lyrics"] as? [String: Any],
           let bodyStr = lyrics["lyrics_body"] as? String {
            let lines = LyricsText.plainLines(bodyStr)
            if !lines.isEmpty { return lines }
        }

        throw LyricsError.notFound
    }

    /// `[{"ts": 13.17, "te": 14.57, "l": [{"c": "Yeah", "o": 0.03}], "x": "Yeah"}]`: los espacios vienen como trozos aparte.
    private static func richsync(_ macro: [String: Any]) -> [LyricLine] {
        guard let call = macro["track.richsync.get"] as? [String: Any],
              let message = call["message"] as? [String: Any],
              let body = message["body"] as? [String: Any],
              let richsync = body["richsync"] as? [String: Any],
              let raw = richsync["richsync_body"] as? String,
              let data = raw.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.compactMap { row -> LyricLine? in
            guard let start = (row["ts"] as? NSNumber)?.doubleValue,
                  let end = (row["te"] as? NSNumber)?.doubleValue,
                  let chunks = row["l"] as? [[String: Any]] else { return nil }
            let pieces = chunks.compactMap { chunk -> (text: String, offset: Double)? in
                guard let text = chunk["c"] as? String else { return nil }
                return (text, (chunk["o"] as? NSNumber)?.doubleValue ?? 0)
            }
            let runs = pieces.enumerated().map { index, piece in
                LyricRun(
                    start: start + piece.offset,
                    end: index + 1 < pieces.count ? start + pieces[index + 1].offset : end,
                    raw: piece.text
                )
            }
            let words = LyricsRuns.words(from: runs)
            guard let first = words.first else { return nil }
            return LyricLine(
                text: words.map(\.text).joined(separator: " "), startTime: min(start, first.start), words: words, endTime: end
            )
        }
    }

    // MARK: - Headers

    private func applyHeaders(to request: inout URLRequest) {
        request.setValue("apic-appmobile.musixmatch.com", forHTTPHeaderField: "Host")
        request.setValue("apic-appmobile.musixmatch.com", forHTTPHeaderField: "authority")
        request.setValue("x-mxm-token-guid=", forHTTPHeaderField: "X-Cookie")
        request.setValue("10.1.1", forHTTPHeaderField: "x-mxm-app-version")
        request.setValue("Musixmatch/2025120901 CFNetwork/3860.300.31 Darwin/25.2.0", forHTTPHeaderField: "X-User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("keep-alive", forHTTPHeaderField: "Connection")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
    }
}
