//
//  AutoMixAudioCache.swift
//  Trop
//
//  La copia temporal de las canciones que AutoMix analiza y mezcla. Se baja una vez a trozos (`ChunkedDownload`) y FFmpeg la lee del telefono en
//  vez de pedirla a YouTube cada vez (daba 403). Se borra al arrancar la app y, pasados 60 MB, la que hace mas que no se usa.
//

import Foundation

@MainActor
enum AutoMixAudioCache {
    enum Outcome: Sendable {
        case file(URL)
        /// YouTube no la deja bajar a trozos (o es demasiado grande): que la lea FFmpeg como antes.
        case useStream
        /// Fallo de red.
        case failed
    }

    struct Entry {
        let file: URL
        /// La direccion de la que se bajo.
        let streamURL: URL
        let duration: TimeInterval
        let bytes: Int
        let saved: Date
        var used: Date
    }

    private static var entries: [String: Entry] = [:]
    private static var fetching: [String: Task<Outcome, Never>] = [:]
    /// Canciones por las que alguien esta esperando: su bajada no cede el turno.
    private static var urgentIds: Set<String> = []
    private static let totalLimit = 60 * 1024 * 1024
    private static let songLimit = 25 * 1024 * 1024
    private static let directory: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("automix-audio", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func entry(_ videoId: String) -> Entry? {
        guard var entry = entries[videoId] else { return nil }
        guard FileManager.default.fileExists(atPath: entry.file.path) else {
            entries[videoId] = nil
            return nil
        }
        entry.used = Date()
        entries[videoId] = entry
        return entry
    }

    static func remove(_ videoId: String) {
        guard let entry = entries.removeValue(forKey: videoId) else { return }
        try? FileManager.default.removeItem(at: entry.file)
    }

    /// La copia de esta cancion, bajandola si hace falta (una sola bajada a la vez por cancion).
    static func fetch(videoId: String, url: URL, duration: TimeInterval, urgent: Bool) async -> Outcome {
        if let entry = entry(videoId) { return .file(entry.file) }
        if urgent { urgentIds.insert(videoId) }
        if let running = fetching[videoId] { return await running.value }
        let task = Task { await download(videoId: videoId, url: url, duration: duration) }
        fetching[videoId] = task
        let outcome = await task.value
        fetching[videoId] = nil
        urgentIds.remove(videoId)
        return outcome
    }

    private static func download(videoId: String, url: URL, duration: TimeInterval) async -> Outcome {
        // Como las lecturas de FFmpeg: no justo despues de un salto ni mientras la cancion elegida tarda en cargar.
        var waited = 0.0
        while Date().timeIntervalSince(PlaybackActivity.lastSeekAt) < 12 || PlaybackActivity.weakConnection, waited < 20, !urgentIds.contains(videoId) {
            try? await Task.sleep(for: .milliseconds(500))
            waited += 0.5
        }
        // La extension dice a `MixRenderer` la frecuencia de muestreo cuando AVFoundation no abre el archivo.
        let text = url.absoluteString.lowercased()
        let format = text.contains("webm") || text.contains("opus") ? "webm" : "m4a"
        let file = directory.appendingPathComponent("\(videoId).\(format)")
        do {
            let bytes = try await ChunkedDownload.fetch(
                url, to: file, label: "automix \(videoId)", piecesAtOnce: 2,
                allowsCellular: SettingsStore.shared.autoMixUsesMobileData, maxBytes: songLimit, timeout: 45
            )
            entries[videoId] = Entry(file: file, streamURL: url, duration: duration, bytes: bytes, saved: Date(), used: Date())
            trim(keeping: videoId)
            return .file(file)
        } catch {
            try? FileManager.default.removeItem(at: file)
            if let failure = error as? ChunkedDownload.Failure {
                if case .timedOut = failure { return .failed }
                return .useStream
            }
            return .failed
        }
    }

    private static func trim(keeping videoId: String) {
        var total = entries.values.reduce(0) { $0 + $1.bytes }
        for (id, entry) in entries.sorted(by: { $0.value.used < $1.value.used }) where id != videoId {
            guard total > totalLimit else { return }
            remove(id)
            total -= entry.bytes
        }
    }
}
