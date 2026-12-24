//
//  LyricsService.swift
//  Trop
//
//  Created by 686udjie on 16/07/2026.
//

import Foundation

@MainActor
@Observable
final class LyricsState {
    static let shared = LyricsState()

    /// Songs with confirmed lyrics. Populated by preload/fetch.
    var availableVideoIds: Set<String> = []

    private init() {}
}

actor LyricsService {
    static let shared = LyricsService()

    private var cache: [String: LyricsDocument] = [:]
    private var inFlight: [String: Task<LyricsDocument?, Never>] = [:]
    /// Canciones para las que no hubo letra, para no volver a preguntar a todas las fuentes en cada cambio de cancion (precarga y
    /// AutoMix). La que se mira en pantalla (`load`) se busca siempre.
    private var misses: [String: Date] = [:]
    private static let missMemory: TimeInterval = 3600

    private init() {}

    private static func customKey(_ videoId: String) -> String { "lyrics.custom.\(videoId)" }
    private static func customProviderKey(_ videoId: String) -> String { "lyrics.customProvider.\(videoId)" }

    private static let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static func file(_ videoId: String) -> URL { directory.appendingPathComponent("\(videoId).json") }

    // MARK: - Lo guardado

    /// La puesta a mano manda; despues, lo ya encontrado (en memoria o en el disco).
    private func stored(_ videoId: String) -> LyricsDocument? {
        var saved = cache[videoId]
        if saved == nil, let data = try? Data(contentsOf: Self.file(videoId)) {
            saved = try? JSONDecoder().decode(LyricsDocument.self, from: data)
        }
        // Un aviso de "instrumental" guardado como letra, o una de KuGou, Netease o Genius sin comprobar: se borra y se busca de nuevo.
        if let bad = saved, bad.isUnverified || (bad.manualText == nil && LyricsMatching.isInstrumentalNotice(bad.lines)) {
            forget(videoId)
            saved = nil
        }
        // Lo guardado antes de quitar los creditos en chino.
        if let old = saved, old.manualText == nil, (old.searchVersion ?? 1) < LyricsDocument.checkedNow {
            let lines = LyricsMatching.withoutChineseCredits(old.lines)
            if lines.isEmpty {
                forget(videoId)
                saved = nil
            } else {
                saved?.lines = lines
            }
        }
        if let raw = UserDefaults.standard.string(forKey: Self.customKey(videoId)) {
            // Lo calculado en el telefono sobre esa misma letra sigue valiendo.
            if let saved, saved.manualText == raw {
                cache[videoId] = saved
                return saved
            }
            let lines = LyricsParsing.parseStoredText(raw)
            if !lines.isEmpty {
                let provider = UserDefaults.standard.string(forKey: Self.customProviderKey(videoId)) ?? "Manual"
                let document = LyricsDocument(lines: lines, provider: provider, searchedWords: true, manualText: raw)
                cache[videoId] = document
                return document
            }
        }
        if let saved, saved.manualText == nil {
            cache[videoId] = saved
            return saved
        }
        return nil
    }

    private func remember(_ videoId: String, _ document: LyricsDocument) {
        cache[videoId] = document
        misses.removeValue(forKey: videoId)
        if let data = try? JSONEncoder().encode(document) {
            try? data.write(to: Self.file(videoId), options: .atomic)
        }
    }

    private func forget(_ videoId: String) {
        cache.removeValue(forKey: videoId)
        misses.removeValue(forKey: videoId)
        try? FileManager.default.removeItem(at: Self.file(videoId))
    }

    // MARK: - Buscar

    /// La primera letra que sirva (precarga y AutoMix): no espera a las de palabra a palabra.
    func fetchLyrics(videoId: String) async throws -> [LyricLine] {
        if let document = stored(videoId) {
            await updateAvailability(videoId: videoId, available: true)
            return document.lines
        }
        if let flight = inFlight[videoId] {
            if let document = await flight.value { return document.lines }
            throw LyricsError.notFound
        }
        if let missed = misses[videoId], Date().timeIntervalSince(missed) < Self.missMemory {
            throw LyricsError.notFound
        }
        // La busqueda se apunta antes de esperar a nada: si no, dos precargas a la vez la hacian dos veces.
        let flight = Task<LyricsDocument?, Never> {
            guard let query = await resolveQuery(videoId: videoId) else { return nil }
            guard let hit = await LyricsManager.shared.find(query: query, wantsWords: false) else {
                // Sin conexion no se ha llegado a buscar: no cuenta como "sin letra".
                if await NetworkMonitor.shared.hasConnection { misses[videoId] = Date() }
                return nil
            }
            return LyricsDocument(lines: hit.lines, provider: hit.providerName, searchVersion: LyricsDocument.searchNow)
        }
        inFlight[videoId] = flight
        let found = await flight.value
        inFlight.removeValue(forKey: videoId)
        // Only cache successful lookups — empty results should be retried later
        // since lyrics can be matched/published after playback starts.
        guard let document = found else {
            await updateAvailability(videoId: videoId, available: false)
            throw LyricsError.notFound
        }
        // Mientras tanto puede haberse guardado una mejor (la busqueda completa de la que suena).
        if stored(videoId) == nil { remember(videoId, document) }
        await updateAvailability(videoId: videoId, available: true)
        return document.lines
    }

    /// Para la cancion que se esta mirando: lo guardado al momento y, si no es palabra a palabra, a buscar algo mejor.
    func load(videoId: String, publish: @escaping @Sendable (LyricsDocument) async -> Void) async {
        var saved = stored(videoId)
        // La precarga ya la esta pidiendo: se espera a la suya para enseñarla y despues se busca la de palabras.
        if saved == nil, let flight = inFlight[videoId] {
            saved = await flight.value
        }
        if Task.isCancelled { return }
        var found: LyricsQuery?
        var stale = false
        if let saved {
            await updateAvailability(videoId: videoId, available: true)
            await publish(saved)
            found = await resolveQuery(videoId: videoId)
            stale = found.map { saved.needsNewSearch(title: $0.rawTitle) } ?? false
            if !stale, saved.hasWords || saved.searchedWords { return }
        }
        if found == nil { found = await resolveQuery(videoId: videoId) }
        guard let query = found else { return }
        // Una guardada que no vale no sirve de referencia ni compite con la nueva.
        let savedQuality = stale ? 0 : saved?.quality ?? 0
        let reference = stale ? nil : saved?.lines
        if stale { DiagLog.event("letra", "[\(query.title.prefix(28))] se busca otra vez: la guardada de \(saved?.provider ?? "?") no iba bien") }
        let hit = await LyricsManager.shared.find(query: query, wantsWords: true, reference: reference) { partial in
            guard partial.quality > savedQuality else { return }
            await publish(LyricsDocument(lines: partial.lines, provider: partial.providerName, searchVersion: LyricsDocument.searchNow))
        }
        if Task.isCancelled { return }
        // Una puesta a mano mientras se buscaba no se toca.
        if UserDefaults.standard.string(forKey: Self.customKey(videoId)) != nil { return }
        var result: LyricsDocument?
        if let hit, hit.quality > savedQuality {
            result = LyricsDocument(lines: hit.lines, provider: hit.providerName, searchVersion: LyricsDocument.searchNow)
        } else {
            result = saved
        }
        guard var document = result else {
            await updateAvailability(videoId: videoId, available: false)
            return
        }
        // Sin ninguna respuesta (poca cobertura) se volvera a buscar otra vez.
        document.searchedWords = hit != nil
        remember(videoId, document)
        await updateAvailability(videoId: videoId, available: true)
        await publish(document)
    }

    /// Guarda lo que ha salido de calcular los tiempos en el telefono (o que se intento y no salio).
    func saveAlignment(videoId: String, lines: [LyricLine]?) -> LyricsDocument? {
        guard var document = stored(videoId) else { return nil }
        document.alignmentTried = true
        document.alignmentVersion = LyricsDocument.alignmentNow
        if let lines {
            document.lines = lines
            document.alignedOnDevice = true
        }
        remember(videoId, document)
        return document
    }

    // MARK: - Manual Manipulations (edit / refetch / search selection / copy)

    /// Raw text of the active lyrics for the editor.
    func editableText(videoId: String) -> String {
        stored(videoId).map { LyricsParsing.serializeLines($0.lines) } ?? ""
    }

    /// Plain text without timestamps for the clipboard.
    func plainTextForCopy(videoId: String) -> String? {
        stored(videoId).map { LyricsParsing.plainText($0.lines) }
    }

    /// Stores edited or search-selected lyrics and signals the view to reload.
    func saveCustom(videoId: String, rawText: String, providerName: String?) async {
        let lines = LyricsParsing.parseStoredText(rawText)
        guard !lines.isEmpty else { return }
        // Guardar sin haber cambiado nada no debe perder los tiempos por palabra.
        if rawText == editableText(videoId: videoId) { return }
        // Edits keep the existing provider; fresh selections pass their own.
        let provider = providerName
            ?? UserDefaults.standard.string(forKey: Self.customProviderKey(videoId))
            ?? "Manual"
        UserDefaults.standard.set(rawText, forKey: Self.customKey(videoId))
        UserDefaults.standard.set(provider, forKey: Self.customProviderKey(videoId))
        forget(videoId)
        await updateAvailability(videoId: videoId, available: true)
        await LyricsStore.shared.reload(videoId)
    }

    /// Re-fetches from providers; replaces any manual override with the fresh
    /// result (explicit user intent), like Metrolist's refetchLyrics.
    func refetch(videoId: String) async {
        UserDefaults.standard.removeObject(forKey: Self.customKey(videoId))
        UserDefaults.standard.removeObject(forKey: Self.customProviderKey(videoId))
        forget(videoId)
        await LyricsStore.shared.reload(videoId)
    }

    func preload(videoId: String, upcoming: [String] = []) async {
        _ = try? await fetchLyrics(videoId: videoId)
        for id in upcoming {
            _ = try? await fetchLyrics(videoId: id)
        }
    }

    private func updateAvailability(videoId: String, available: Bool) async {
        await MainActor.run {
            if available {
                LyricsState.shared.availableVideoIds.insert(videoId)
            } else {
                LyricsState.shared.availableVideoIds.remove(videoId)
            }
        }
    }

    private func resolveQuery(videoId: String) async -> LyricsQuery? {
        guard var query = await resolveBaseQuery(videoId: videoId) else { return nil }
        query.videoId = videoId
        return query
    }

    private func resolveBaseQuery(videoId: String) async -> LyricsQuery? {
        let info = await MainActor.run {
            let np = NowPlaying.shared
            return (
                title: np.title,
                artist: np.displayArtist,
                album: np.albumTitle.isEmpty ? nil : np.albumTitle,
                duration: np.duration,
                currentId: np.videoId,
                queue: np.queueSongs
            )
        }

        let (npTitle, npArtist, npAlbum, npDuration, currentId, queue) = info

        let title: String
        let artist: String
        let album: String?
        let duration: TimeInterval

        if currentId == videoId, !npTitle.isEmpty, !npArtist.isEmpty {
            title = npTitle
            artist = npArtist
            album = npAlbum
            // Al cambiar de cancion la duracion tarda en llegar, y sin ella no se distingue una version de otra.
            if npDuration > 0 {
                duration = npDuration
            } else {
                let known = queue.first { $0.videoId == videoId }?.duration ?? 0
                duration = TimeInterval(known > 0 ? known : (DurationCache.get(videoId) ?? 0))
            }
        } else if let song = queue.first(where: { $0.videoId == videoId }) {
            title = song.title
            artist = song.artists.map(\.name).joined(separator: ", ")
            album = song.album?.isEmpty == false ? song.album : nil
            let dur = song.duration > 0 ? song.duration : (DurationCache.get(videoId) ?? 0)
            duration = TimeInterval(dur)
        } else {
            return nil
        }

        guard !title.isEmpty, !artist.isEmpty else { return nil }
        let cleaned = cleanQuery(title: title, artist: artist, album: album)
        return LyricsQuery(
            title: cleaned.title,
            artist: cleaned.artist,
            album: cleaned.album,
            duration: duration > 0 ? duration : 0,
            rawTitle: title
        )
    }

    private struct CleanedQuery {
        let title: String
        let artist: String
        let album: String?
    }

    private func cleanQuery(title: String, artist: String, album: String?) -> CleanedQuery {
        let (extractedTitle, extractedArtist) = Self.extractArtistTitle(from: title, channelArtist: artist)
        let cleanedTitle = Self.cleanTitle(extractedTitle)
        let cleanedArtist = Self.cleanArtist(extractedArtist ?? artist)
        let cleanedAlbum = album.map { Self.cleanAlbum($0) }
        return CleanedQuery(title: cleanedTitle, artist: cleanedArtist, album: cleanedAlbum)
    }

    private static func extractArtistTitle(from rawTitle: String, channelArtist: String) -> (title: String, artist: String?) {
        guard isChannelLike(channelArtist) else { return (rawTitle, nil) }
        let separators = [" - ", " – ", " — "]
        for sep in separators {
            if let range = rawTitle.range(of: sep) {
                let left = String(rawTitle[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(rawTitle[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !left.isEmpty, !right.isEmpty else { break }
                // left = real artist, right = real title
                return (right, left)
            }
        }
        return (rawTitle, nil)
    }

    private static func isChannelLike(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.isEmpty else { return false }
        let channelWords = ["music", "channel", "official", "records", "record",
                           "tv", "studio", "entertainment", "4k", "中文", "古风",
                           "chinese", "ort", "ehp", "vip", "lyrics", "mv",
                           "topic", "vevo", "remix", "dj", "radio"]
        return channelWords.contains(where: { lower.contains($0) })
    }

    private static func cleanTitle(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: #"【[^】]*】"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"「[^」]*」"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"『[^』]*』"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
        for marker in ["|", "♪", "mv", "lyrics", "歌词", "動態", "动态", "official", "官方"] {
            if let r = s.range(of: marker, options: .caseInsensitive) {
                s = String(s[..<r.lowerBound])
                break
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanArtist(_ raw: String) -> String {
        let parts = raw
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { part -> String in
                var p = part
                if let range = p.range(of: " - ") {
                    p = String(p[..<range.lowerBound])
                }
                p = p.replacingOccurrences(of: " - Topic", with: "")
                p = p.replacingOccurrences(of: "-Topic", with: "")
                p = p.replacingOccurrences(of: "Topic", with: "")
                return p.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
        return parts.joined(separator: ", ")
    }

    private static func cleanAlbum(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
