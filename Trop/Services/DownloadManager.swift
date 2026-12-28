//
//  DownloadManager.swift
//  Trop
//
//  Created by 686udjie on 19/07/2026.
//

import AVFoundation
import Combine
import Foundation
import GRDB
import Network
import Nuke
import SwiftUI
import UIKit
import ffmpegkit

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var downloads: [String: DownloadState] = [:] {
        didSet { refreshActiveFlag() }
    }
    @Published private(set) var tracks: [DownloadedTrackEntity] = []
    @Published private(set) var persistedDownloadCount = 0
    @Published private(set) var isLoaded = false
    /// Ids de las canciones descargadas: cada fila consulta su estado sin recorrer toda la lista.
    @Published private(set) var completedIds: Set<String> = []
    /// `true` mientras haya alguna descarga en marcha o en cola.
    @Published private(set) var hasActiveDownloads = false

    enum DownloadState: Equatable {
        case notStarted
        case downloading(Double)
        case completed
        case failed(String)
    }

    nonisolated private static let minimumAudioBytes = 8_192
    /// Descargas simultaneas como maximo: lanzar cientos de golpe satura CPU, memoria y red.
    private static let maxConcurrentDownloads = 3
    /// La mezcla sin conexion no arranca descargas pegadas: una cada tanto (la ultima rafaga dejo a todos los clientes de YouTube enfriados).
    private static let mixStartGap: TimeInterval = 3
    private var nextMixStartAt = Date.distantPast
    private var lastMixPauseReport = Date.distantPast

    private let fileManager = FileManager.default
    private let pathMonitor = NWPathMonitor()
    private var currentPath: NWPath?
    private var isReloading = false
    private var cancelledDownloadIds: Set<String> = []
    private var lastReportedProgress: [String: Double] = [:]
    private var activeFFmpegSessions: [String: FFmpegSession] = [:]
    /// Las bajadas a trozos en marcha (para poder cancelarlas).
    private var activeTransfers: [String: Task<Int, Error>] = [:]
    private var activeSlots = 0
    private var slotWaiters: [CheckedContinuation<Void, Never>] = []
    /// Descargas en cola o en curso, guardadas en disco: si la app se cierra a medias, al abrirla se retoman.
    private static let pendingKey = "downloads.pendingQueue"
    private var pendingSongs: [String: SongItem] = [:]
    private var pendingOrder: [String] = []
    private var pendingSaveTask: Task<Void, Never>?
    private var didResumePending = false

    private var tracksById: [String: DownloadedTrackEntity] = [:]

    private var downloadsDir: URL {
        let base = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent("Downloads", isDirectory: true)
    }

    private init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                self?.currentPath = path
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.trop.network"))

        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.reload()
            }
        }

        Task { await reload() }
    }

    private var isOnWiFi: Bool {
        // Until the first path update arrives, don't block downloads.
        guard let currentPath else { return true }
        return currentPath.usesInterfaceType(.wifi) == true
            || currentPath.usesInterfaceType(.wiredEthernet) == true
    }

    private func refreshActiveFlag() {
        let active = downloads.values.contains {
            if case .downloading = $0 { return true }
            return false
        }
        if hasActiveDownloads != active { hasActiveDownloads = active }
    }

    /// Estado de UNA cancion. Solo emite cuando cambia el estado de esa cancion, para que las filas
    /// no se redibujen cada vez que avanza cualquier otra descarga.
    func statePublisher(for videoId: String) -> AnyPublisher<DownloadState, Never> {
        Publishers.CombineLatest($downloads, $completedIds)
            .map { downloads, completed -> DownloadState in
                if let state = downloads[videoId], state != .notStarted { return state }
                return completed.contains(videoId) ? .completed : .notStarted
            }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    // MARK: - Paths

    func fileURL(for song: SongItem) async -> URL {
        await displayDestinationURL(
            title: song.title,
            artist: song.artists.map(\.name).joined(separator: ", "),
            videoId: song.videoId
        )
    }

    func displayDestinationURL(title: String, artist: String, videoId: String) async -> URL {
        ensureDirectories()
        let rawStem = title.isEmpty ? videoId : (artist.isEmpty ? title : "\(artist) - \(title)")
        let stem = Self.sanitizeFileName(rawStem)
        return downloadsDir.appendingPathComponent("\(stem) [\(videoId)].m4a")
    }

    /// Strips characters illegal on filesystems, trims whitespace/dots and
    /// caps length for APFS's 255-byte limit.
    nonisolated static func sanitizeFileName(_ name: String) -> String {
        var stem = name.replacingOccurrences(of: "/", with: "-")
        let illegal = CharacterSet(charactersIn: ":\\?%*|\"<>").union(.controlCharacters)
        stem = stem.components(separatedBy: illegal).joined(separator: "-")
        stem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        while stem.utf8.count > 150 { stem = String(stem.dropLast()) }
        stem = stem.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return stem.isEmpty ? "Untitled" : stem
    }

    /// AAC transcode bitrate for the download quality preference.
    nonisolated static func transcodeBitrate(for quality: DownloadQuality) -> Int {
        switch quality {
        case .auto, .high: return 192_000
        case .standard: return 96_000
        }
    }

    @discardableResult
    func ensureDirectories() -> Bool {
        try? fileManager.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        return true
    }

    private func resolvedURL(for track: DownloadedTrackEntity) -> URL? {
        let stored = track.localPath
        let url: URL
        if stored.hasPrefix("/") {
            url = URL(fileURLWithPath: stored)
        } else {
            url = downloadsDir.appendingPathComponent(stored)
        }
        if fileManager.fileExists(atPath: url.path) { return url }

        let fileName = (stored as NSString).lastPathComponent
        if !fileName.isEmpty {
            let byName = downloadsDir.appendingPathComponent(fileName)
            if fileManager.fileExists(atPath: byName.path) { return byName }
        }

        return nil
    }

    private func storedPath(for url: URL) -> String {
        url.lastPathComponent
    }

    // MARK: - Reload / reconciliation

    /// Rebuilds the library from the database and the Downloads directory.
    /// Orphaned files are adopted, rows whose files vanished are dropped and
    /// stale absolute paths are rewritten relative to the current container.
    func reload() async {
        guard !isReloading else { return }
        isReloading = true
        defer { isReloading = false }

        ensureDirectories()
        // Recorrer la carpeta (un stat por archivo) se hace fuera del hilo principal.
        let directory = downloadsDir
        let scanned = await Task.detached(priority: .utility) {
            Self.scanDownloadedFiles(in: directory)
        }.value

        var rebuilt: [String: DownloadedTrackEntity] = [:]
        let databaseTracks = await fetchAllFromDatabase()

        for track in databaseTracks {
            guard let url = resolvedURL(for: track) ?? scanned[track.id] else {
                _ = try? await DatabaseService.shared.delete(track)
                continue
            }
            var fixed = track
            fixed.localPath = storedPath(for: url)
            if fixed.localPath != track.localPath {
                try? await DatabaseService.shared.save(fixed)
            }
            rebuilt[fixed.id] = fixed
        }

        for (videoId, url) in scanned where rebuilt[videoId] == nil {
            let metadata = await songMetadata(for: videoId)
            let entity = DownloadedTrackEntity(
                id: videoId,
                title: metadata?.title ?? Self.displayTitle(from: url),
                artist: metadata?.artistName ?? "",
                duration: metadata?.duration ?? 0,
                thumbnailUrl: metadata?.thumbnailUrl,
                localPath: storedPath(for: url),
                downloadedAt: (try? url.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate) ?? Date()
            )
            _ = try? await DatabaseService.shared.insertOrReplace(entity)
            rebuilt[videoId] = entity
            Log.downloadManager.notice("Recovered orphaned download \(videoId) from \(url.lastPathComponent)")
        }

        apply(rebuilt)
        isLoaded = true
        resumePendingDownloads()
        // Mezcla sin conexion y descargas inteligentes (se limita sola a una pasada cada pocas horas).
        Task { await OfflineMix.shared.refreshIfNeeded() }
        // Caratulas de lo ya descargado, para verlas sin conexion (solo con Wi-Fi y de poco en poco).
        if isOnWiFi {
            let current = tracks
            Task(priority: .background) { await ArtworkLoader.backfillDownloads(current) }
        }
    }

    func reconcileDownloadedFiles() async {
        await reload()
    }

    private func apply(_ newTracks: [String: DownloadedTrackEntity]) {
        tracksById = newTracks
        let sorted = newTracks.values.sorted { $0.downloadedAt > $1.downloadedAt }
        if tracks != sorted { tracks = sorted }
        if persistedDownloadCount != newTracks.count { persistedDownloadCount = newTracks.count }
        let ids = Set(newTracks.keys)
        if completedIds != ids { completedIds = ids }
    }

    private func scanDownloadedFiles() -> [String: URL] {
        Self.scanDownloadedFiles(in: downloadsDir)
    }

    nonisolated private static func scanDownloadedFiles(in directory: URL) -> [String: URL] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [:] }

        var found: [String: URL] = [:]
        var dates: [String: Date] = [:]

        for url in urls where url.pathExtension.lowercased() == "m4a" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard (values?.fileSize ?? 0) >= Self.minimumAudioBytes else { continue }
            guard let videoId = Self.videoId(from: url.lastPathComponent) else { continue }
            let modified = values?.contentModificationDate ?? .distantPast
            if let existingDate = dates[videoId], existingDate >= modified { continue }
            found[videoId] = url
            dates[videoId] = modified
        }
        return found
    }

    /// Extracts the video id from `Artist - Title [<id>].m4a`.
    nonisolated static func videoId(from fileName: String) -> String? {
        let base = (fileName as NSString).deletingPathExtension
        guard let range = base.range(of: #"\[([A-Za-z0-9_-]{6,})\]$"#, options: .regularExpression) else {
            return nil
        }
        let bracketed = base[range]
        return bracketed.dropFirst().dropLast().description
    }

    nonisolated private static func displayTitle(from url: URL) -> String {
        var base = (url.lastPathComponent as NSString).deletingPathExtension
        if let range = base.range(of: #"\s*\[[A-Za-z0-9_-]{6,}\]$"#, options: .regularExpression) {
            base.removeSubrange(range)
        }
        return base.isEmpty ? url.lastPathComponent : base
    }

    private func songMetadata(for videoId: String) async -> SongEntity? {
        try? await DatabaseService.shared.fetchOne(SongEntity.self, key: videoId)
    }
}

