//
//  LyricsManager.swift
//  Trop
//
//  Created by 686udjie on 16/07/2026.
//

import Foundation

@Observable
@MainActor
final class LyricsSettings {
    static let shared = LyricsSettings()

    private let orderKey = "lyricsProviderOrder"

    /// Ordered provider ids. Defaults to a sensible fallback chain.
    var providerOrder: [String] = LyricsProviderRegistry.defaultOrder

    private init() {
        if let data = UserDefaults.standard.data(forKey: orderKey),
           let decoded = try? JSONDecoder().decode([String].self, from: data),
           !decoded.isEmpty {
            providerOrder = decoded + LyricsProviderRegistry.defaultOrder.filter { !decoded.contains($0) }
        }
    }

    func saveProviderOrder(_ order: [String]) {
        providerOrder = order
        let data = (try? JSONEncoder().encode(order)) ?? Data()
        UserDefaults.standard.set(data, forKey: orderKey)
    }
}

/// Registry of all available providers.
enum LyricsProviderRegistry {
    static let all: [LyricsProvider] = [
        LRCLIBProvider(),
        MusixmatchProvider(),
        NeteaseProvider(),
        KugouProvider(),
        GeniusProvider(),
        // Los de Better Lyrics, SimpMusic, Unison y lrc.red van al final: solo salen cuando los cinco de antes no tienen la letra.
        BetterLyricsProvider(),
        SimpMusicProvider(),
        UnisonProvider(),
        LRCredProvider(),
        PaxSenixProvider(),
        LyricsPlusProvider()
    ]

    static let defaultOrder: [String] = [
        "lrclib",
        "musixmatch",
        "netease",
        "kugou",
        "genius",
        "betterlyrics",
        "simpmusic",
        "unison",
        "lrc.red",
        "paxsenix",
        "lyricsplus"
    ]

    static func provider(for id: String) -> LyricsProvider? {
        all.first { $0.id == id }
    }
}

