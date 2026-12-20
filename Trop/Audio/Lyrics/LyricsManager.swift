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
        LRCredProvider()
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
        "lrc.red"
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

    func fetchLyrics(query: LyricsQuery) async throws -> [LyricLine] {
        let (lines, _) = try await fetchLyricsReturningProvider(query: query)
        return lines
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
                    guard let lines = try? await provider.fetch(query: query), !lines.isEmpty else { return nil }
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

    private struct ProviderHit: Sendable {
        let order: Int
        let lines: [LyricLine]
        let providerName: String
    }

    /// Lo que paso con cada proveedor (para el registro): cuanto tardo y si tenia la letra.
    private struct ProviderOutcome: Sendable {
        let order: Int
        let providerName: String
        let lines: [LyricLine]?
        let milliseconds: Int
    }

    func fetchLyricsReturningProvider(query: LyricsQuery) async throws -> ([LyricLine], providerName: String?) {
        let order = await LyricsSettings.shared.providerOrder
        let disabled = SettingsStore.shared.disabledLyricsProviders
        let candidates: [(index: Int, provider: LyricsProvider)] = order.enumerated().compactMap { index, id in
            guard !disabled.contains(id), let provider = LyricsProviderRegistry.provider(for: id) else { return nil }
            return (index, provider)
        }
        guard !candidates.isEmpty else { throw LyricsError.notFound }

        let started = Date()
        let outcomes = await withTaskGroup(of: ProviderOutcome.self) { group in
            for (index, provider) in candidates {
                group.addTask {
                    let begin = Date()
                    var found: [LyricLine]?
                    do {
                        let lines = try await Self.withTimeout(seconds: 10) {
                            try await provider.fetch(query: query)
                        }
                        if !lines.isEmpty { found = lines }
                    } catch {
                        found = nil
                    }
                    return ProviderOutcome(
                        order: index, providerName: provider.name, lines: found,
                        milliseconds: Int(Date().timeIntervalSince(begin) * 1000)
                    )
                }
            }
            var collected: [ProviderOutcome] = []
            var bestOrder: Int?
            for await outcome in group {
                collected.append(outcome)
                if outcome.lines != nil, outcome.order < (bestOrder ?? Int.max) { bestOrder = outcome.order }
                // En cuanto hay una letra y todos los proveedores que van por delante de ella ya han contestado, no hace falta esperar al resto
                // (antes se esperaba a los diez segundos del mas lento aunque ya se tuviera la buena).
                if let bestOrder, !candidates.contains(where: { candidate in
                    candidate.index < bestOrder && !collected.contains(where: { $0.order == candidate.index })
                }) {
                    group.cancelAll()
                    break
                }
            }
            return collected
        }
        let best = outcomes.filter { $0.lines != nil }.min { $0.order < $1.order }
        Self.log(query: query, best: best, outcomes: outcomes, total: candidates.count, milliseconds: Int(Date().timeIntervalSince(started) * 1000))
        guard let best, let lines = best.lines else { throw LyricsError.notFound }
        return (lines, best.providerName)
    }

    /// Una linea por cancion: que proveedor dio la letra (o que no hubo), si va sincronizada, y como contestaron los demas.
    private static func log(query: LyricsQuery, best: ProviderOutcome?, outcomes: [ProviderOutcome], total: Int, milliseconds: Int) {
        let tried = outcomes.sorted { $0.order < $1.order }
            .map { "\($0.providerName) \($0.milliseconds)ms \($0.lines == nil ? "no" : "si")" }
            .joined(separator: ", ")
        let pending = total - outcomes.count
        let song = String(query.title.prefix(28))
        if let best, let lines = best.lines {
            let synced = lines.contains { $0.startTime != nil } ? "sincronizada" : "sin sincronizar"
            DiagLog.event("letra", "[\(song)] de \(best.providerName), \(synced), \(lines.count) lineas, \(milliseconds) ms; probados: \(tried)\(pending > 0 ? "; sin esperar a \(pending)" : "")")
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