// MARK: - Download

extension DownloadManager {

    /// `fromOfflineMix`: la pide la mezcla sin conexion (solo con Wi-Fi y gestionada por ella); una
    /// descarga normal, pedida por la persona, convierte la cancion en suya y la mezcla ya no la toca.
    func download(song: SongItem, fromOfflineMix: Bool = false) async {
        let videoId = song.videoId
        if !fromOfflineMix { OfflineMix.shared.release(videoId) }
        if case .downloading = downloads[videoId] {
            Log.downloadManager.debug("Download already in progress for \(videoId)")
            return
        }

        if let existing = await localURL(for: videoId),
           let size = try? existing.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size >= Self.minimumAudioBytes {
            downloads[videoId] = .completed
            if tracksById[videoId] == nil {
                await adoptExistingFile(at: existing, song: song)
            }
            return
        }

        if SettingsStore.shared.wifiOnlyDownloads || fromOfflineMix, !isOnWiFi {
            downloads[videoId] = .failed("Wi-Fi Only is enabled and you are not on Wi-Fi.")
            return
        }

        // En cola desde ya (se ve en la lista), pero solo trabajan `maxConcurrentDownloads` a la vez.
        cancelledDownloadIds.remove(videoId)
        lastReportedProgress.removeValue(forKey: videoId)
        downloads[videoId] = .downloading(0)
        addPending(song)
        defer { removePending(videoId) }
        // La mezcla sin conexion espera su turno (y a que YouTube deje de rechazarnos) antes de ocupar un hueco: no falla en cadena.
        if fromOfflineMix, !(await waitForMixTurn(videoId)) {
            cancelledDownloadIds.remove(videoId)
            downloads[videoId] = .notStarted
            return
        }
        await acquireDownloadSlot()
        defer { releaseDownloadSlot() }
        if cancelledDownloadIds.contains(videoId) {
            cancelledDownloadIds.remove(videoId)
            downloads[videoId] = .notStarted
            return
        }

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "trop-download-\(videoId)") {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
        defer {
            if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask) }
        }

        let artist = song.artists.map(\.name).joined(separator: ", ")
        let downloadStart = CFAbsoluteTimeGetCurrent()
        Log.downloadManager.debug("Starting download: \(artist) - \(song.title) (\(videoId))")

        setProgress(0.02, for: videoId)

        let fileURL = await fileURL(for: song)
        do {
            if fileManager.fileExists(atPath: fileURL.path) {
                try? fileManager.removeItem(at: fileURL)
            }

            async let artworkData = prefetchArtwork(from: song.thumbnailUrl)

            setProgress(0.05, for: videoId)
            let dlStart = CFAbsoluteTimeGetCurrent()
            let audio = try await fetchAudio(
                videoId: videoId,
                songDuration: song.duration,
                allowsCellular: !(SettingsStore.shared.wifiOnlyDownloads || fromOfflineMix)
            )
            let tempDownload = audio.file
            let isAACStream = audio.isAAC
            defer { try? fileManager.removeItem(at: tempDownload) }
            let dlElapsed = CFAbsoluteTimeGetCurrent() - dlStart
            let dlSize = (try? tempDownload.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            Log.downloadManager.debug("DOWNLOAD \(String(format: "%.1f", dlElapsed))s \(dlSize / 1024)KB")

            let artwork = await artworkData
            // Caratulas tal y como las piden las listas, para que se vean sin conexion.
            await ArtworkLoader.prefetchListVariants(thumbnailUrl: song.thumbnailUrl)

            ensureDirectories()
            setProgress(0.88, for: videoId)
            let ffmpegStart = CFAbsoluteTimeGetCurrent()
            if isAACStream {
                // AVFoundation can open AAC/MP4; validate before remux.
                let validateStart = CFAbsoluteTimeGetCurrent()
                try await validateDownloadedFile(at: tempDownload)
                Log.downloadManager.debug("VALIDATE \(String(format: "%.1f", CFAbsoluteTimeGetCurrent() - validateStart))s")

                Log.downloadManager.debug("FFMPEG remux (AAC passthrough)...")
                try await attachMetadata(
                    to: tempDownload,
                    title: song.title,
                    artist: artist,
                    artworkData: artwork,
                    videoId: videoId
                )
                try fileManager.moveItem(at: tempDownload, to: fileURL)
            } else {
                // WebM/Opus is not readable by AVFoundation — transcode first,
                // then validate the generated .m4a.
                Log.downloadManager.debug("FFMPEG transcode (Opus -> AAC)...")
                try await processAudio(
                    TranscodeRequest(
                        inputURL: tempDownload,
                        outputURL: fileURL,
                        title: song.title,
                        artist: artist,
                        artworkData: artwork
                    ),
                    videoId: videoId
                )
                let validateStart = CFAbsoluteTimeGetCurrent()
                do {
                    try await validateDownloadedFile(at: fileURL)
                } catch {
                    try? fileManager.removeItem(at: fileURL)
                    throw error
                }
                Log.downloadManager.debug("VALIDATE \(String(format: "%.1f", CFAbsoluteTimeGetCurrent() - validateStart))s")
            }
            Log.downloadManager.debug("FFMPEG \(String(format: "%.1f", CFAbsoluteTimeGetCurrent() - ffmpegStart))s")

            if cancelledDownloadIds.contains(videoId) {
                cancelledDownloadIds.remove(videoId)
                lastReportedProgress.removeValue(forKey: videoId)
                try? fileManager.removeItem(at: fileURL)
                downloads[videoId] = .notStarted
                return
            }

            let entity = DownloadedTrackEntity(
                id: videoId,
                title: song.title,
                artist: artist,
                duration: song.duration,
                thumbnailUrl: song.thumbnailUrl,
                localPath: storedPath(for: fileURL),
                downloadedAt: Date()
            )
            await register(entity)

            downloads[videoId] = .completed
            lastReportedProgress.removeValue(forKey: videoId)
            let totalElapsed = CFAbsoluteTimeGetCurrent() - downloadStart
            Log.downloadManager.debug("DONE \(String(format: "%.1f", totalElapsed))s total: \(artist) - \(song.title)")
        } catch is CancellationError {
            cancelledDownloadIds.remove(videoId)
            lastReportedProgress.removeValue(forKey: videoId)
            try? fileManager.removeItem(at: fileURL)
            downloads[videoId] = .notStarted
        } catch {
            if cancelledDownloadIds.contains(videoId) || (error as? URLError)?.code == .cancelled {
                cancelledDownloadIds.remove(videoId)
                lastReportedProgress.removeValue(forKey: videoId)
                try? fileManager.removeItem(at: fileURL)
                downloads[videoId] = .notStarted
                return
            }
            if downloads[videoId] != .completed {
                try? fileManager.removeItem(at: fileURL)
            }
            if fromOfflineMix {
                // Una descarga automatica que falla no es un error para la persona: se queda sin bajar y la proxima pasada la vuelve a intentar.
                downloads[videoId] = .notStarted
                lastReportedProgress.removeValue(forKey: videoId)
                // Un video que ya no existe no vuelve por pedirlo en cada pasada (cada intento eran 7 peticiones /player).
                if error.localizedDescription.contains("Video unavailable") {
                    OfflineMix.shared.noteUnavailable(videoId)
                    PlaybackReport.record("mezcla sin conexion: \(videoId) no esta disponible en YouTube, no se vuelve a probar en un mes")
                    return
                }
                PlaybackReport.record("mezcla sin conexion: no se pudo bajar \(videoId) (\(error.localizedDescription)); se prueba en la proxima pasada")
                Log.downloadManager.error("Offline mix download failed \(videoId): \(error.localizedDescription)")
                return
            }
            downloads[videoId] = .failed(userFacingDownloadError(error))
            lastReportedProgress.removeValue(forKey: videoId)
            Log.downloadManager.error("Failed download \(videoId): \(error.localizedDescription)")
        }
    }

    private func addPending(_ song: SongItem) {
        if pendingSongs[song.videoId] == nil { pendingOrder.append(song.videoId) }
        pendingSongs[song.videoId] = song
        schedulePendingSave()
    }

    private func removePending(_ videoId: String) {
        guard pendingSongs.removeValue(forKey: videoId) != nil else { return }
        pendingOrder.removeAll { $0 == videoId }
        schedulePendingSave()
    }

    /// Guarda la cola un segundo despues del ultimo cambio (una sola escritura por rafaga).
    private func schedulePendingSave() {
        pendingSaveTask?.cancel()
        let songs = pendingOrder.compactMap { pendingSongs[$0] }
        pendingSaveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            if songs.isEmpty {
                UserDefaults.standard.removeObject(forKey: Self.pendingKey)
            } else if let data = try? JSONEncoder().encode(songs) {
                UserDefaults.standard.set(data, forKey: Self.pendingKey)
            }
        }
    }

    /// Retoma las descargas que se quedaron en cola cuando se cerro la app (una vez por arranque).
    func resumePendingDownloads() {
        guard !didResumePending else { return }
        didResumePending = true
        guard let data = UserDefaults.standard.data(forKey: Self.pendingKey),
              let stored = try? JSONDecoder().decode([SongItem].self, from: data) else { return }
        let remaining = stored.filter { tracksById[$0.videoId] == nil }
        guard !remaining.isEmpty else {
            UserDefaults.standard.removeObject(forKey: Self.pendingKey)
            return
        }
        // Primero en memoria, para que el guardado no pierda ninguna mientras se van lanzando.
        for song in remaining where pendingSongs[song.videoId] == nil {
            pendingSongs[song.videoId] = song
            pendingOrder.append(song.videoId)
        }
        // Con "solo Wi-Fi" y sin Wi-Fi se conservan para el proximo arranque.
        if SettingsStore.shared.wifiOnlyDownloads, !isOnWiFi { return }
        Log.downloadManager.notice("Resuming \(remaining.count) queued downloads")
        for song in remaining {
            Task { await download(song: song, fromOfflineMix: OfflineMix.shared.isAuto(song.videoId)) }
        }
    }

    /// Turno de una descarga de la mezcla: espera mientras todos los clientes estan enfriados y reparte los arranques con un hueco entre ellos.
    /// Devuelve false si se cancelo mientras esperaba.
    private func waitForMixTurn(_ videoId: String) async -> Bool {
        while true {
            while true {
                // La mezcla es solo para Wi-Fi: se pone en cola con Wi-Fi, pero mientras espera se puede haber salido de casa
                // (28-12-2026: seguia pidiendo a YouTube con datos y las bajadas fallaban todas).
                let offWiFi = !isOnWiFi
                if !offWiFi, !(await PlaybackManager.shared.backgroundDownloadsShouldWait()) { break }
                if cancelledDownloadIds.contains(videoId) || Task.isCancelled { return false }
                if Date().timeIntervalSince(lastMixPauseReport) > 600 {
                    lastMixPauseReport = Date()
                    PlaybackReport.record(offWiFi
                        ? "mezcla sin conexion: sin Wi-Fi, las descargas esperan"
                        : "mezcla sin conexion: YouTube esta rechazando peticiones (bot, 403 o clientes enfriados), las descargas esperan")
                }
                try? await Task.sleep(for: .seconds(30))
            }
            let now = Date()
            let start = max(now, nextMixStartAt)
            nextMixStartAt = start.addingTimeInterval(Self.mixStartGap)
            if start > now { try? await Task.sleep(for: .seconds(start.timeIntervalSince(now))) }
            if cancelledDownloadIds.contains(videoId) || Task.isCancelled { return false }
            if isOnWiFi, !(await PlaybackManager.shared.backgroundDownloadsShouldWait()) { return true }
        }
    }

    private func acquireDownloadSlot() async {
        if activeSlots < Self.maxConcurrentDownloads {
            activeSlots += 1
            return
        }
        await withCheckedContinuation { slotWaiters.append($0) }
    }

    private func releaseDownloadSlot() {
        if slotWaiters.isEmpty {
            activeSlots -= 1
        } else {
            slotWaiters.removeFirst().resume()
        }
    }

    private func adoptExistingFile(at url: URL, song: SongItem) async {
        let entity = DownloadedTrackEntity(
            id: song.videoId,
            title: song.title,
            artist: song.artists.map(\.name).joined(separator: ", "),
            duration: song.duration,
            thumbnailUrl: song.thumbnailUrl,
            localPath: storedPath(for: url),
            downloadedAt: (try? url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? Date()
        )
        await register(entity)
    }

    private func register(_ entity: DownloadedTrackEntity) async {
        tracksById[entity.id] = entity
        apply(tracksById)
        do {
            try await DatabaseService.shared.insertOrReplace(entity)
        } catch {
            Log.downloadManager.error("Failed to persist download \(entity.id): \(error)")
        }
    }

    // MARK: - Validation & Errors

    private func validateDownloadedFile(at url: URL) async throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        let size = values.fileSize ?? 0
        // Real audio streams are well above this; error/HTML bodies are not.
        guard size >= Self.minimumAudioBytes else {
            Log.downloadManager.error("Downloaded file too small (\(size) bytes) — likely a dead stream URL")
            throw DownloadError.invalidStreamURL
        }

        let asset = AVURLAsset(url: url)
        let audioTracks: [AVAssetTrack]
        do {
            audioTracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            Log.downloadManager.error("Cannot open downloaded file as audio: \(error.localizedDescription)")
            throw DownloadError.invalidStreamURL
        }
        guard !audioTracks.isEmpty else {
            Log.downloadManager.error("Downloaded file has no audio track — rejecting as invalid stream")
            throw DownloadError.invalidStreamURL
        }
    }

    private func userFacingDownloadError(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "No internet connection."
            case .timedOut:
                return "The download timed out."
            default:
                break
            }
        }
        if let downloadError = error as? DownloadError {
            return downloadError.errorDescription ?? "Download failed. Try again."
        }
        let nsError = error as NSError
        if nsError.domain == AVFoundationErrorDomain {
            return "Could not process this track for offline playback. Try again."
        }
        return "Download failed. Try again."
    }

    // MARK: - State

    static func shouldRefreshPersistedLibrary(
        old: [String: DownloadState],
        new: [String: DownloadState]
    ) -> Bool {
        for (videoId, newState) in new {
            let oldState = old[videoId] ?? .notStarted
            if oldState == newState { continue }
            switch (oldState, newState) {
            case (.downloading, .completed), (.downloading, .failed),
                 (.completed, .notStarted), (.failed, .notStarted),
                 (.notStarted, .completed):
                return true
            default:
                continue
            }
        }
        for (videoId, oldState) in old where new[videoId] == nil {
            if case .completed = oldState { return true }
        }
        return false
    }

    private func cancelAllActiveDownloads() {
        for (videoId, state) in downloads {
            if case .downloading = state {
                cancelledDownloadIds.insert(videoId)
            }
        }
        for (videoId, session) in activeFFmpegSessions {
            cancelledDownloadIds.insert(videoId)
            session.cancel()
        }
        activeFFmpegSessions.removeAll()
        for (videoId, transfer) in activeTransfers {
            cancelledDownloadIds.insert(videoId)
            transfer.cancel()
        }
        activeTransfers.removeAll()
    }

    private func setProgress(_ fraction: Double, for videoId: String) {
        let clamped = min(0.99, max(0, fraction))
        let last = lastReportedProgress[videoId] ?? -1
        guard clamped >= 0.99 || last < 0 || clamped - last >= 0.02 else { return }
        lastReportedProgress[videoId] = clamped
        downloads[videoId] = .downloading(clamped)
    }

    private func prefetchArtwork(from thumbnailUrl: String?) async -> Data? {
        guard let thumbUrl = thumbnailUrl else { return nil }
        // Se incrusta la version grande de la caratula, no la miniatura de la fila.
        let candidates = [ArtworkURLs.highRes(thumbUrl), thumbUrl].compactMap { $0 }.compactMap(URL.init(string:))
        var loaded: UIImage?
        for url in candidates {
            if let image = try? await ArtworkLoader.image(for: url) {
                loaded = image
                break
            }
        }
        guard let image = loaded else { return nil }
        // Codificar el JPEG es trabajo de CPU: fuera del hilo principal.
        return await Task.detached(priority: .utility) {
            image.jpegData(compressionQuality: 0.9)
        }.value
    }

    // MARK: - File Transfer

    /// El audio de la cancion en un archivo temporal: por la direccion normal y, si YouTube no la da o la rechaza, por el HLS.
    private func fetchAudio(videoId: String, songDuration: Int, allowsCellular: Bool) async throws -> (file: URL, isAAC: Bool) {
        var temporary: URL?
        do {
            let result = try await PlaybackManager.shared.resolve(videoId: videoId, forDownload: true)
            guard let url = URL(string: result.streamUrl) else { throw DownloadError.invalidStreamURL }
            let isAAC = result.mimeType.lowercased().contains("mp4a") || result.mimeType.lowercased().contains("aac")
            Log.downloadManager.debug("RESOLVE codec=\(result.mimeType) isAAC=\(isAAC)")
            let file = fileManager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(isAAC ? "m4a" : "webm")")
            temporary = file
            try await downloadToFile(from: url, to: file, videoId: videoId, allowsCellular: allowsCellular)
            return (file, isAAC)
        } catch {
            if let temporary { try? fileManager.removeItem(at: temporary) }
            if error is CancellationError || (error as? URLError)?.code == .cancelled || cancelledDownloadIds.contains(videoId) {
                throw error
            }
            // Sin Wi-Fi y sin permiso para gastar datos no se pide nada mas.
            if !allowsCellular, !isOnWiFi { throw error }
            guard let hls = await PlaybackManager.shared.hlsFallback(videoId: videoId), let url = URL(string: hls.streamUrl),
                  !cancelledDownloadIds.contains(videoId) else { throw error }
            PlaybackReport.record("descarga \(videoId): la direccion normal no sirve (\(error.localizedDescription)), se prueba por HLS")
            let file = try await downloadHLS(
                url, videoId: videoId, expected: TimeInterval(hls.duration ?? songDuration), allowsCellular: allowsCellular
            )
            return (file, true)
        }
    }

    private func downloadHLS(_ url: URL, videoId: String, expected: TimeInterval, allowsCellular: Bool) async throws -> URL {
        let started = Date()
        let file = fileManager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        let transfer = Task { () async throws -> Int in
            try await HLSDownload.fetch(url, to: file, label: "descarga \(videoId)", allowsCellular: allowsCellular) { [weak self] fraction in
                await self?.noteTransferProgress(fraction, for: videoId)
            }
        }
        activeTransfers[videoId] = transfer
        defer { activeTransfers[videoId] = nil }
        do {
            _ = try await transfer.value
            guard await HLSDownload.isComplete(file, expected: expected) else { throw DownloadError.invalidStreamURL }
        } catch {
            try? fileManager.removeItem(at: file)
            PlaybackReport.record("descarga \(videoId): el HLS fallo (\(error.localizedDescription))")
            // Puede que la lista haya caducado: el siguiente intento pide otra.
            if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                await PlaybackManager.shared.forgetHLSFallback(videoId: videoId, url: url.absoluteString)
            }
            throw error
        }
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        PlaybackReport.record(String(
            format: "descarga %@: %.1f MB por HLS en %.1f s", videoId, Double(bytes) / 1_048_576, Date().timeIntervalSince(started)
        ))
        return file
    }

    /// FFmpeg bajando a un archivo, con la barra de progreso de la cancion.
    private func runTransfer(_ arguments: [String], videoId: String) async throws {
        try await runFFmpeg(arguments: arguments, videoId: videoId) { [weak self] size in
            Task { @MainActor in
                // Asymptotic map so unknown Content-Length still moves the bar.
                let fraction = 0.05 + 0.80 * (1 - exp(-Double(size) / 5_000_000))
                self?.setProgress(fraction, for: videoId)
            }
        }
    }

    /// A trozos; con FFmpeg solo si es una lista HLS o si YouTube no deja pedir los trozos.
    private func downloadToFile(
        from url: URL,
        to destination: URL,
        videoId: String,
        allowsCellular: Bool
    ) async throws {
        if !ChunkedDownload.isPlaylist(url) {
            let transfer = Task { () async throws -> Int in
                try await ChunkedDownload.fetch(url, to: destination, label: "descarga \(videoId)", allowsCellular: allowsCellular) { [weak self] fraction in
                    await self?.noteTransferProgress(fraction, for: videoId)
                }
            }
            activeTransfers[videoId] = transfer
            defer { activeTransfers[videoId] = nil }
            do {
                _ = try await transfer.value
                return
            } catch ChunkedDownload.Failure.rejected(_, _) {
                if cancelledDownloadIds.contains(videoId) { throw CancellationError() }
                try? fileManager.removeItem(at: destination)
            }
        }
        try await downloadWithFFmpeg(from: url, to: destination, videoId: videoId)
    }

    private func noteTransferProgress(_ fraction: Double, for videoId: String) {
        guard !cancelledDownloadIds.contains(videoId) else { return }
        setProgress(0.05 + 0.80 * fraction, for: videoId)
    }

    private func downloadWithFFmpeg(
        from url: URL,
        to destination: URL,
        videoId: String
    ) async throws {
        guard let caPath = Bundle.main.path(forResource: "cacert", ofType: "pem") else {
            throw NSError(
                domain: "DownloadManager",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "CA certificate bundle not found"]
            )
        }

        let args = [
            "-y",
            "-rw_timeout", "30000000",
            "-cafile", caPath,
            "-headers", "User-Agent: Mozilla/5.0\r\n",
            "-i", url.absoluteString,
            "-c", "copy",
            destination.path
        ]

        try await runTransfer(args, videoId: videoId)
    }

    /// Runs FFmpeg off the main actor via the async API; optionally reports size stats.
    private func runFFmpeg(
        arguments: [String],
        videoId: String? = nil,
        onSize: ((Int64) -> Void)? = nil
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let lock = NSLock()
            var finished = false
            let finish: (Result<Void, Error>) -> Void = { result in
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                continuation.resume(with: result)
            }

            let session = FFmpegKit.execute(
                withArgumentsAsync: arguments,
                withCompleteCallback: { [weak self] session in
                    if let videoId {
                        Task { @MainActor in
                            self?.activeFFmpegSessions.removeValue(forKey: videoId)
                        }
                    }
                    let rc = session?.getReturnCode()
                    if ReturnCode.isSuccess(rc) {
                        finish(.success(()))
                    } else if ReturnCode.isCancel(rc) {
                        finish(.failure(CancellationError()))
                    } else {
                        let output = session?.getOutput() ?? "unknown"
                        Log.downloadManager.debug("FFmpeg output: \(output)")
                        // Tambien al registro de la sesion (y el 403 cuenta como rechazo de YouTube).
                        HLSDownload.noteFailure(output, label: "descarga \(videoId ?? "-")")
                        finish(.failure(NSError(
                            domain: "DownloadManager",
                            code: -1,
                            userInfo: [NSLocalizedDescriptionKey: "FFmpeg processing failed"]
                        )))
                    }
                },
                withLogCallback: nil,
                withStatisticsCallback: { statistics in
                    guard let statistics, let onSize else { return }
                    onSize(Int64(statistics.getSize()))
                }
            )

            if let videoId, let session {
                Task { @MainActor in
                    self.activeFFmpegSessions[videoId] = session
                }
            }
        }
    }

}

