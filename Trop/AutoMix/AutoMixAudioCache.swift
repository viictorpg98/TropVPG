//
//  AutoMixAudioCache.swift
//  Trop
//
//  La copia de las canciones que AutoMix analiza y mezcla. Se baja una vez a trozos (`ChunkedDownload`) y FFmpeg la lee del telefono en
//  vez de pedirla a YouTube cada vez (daba 403). Con "Guardar lo oido" (Ajustes > Descargas) se conserva entre arranques, hasta el espacio
//  elegido, y el reproductor tambien suena desde ella; sin el, se borra al arrancar y no pasa de 60 MB.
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
        let duration: TimeInterval
        let bytes: Int
        let saved: Date
        var used: Date
    }

    /// Lo que se apunta en disco de cada copia (la carpeta de la app cambia de ruta al reinstalar: se guarda solo el nombre del archivo).
    private struct Record: Codable {
        let fileName: String
        let duration: TimeInterval
        let bytes: Int
        let saved: Date
        let used: Date
    }

    /// Las copias; se leen del disco la primera vez que se piden.
    private static var entries: [String: Entry] {
        get {
            if let storage { return storage }
            let loaded = loadIndex()
            storage = loaded
            return loaded
        }
        set { storage = newValue }
    }
    private static var storage: [String: Entry]?
    private static var fetching: [String: Task<Outcome, Never>] = [:]
    /// Canciones por las que alguien esta esperando: su bajada no cede el turno.
    private static var urgentIds: Set<String> = []
    /// Direcciones que YouTube no dejo bajar a trozos: no se vuelven a intentar (informe 300: la misma se pedia varias veces por segundo,
    /// bajando 1 MB cada vez). Va por direccion, asi que una nueva de la misma cancion si se prueba.
    private static var rejectedURLs: Set<String> = []
    /// Canciones cuyo HLS fallo hace poco.
    private static var hlsFailed: [String: (url: String, date: Date)] = [:]
    private static var totalLimit: Int {
        SettingsStore.shared.keepHeardSongs ? SettingsStore.shared.heardSongsLimit.bytes : 60 * 1024 * 1024
    }
    private static let songLimit = 25 * 1024 * 1024
    /// En Caches: no entra en la copia de iCloud y iOS la puede vaciar si le falta sitio.
    private static let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("heard-songs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    private static var indexFile: URL { directory.appendingPathComponent("index.json") }

    /// Las copias guardadas de arranques anteriores. Lo que no este apuntado (una bajada a medias) o no mida lo apuntado se borra.
    private static func loadIndex() -> [String: Entry] {
        let manager = FileManager.default
        guard SettingsStore.shared.keepHeardSongs else {
            for name in (try? manager.contentsOfDirectory(atPath: directory.path)) ?? [] {
                try? manager.removeItem(at: directory.appendingPathComponent(name))
            }
            return [:]
        }
        var loaded: [String: Entry] = [:]
        var known: Set<String> = [indexFile.lastPathComponent]
        if let data = try? Data(contentsOf: indexFile), let records = try? JSONDecoder().decode([String: Record].self, from: data) {
            for (videoId, record) in records {
                let file = directory.appendingPathComponent(record.fileName)
                guard let size = (try? manager.attributesOfItem(atPath: file.path))?[.size] as? Int, size == record.bytes else { continue }
                loaded[videoId] = Entry(file: file, duration: record.duration, bytes: record.bytes, saved: record.saved, used: record.used)
                known.insert(record.fileName)
            }
        }
        for name in (try? manager.contentsOfDirectory(atPath: directory.path)) ?? [] where !known.contains(name) {
            try? manager.removeItem(at: directory.appendingPathComponent(name))
        }
        return loaded
    }

    private static func saveIndex() {
        let records = entries.mapValues {
            Record(fileName: $0.file.lastPathComponent, duration: $0.duration, bytes: $0.bytes, saved: $0.saved, used: $0.used)
        }
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: indexFile, options: .atomic)
    }

    /// Cuantas canciones hay guardadas y cuanto ocupan.
    static func stats() -> (songs: Int, bytes: Int) {
        (entries.count, entries.values.reduce(0) { $0 + $1.bytes })
    }

    /// Borra todo lo guardado (menos la que suena y la siguiente).
    static func clear() {
        let keep = protectedIds()
        for id in Array(entries.keys) where !keep.contains(id) {
            remove(id)
        }
    }

    /// Aplica un espacio maximo mas pequeño recien elegido.
    static func applyLimit() {
        trim(keeping: "")
    }

    /// La copia para que suene con el reproductor; `nil` si no la hay o "Guardar lo oido" esta apagado.
    static func playable(_ videoId: String) -> Entry? {
        guard SettingsStore.shared.keepHeardSongs, let found = entry(videoId) else { return nil }
        saveIndex()
        return found
    }

    static func entry(_ videoId: String) -> Entry? {
        guard var entry = entries[videoId] else { return nil }
        guard FileManager.default.fileExists(atPath: entry.file.path) else {
            entries[videoId] = nil
            saveIndex()
            return nil
        }
        entry.used = Date()
        entries[videoId] = entry
        return entry
    }

    static func remove(_ videoId: String) {
        guard let entry = entries.removeValue(forKey: videoId) else { return }
        try? FileManager.default.removeItem(at: entry.file)
        saveIndex()
    }

    /// La copia de esta cancion, bajandola si hace falta (una sola bajada a la vez por cancion).
    static func fetch(videoId: String, url: URL, duration: TimeInterval, urgent: Bool) async -> Outcome {
        if let entry = entry(videoId) { return .file(entry.file) }
        if rejectedURLs.contains(url.absoluteString) { return .useStream }
        if urgent { urgentIds.insert(videoId) }
        if let running = fetching[videoId] { return await running.value }
        let task = Task { await download(videoId: videoId, url: url, duration: duration) }
        fetching[videoId] = task
        let outcome = await task.value
        fetching[videoId] = nil
        urgentIds.remove(videoId)
        return outcome
    }

    /// La copia sacada de la lista HLS (respaldo cuando la direccion normal no sirve). `nil` si no se pudo o quedo incompleta.
    static func fetchHLS(videoId: String, url: URL, duration: TimeInterval) async -> URL? {
        if let entry = entry(videoId) { return entry.file }
        if let running = fetching[videoId] {
            if case .file(let file) = await running.value { return file }
        }
        // Solo se frena la MISMA lista: una nueva (la que acaba de sacar la reproduccion) se prueba.
        if let failed = hlsFailed[videoId], failed.url == url.absoluteString, Date().timeIntervalSince(failed.date) < 120 { return nil }
        let task = Task { () async -> Outcome in
            let started = Date()
            let file = directory.appendingPathComponent("\(videoId).m4a")
            do {
                try await HLSDownload.fetch(
                    url, to: file, label: "automix \(videoId)",
                    allowsCellular: SettingsStore.shared.autoMixUsesMobileData, timeout: 45
                )
            } catch {
                PlaybackReport.record("automix \(videoId): el HLS fallo (\(error.localizedDescription))")
                try? FileManager.default.removeItem(at: file)
                return .failed
            }
            guard await HLSDownload.isComplete(file, expected: duration),
                  let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                try? FileManager.default.removeItem(at: file)
                return .failed
            }
            store(videoId, Entry(file: file, duration: duration, bytes: bytes, saved: Date(), used: Date()))
            PlaybackReport.record(String(
                format: "automix %@: %.1f MB por HLS en %.1f s", videoId, Double(bytes) / 1_048_576, Date().timeIntervalSince(started)
            ))
            return .file(file)
        }
        fetching[videoId] = task
        let outcome = await task.value
        fetching[videoId] = nil
        if case .file(let file) = outcome { return file }
        hlsFailed[videoId] = (url.absoluteString, Date())
        // Puede que la lista haya caducado: la proxima vez se pide otra.
        await PlaybackManager.shared.forgetHLSFallback(videoId: videoId, url: url.absoluteString)
        return nil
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
            store(videoId, Entry(file: file, duration: duration, bytes: bytes, saved: Date(), used: Date()))
            return .file(file)
        } catch {
            try? FileManager.default.removeItem(at: file)
            if let failure = error as? ChunkedDownload.Failure {
                if case .timedOut = failure { return .failed }
                rejectedURLs.insert(url.absoluteString)
                return .useStream
            }
            return .failed
        }
    }

    private static func store(_ videoId: String, _ entry: Entry) {
        entries[videoId] = entry
        trim(keeping: videoId)
        saveIndex()
    }

    /// La que suena y la siguiente no se borran para hacer sitio.
    private static func protectedIds() -> Set<String> {
        var ids: Set<String> = []
        if let playing = PlayerController.shared.currentVideoId { ids.insert(playing) }
        let playing = NowPlaying.shared
        for index in [playing.queueIndex, playing.queueIndex + 1] where playing.queueSongs.indices.contains(index) {
            ids.insert(playing.queueSongs[index].videoId)
        }
        return ids
    }

    private static func trim(keeping videoId: String) {
        let limit = totalLimit
        var total = entries.values.reduce(0) { $0 + $1.bytes }
        guard total > limit else { return }
        let keep = protectedIds().union([videoId])
        for (id, entry) in entries.sorted(by: { $0.value.used < $1.value.used }) where !keep.contains(id) {
            guard total > limit else { return }
            remove(id)
            total -= entry.bytes
        }
    }
}