actor LyricsManager {
    static let shared = LyricsManager()

    private init() {}

    struct LyricSearchResult: Identifiable {
        let id = UUID()
        let lines: [LyricLine]
        let providerName: String
        let sortOrder: Int

        var previewText: String {
            lines.prefix(2).map(\.text).joined(separator: "\n")
        }

        var isSynced: Bool {
            lines.contains { $0.startTime != nil }
        }
    }

    /// Queries every enabled provider concurrently and returns all matches.
    func searchAll(query: LyricsQuery) async -> [LyricSearchResult] {
        let order = await LyricsSettings.shared.providerOrder
        let disabled = SettingsStore.shared.disabledLyricsProviders
        let providers = order
            .compactMap { LyricsProviderRegistry.provider(for: $0) }
            .filter { !disabled.contains($0.id) }
            .enumerated().map { ($1, $0) }

        return await withTaskGroup(of: (Int, LyricSearchResult)?.self) { group in
            for (provider, index) in providers {
                group.addTask {
                    guard let raw = try? await provider.fetch(query: query) else { return nil }
                    let lines = LyricsMatching.withoutChineseCredits(raw)
                    guard !lines.isEmpty, !LyricsMatching.isInstrumentalNotice(lines) else { return nil }
                    return (index, LyricSearchResult(lines: lines, providerName: provider.name, sortOrder: index))
                }
            }
            var results: [(Int, LyricSearchResult)] = []
            for await item in group {
                if let item { results.append(item) }
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    struct Hit: Sendable {
        let order: Int
        let lines: [LyricLine]
        let providerName: String
        /// Buscada por el identificador del video: es la de esta grabacion seguro.
        let exact: Bool

        var quality: Int {
            if lines.contains(where: { !$0.words.isEmpty }) { return 3 }
            return lines.contains { $0.startTime != nil } ? 2 : 1
        }
    }

    /// Lo que paso con cada proveedor (para el registro): cuanto tardo y si tenia la letra.
    private struct Outcome: Sendable {
        let order: Int
        let providerName: String
        let hit: Hit?
        let milliseconds: Int
    }

    private static let exactProviders: Set<String> = ["simpmusic", "unison"]
    /// Los que comprueban que lo encontrado es de ese titulo y ese artista (los demas cogen lo primero que sale).
    private static let strictProviders: Set<String> = ["lrclib", "musixmatch", "netease", "kugou", "genius", "lrc.red", "paxsenix", "lyricsplus"]

    /// Con la velocidad cambiada solo valen los tiempos de quien ha comprobado que es esta grabacion (el video, o la duracion).
    private static func timingsHold(_ id: String, words: Bool, duration: TimeInterval) -> Bool {
        if exactProviders.contains(id) { return true }
        guard duration > 0 else { return false }
        return id == "lrclib" || id == "lrc.red" || id == "paxsenix" || (id == "musixmatch" && words)
    }

    /// Busca la letra. En una version lenta o acelerada subida como "artista - cancion" quien la sube no es el artista, y las fuentes que cogen
    /// lo primero que sale daban la letra de otra cosa: primero las que comprueban, despues con el artista sacado del titulo y solo al final las demas.
    func find(
        query: LyricsQuery, wantsWords: Bool, reference: [LyricLine]? = nil,
        improved: (@Sendable (Hit) async -> Void)? = nil
    ) async -> Hit? {
        let parts = LyricsMatching.changesSpeed(query.rawTitle) ? LyricsMatching.titleParts(query.rawTitle) : []
        guard parts.count >= 2 else {
            return await search(query: query, only: nil, wantsWords: wantsWords, reference: reference, improved: improved)
        }
        let checked = Self.strictProviders.union(Self.exactProviders)
        var careful = query
        // Para que Musixmatch compruebe tambien sus subtitulos.
        careful.speedChanged = true
        if let hit = await search(query: careful, only: checked, wantsWords: wantsWords, reference: reference, improved: improved) { return hit }
        // Unas veces es "artista - cancion" y otras al reves.
        for (artist, title) in [(parts[0], parts[1]), (parts[1], parts[0])] {
            if Task.isCancelled { return nil }
            let retry = LyricsQuery(
                title: title, artist: artist, album: nil, duration: 0, videoId: query.videoId, rawTitle: title, speedChanged: true
            )
            if let hit = await search(
                query: retry, only: Self.strictProviders, wantsWords: wantsWords, reference: reference, improved: improved
            ) { return hit }
        }
        if Task.isCancelled { return nil }
        let others = Set(LyricsProviderRegistry.defaultOrder).subtracting(checked)
        return await search(query: query, only: others, wantsWords: wantsWords, reference: reference, improved: improved)
    }

    /// Pregunta a todas las fuentes a la vez.
    /// Sin `wantsWords` (precarga, AutoMix) devuelve la primera sincronizada en cuanto contestan las que van por delante.
    /// Con `wantsWords` sigue hasta dar con una palabra a palabra; `improved` recibe lo que va mejorando mientras tanto.
    private func search(
        query: LyricsQuery, only: Set<String>?, wantsWords: Bool, reference: [LyricLine]?,
        improved: (@Sendable (Hit) async -> Void)?
    ) async -> Hit? {
        let order = await LyricsSettings.shared.providerOrder
        let disabled = SettingsStore.shared.disabledLyricsProviders
        let candidates: [(index: Int, provider: LyricsProvider)] = order.enumerated().compactMap { index, id in
            guard !disabled.contains(id), only?.contains(id) ?? true, let provider = LyricsProviderRegistry.provider(for: id) else { return nil }
            return (index, provider)
        }
        guard !candidates.isEmpty else { return nil }
        let speedChanged = query.speedChanged || LyricsMatching.changesSpeed(query.rawTitle)

        let started = Date()
        var outcomes: [Outcome] = []
        var best: Hit?
        var shownQuality = 0
        await withTaskGroup(of: Outcome.self) { group in
            for (index, provider) in candidates {
                group.addTask {
                    let begin = Date()
                    var hit: Hit?
                    let raw = try? await Self.withTimeout(seconds: 10) { try await provider.fetch(query: query) }
                    let found = raw.map { LyricsMatching.withoutChineseCredits($0) }
                    if let found, !found.isEmpty, !LyricsMatching.isInstrumentalNotice(found) {
                        let words = found.contains { !$0.words.isEmpty }
                        let keep = !speedChanged || Self.timingsHold(provider.id, words: words, duration: query.duration)
                        let lines = keep ? found : found.map(\.untimed)
                        // Despues de quitarlos: en una version acelerada, los tiempos de la original se salian del final y se perdia el texto.
                        if LyricsMatching.plausible(lines, duration: query.duration) {
                            hit = Hit(
                                order: index, lines: lines, providerName: provider.name,
                                exact: Self.exactProviders.contains(provider.id)
                            )
                        }
                    }
                    return Outcome(
                        order: index, providerName: provider.name, hit: hit,
                        milliseconds: Int(Date().timeIntervalSince(begin) * 1000)
                    )
                }
            }
            for await outcome in group {
                outcomes.append(outcome)
                if let hit = outcome.hit {
                    // Una cronometrada por palabras buscada por texto tiene que decir lo mismo que la que ya se tiene.
                    let trusted = reference ?? best.flatMap { $0.quality < 3 ? $0.lines : nil }
                    let agrees = hit.quality < 3 || hit.exact || trusted == nil || LyricsMatching.agree(trusted ?? [], hit.lines)
                    if agrees, best == nil || hit.quality > (best?.quality ?? 0)
                        || (hit.quality == best?.quality && hit.order < (best?.order ?? Int.max)) {
                        best = hit
                    }
                }
                guard let current = best else { continue }
                let waitingForBetter = candidates.contains { candidate in
                    candidate.index < current.order && !outcomes.contains { $0.order == candidate.index }
                }
                let elapsed = Date().timeIntervalSince(started)
                if wantsWords {
                    // Se enseña en cuanto merece la pena y despues solo si mejora de tipo (sin cambiar de una de lineas a otra).
                    if current.quality > shownQuality, current.quality == 3 || (current.quality == 2 && (!waitingForBetter || elapsed > 1.2))
                        || elapsed > 3 {
                        shownQuality = current.quality
                        await improved?(current)
                    }
                    if current.quality == 3 {
                        group.cancelAll()
                        break
                    }
                } else if current.quality >= 2, !waitingForBetter {
                    group.cancelAll()
                    break
                }
            }
        }
        if Task.isCancelled { return nil }
        Self.log(
            query: query, best: best, outcomes: outcomes, total: candidates.count,
            milliseconds: Int(Date().timeIntervalSince(started) * 1000)
        )
        return best
    }

    /// Una linea por cancion: que proveedor dio la letra (o que no hubo), de que tipo es, y como contestaron los demas.
    private static func log(query: LyricsQuery, best: Hit?, outcomes: [Outcome], total: Int, milliseconds: Int) {
        let tried = outcomes.sorted { $0.order < $1.order }
            .map { "\($0.providerName) \($0.milliseconds)ms \($0.hit == nil ? "no" : ($0.hit?.quality == 3 ? "palabras" : "si"))" }
            .joined(separator: ", ")
        let pending = total - outcomes.count
        let song = String(query.title.prefix(28))
        if let best {
            let kind = best.quality == 3 ? "palabra a palabra" : (best.quality == 2 ? "sincronizada" : "sin sincronizar")
            // Para saber que fuente fue si vuelve a salir una letra en chino que no toca.
            let chinese = best.lines.contains { $0.text.range(of: #"\p{Han}"#, options: .regularExpression) != nil }
            DiagLog.event("letra", "[\(song)] de \(best.providerName), \(kind), \(best.lines.count) lineas\(chinese ? " (con caracteres chinos)" : ""), \(milliseconds) ms; probados: \(tried)\(pending > 0 ? "; sin esperar a \(pending)" : "")")
        } else {
            DiagLog.event("letra", "[\(song)] sin letra en \(total) proveedores, \(milliseconds) ms; probados: \(tried)")
        }
    }

    private static func withTimeout<T: Sendable>(seconds: Double, work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw LyricsError.notFound
            }
            guard let first = try await group.next() else {
                group.cancelAll()
                throw LyricsError.notFound
            }
            group.cancelAll()
            return first
        }
    }
}