// MARK: - Delete & queries

extension DownloadManager {
    func delete(videoId: String) async {
        cancelledDownloadIds.insert(videoId)
        if let session = activeFFmpegSessions.removeValue(forKey: videoId) {
            session.cancel()
        }
        activeTransfers.removeValue(forKey: videoId)?.cancel()
        lastReportedProgress.removeValue(forKey: videoId)
        downloads[videoId] = .notStarted
        tracksById.removeValue(forKey: videoId)

        if let entity = try? await DatabaseService.shared.fetchOne(DownloadedTrackEntity.self, key: videoId) {
            if let url = resolvedURL(for: entity) {
                try? fileManager.removeItem(at: url)
            }
            _ = try? await DatabaseService.shared.delete(entity)
        }
        // Also remove any orphaned file matching this id.
        if let scanned = scanDownloadedFiles()[videoId] {
            try? fileManager.removeItem(at: scanned)
        }

        apply(tracksById)
    }

    func deleteAll() async {
        cancelAllActiveDownloads()
        pendingSongs.removeAll()
        pendingOrder.removeAll()
        schedulePendingSave()

        // Remove files directly so orphaned downloads are cleaned too.
        for url in scanDownloadedFiles().values {
            try? fileManager.removeItem(at: url)
        }
        let tracks = await fetchAllFromDatabase()
        for track in tracks {
            _ = try? await DatabaseService.shared.delete(track)
        }

        tracksById.removeAll()
        downloads.removeAll()
        // Keep cancelledDownloadIds so in-flight download(song:) ops still see cancel.
        lastReportedProgress.removeAll()
        apply([:])
    }

    // MARK: - Local URL Resolution

    func localURL(for videoId: String) async -> URL? {
        if let track = tracksById[videoId], let url = resolvedURL(for: track) {
            repairStoredPathIfNeeded(track, url: url)
            return url
        }

        guard let entity = try? await DatabaseService.shared.fetchOne(
            DownloadedTrackEntity.self,
            key: videoId
        ) else {
            Log.downloadManager.debug("localURL: no DB entity for \(videoId)")
            return nil
        }

        guard let url = resolvedURL(for: entity) else {
            Log.downloadManager.debug("localURL: \(videoId) file not found (stored=\(entity.localPath))")
            return nil
        }

        var fixed = entity
        fixed.localPath = storedPath(for: url)
        tracksById[fixed.id] = fixed
        if fixed.localPath != entity.localPath {
            try? await DatabaseService.shared.save(fixed)
        }
        apply(tracksById)
        return url
    }

    private func repairStoredPathIfNeeded(_ track: DownloadedTrackEntity, url: URL) {
        let current = storedPath(for: url)
        guard track.localPath != current else { return }
        var fixed = track
        fixed.localPath = current
        tracksById[fixed.id] = fixed
        apply(tracksById)
        Task { try? await DatabaseService.shared.save(fixed) }
    }

    // MARK: - Query Helpers

    func isDownloaded(videoId: String) -> Bool {
        tracksById[videoId] != nil
    }

    var isOnWiFiNow: Bool { isOnWiFi }

    /// En cola o descargandose ahora.
    func isPendingOrActive(_ videoId: String) -> Bool {
        if pendingSongs[videoId] != nil { return true }
        if case .downloading = downloads[videoId] { return true }
        return false
    }

    func fileSize(for videoId: String) -> Int64 {
        guard let track = tracksById[videoId], let url = resolvedURL(for: track) else { return 0 }
        return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    func fetchAll() async -> [DownloadedTrackEntity] {
        Array(tracksById.values)
    }

    func fetchAllSorted() async -> [DownloadedTrackEntity] {
        tracks
    }

    private func fetchAllFromDatabase() async -> [DownloadedTrackEntity] {
        (try? await DatabaseService.shared.fetchAll(DownloadedTrackEntity.self)) ?? []
    }

    var activeDownloads: [(videoId: String, progress: Double)] {
        downloads.compactMap { videoId, state in
            if case .downloading(let progress) = state {
                return (videoId, progress)
            }
            return nil
        }
        .sorted { $0.progress > $1.progress }
    }

    func totalStorageBytes() async -> Int64 {
        var total: Int64 = 0
        for track in tracksById.values {
            guard let url = resolvedURL(for: track) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }

    func state(for videoId: String) -> DownloadState {
        if let state = downloads[videoId], state != .notStarted {
            return state
        }
        return tracksById[videoId] != nil ? .completed : .notStarted
    }

    private func ffmpegMetadataArgs(title: String, artist: String) -> [String] {
        ["-metadata", "title=\(title)", "-metadata", "artist=\(artist)"]
    }

    private func writeTempArtwork(_ data: Data?) throws -> URL? {
        guard let data else { return nil }
        let url = fileManager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        try data.write(to: url)
        return url
    }

    /// Uses ffmpeg to remux an existing AAC file with metadata (title/artist/artwork).
    /// `-c copy` avoids re-encoding — just copies the audio stream and injects metadata atoms.
    private func attachMetadata(
        to fileURL: URL,
        title: String,
        artist: String,
        artworkData: Data?,
        videoId: String
    ) async throws {
        let tempOutput = fileManager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        let artworkURL = try writeTempArtwork(artworkData)
        defer {
            try? fileManager.removeItem(at: tempOutput)
            if let artworkURL {
                try? fileManager.removeItem(at: artworkURL)
            }
        }

        var args = ["-y", "-i", fileURL.path]
        if let artworkURL {
            args += [
                "-i", artworkURL.path,
                "-map", "0:a",
                "-map", "1",
                "-c:a", "copy",
                "-c:v", "mjpeg",
                "-disposition:v", "attached_pic"
            ]
        } else {
            args += ["-c", "copy"]
        }
        args += ffmpegMetadataArgs(title: title, artist: artist)
        args.append(tempOutput.path)

        try await runFFmpeg(arguments: args, videoId: videoId)
        try? fileManager.removeItem(at: fileURL)
        try fileManager.moveItem(at: tempOutput, to: fileURL)
    }

    /// Transcodes a non-AAC stream (Opus, etc.) to AAC with metadata using ffmpeg.
    private func processAudio(_ request: TranscodeRequest, videoId: String) async throws {
        let bitrate = Self.transcodeBitrate(for: SettingsStore.shared.downloadQuality)
        let tempOutput = fileManager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        let artworkURL = try writeTempArtwork(request.artworkData)
        defer {
            try? fileManager.removeItem(at: tempOutput)
            if let artworkURL {
                try? fileManager.removeItem(at: artworkURL)
            }
        }

        var args = ["-y", "-i", request.inputURL.path]
        if let artworkURL {
            args += [
                "-i", artworkURL.path,
                "-map", "0:a",
                "-map", "1",
                "-c:a", "aac",
                "-b:a", "\(bitrate)",
                "-c:v", "mjpeg",
                "-disposition:v", "attached_pic"
            ]
        } else {
            args += ["-c:a", "aac", "-b:a", "\(bitrate)"]
        }
        args += ffmpegMetadataArgs(title: request.title, artist: request.artist)
        args.append(tempOutput.path)

        try await runFFmpeg(arguments: args, videoId: videoId)
        try? fileManager.removeItem(at: request.outputURL)
        try fileManager.moveItem(at: tempOutput, to: request.outputURL)
    }

    private struct TranscodeRequest {
        let inputURL: URL
        let outputURL: URL
        let title: String
        let artist: String
        let artworkData: Data?
    }
}

enum DownloadError: Error, LocalizedError {
    case invalidStreamURL
    case transcodeFailed

    var errorDescription: String? {
        switch self {
        case .invalidStreamURL:
            return "The stream URL returned by the server was invalid"
        case .transcodeFailed:
            return "Could not convert this track for offline playback."
        }
    }
}

// MARK: - Environment

private struct DownloadManagerEnvironmentKey: EnvironmentKey {
    @MainActor static var defaultValue: DownloadManager { .shared }
}

extension EnvironmentValues {
    var downloadManager: DownloadManager {
        get { self[DownloadManagerEnvironmentKey.self] }
        set { self[DownloadManagerEnvironmentKey.self] = newValue }
    }
}
