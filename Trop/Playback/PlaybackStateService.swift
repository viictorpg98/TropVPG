//
// PlaybackStateService.swift
// Trop
//
// Created by 686udjie on 30/06/2026.
//

import Foundation
import GRDB

actor PlaybackStateService {
    nonisolated static let shared = PlaybackStateService()
    private let db = DatabaseService.shared
    private let innerTube = InnerTubeClient.tropShared

    private let historyDurationThreshold: TimeInterval = 30
    private var currentVideoId: String?
    private var playbackStartTime: Date?
    private var isTracking = false
    private var hasRecordedPlayback = false
    private var periodicCheckTask: Task<Void, Never>?
    private var bankedPlayTimeMs: Int64 = 0
    /// Tiempo en pausa de la cancion que suena (no cuenta como escuchado).
    /// Desde cuando no suena (en pausa o cargando) y cuanto lleva sin sonar la cancion actual: no cuenta como escuchado.
    private var silentSince: Date?
    private var silentTotal: TimeInterval = 0
    private var userPaused = false
    /// El reproductor no esta sacando audio (cargando, esperando a la red o en pausa): `core-idle` de mpv.
    private var engineIdle = false
    private var engineSequence = 0
    /// Lo que ha estado sin sonar por carga o cortes (sin contar tus pausas), para el registro.
    private var stallSince: Date?
    private var stallTotal: TimeInterval = 0
    /// La ultima vez que se miro el reloj (cada 5 s mientras la app esta despierta).
    private var lastTick: Date?

    private init() {}

    /// La musica se pausa o se reanuda.
    func setPlaying(_ playing: Bool) {
        guard isTracking else { return }
        userPaused = !playing
        updateSilence()
    }

    /// El reproductor deja de sacar audio o vuelve a sacarlo. `sequence` crece con cada aviso: uno atrasado no pisa a uno nuevo.
    func setEngineIdle(_ idle: Bool, sequence: Int) {
        guard sequence > engineSequence else { return }
        engineSequence = sequence
        engineIdle = idle
        if isTracking { updateSilence() }
    }

    /// Con la musica sonando la app no se duerme: si entre dos miradas pasa mucho mas de 5 s, iOS la habia suspendido y ese hueco no es escucha.
    private func skipSuspension() {
        let now = Date()
        if let last = lastTick, silentSince == nil, now.timeIntervalSince(last) > 15 {
            silentTotal += now.timeIntervalSince(last) - 5
        }
        lastTick = now
    }

    private func updateSilence() {
        skipSuspension()
        let now = Date()
        if userPaused || engineIdle {
            if silentSince == nil { silentSince = now }
        } else if let since = silentSince {
            silentTotal += now.timeIntervalSince(since)
            silentSince = nil
        }
        if engineIdle && !userPaused {
            if stallSince == nil { stallSince = now }
        } else if let since = stallSince {
            stallTotal += now.timeIntervalSince(since)
            stallSince = nil
        }
    }

    /// Segundos sonados desde `start`, sin las pausas ni las cargas.
    private func playedElapsed(from start: Date) -> TimeInterval {
        var silent = silentTotal
        if let since = silentSince { silent += Date().timeIntervalSince(since) }
        return max(0, Date().timeIntervalSince(start) - silent)
    }

    func startTracking(videoId: String) {
        currentVideoId = videoId
        playbackStartTime = Date()
        isTracking = true
        hasRecordedPlayback = false
        bankedPlayTimeMs = 0
        userPaused = false
        silentTotal = 0
        silentSince = nil
        stallTotal = 0
        stallSince = nil
        lastTick = nil
        updateSilence()
        TasteMemory.shared.touchMusic()
        Log.playbackState.debug("Started tracking videoId=\(videoId)")
        // Una cancion ya marcada como de dormir, o lo que se pone desde el chip Dormir, enciende la sesion (con "Deshacer").
        // Si se ha tocado en el chip, siempre; lo que empieza solo respeta que se parara hace poco.
        let tappedInSleepChip = SleepSession.shared.consumeTap(videoId: videoId)
        if !SleepSession.shared.isActive {
            if tappedInSleepChip {
                SleepSession.shared.autoStart(reason: "tocada en el chip Dormir", ignoringUndo: true)
            } else if SleepFilter.shared.isMarked(videoId) {
                SleepSession.shared.autoStart(reason: "suena una cancion marcada")
            } else if SleepSession.shared.sleepChipOpen {
                SleepSession.shared.autoStart(reason: "se puso desde el chip Dormir")
            }
        }
        SleepSession.shared.touch()
        let startedAt = Date()
        Task { @MainActor in PlayLog.began(videoId: videoId, at: startedAt) }

        periodicCheckTask?.cancel()
        periodicCheckTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, let start = await self.playbackStartTime, await self.isTracking else { return }
                await self.skipSuspension()
                let elapsed = await self.playedElapsed(from: start)
                let current = await self.currentVideoId ?? ""
                // Sonando (no en pausa): la sesion de dormir, si la hay, y la escucha actual siguen vivas.
                if await !self.userPaused {
                    SleepSession.shared.touch()
                    TasteMemory.shared.touchMusic()
                }
                // Bank every 5s chunk so skipped tracks still count toward Top 100.
                await self.bankPlayTime(videoId: current, elapsedMs: Int64(elapsed * 1000), minimumMs: 5_000)
                if elapsed >= self.historyDurationThreshold {
                    if await !self.hasRecordedPlayback {
                        await self.firePlayback(videoId: current, playTimeMs: Int64(elapsed * 1000))
                    } else {
                        await self.stretchHistory(videoId: current, since: start, elapsed: elapsed)
                    }
                }
            }
        }
    }

    func stopTracking() async {
        periodicCheckTask?.cancel()
        periodicCheckTask = nil

        guard isTracking, let videoId = currentVideoId, let start = playbackStartTime else {
            Log.playbackState.debug("stopTracking called but no active tracking")
            reset()
            return
        }
        skipSuspension()
        let elapsed = playedElapsed(from: start)
        let stalled = stallTotal + (stallSince.map { Date().timeIntervalSince($0) } ?? 0)
        if stalled >= 2 {
            PlaybackReport.record(String(format: "reproduccion: %@ estuvo %.0f s sin sonar por carga o cortes (no cuentan; sonaron %.0f s)", videoId, stalled, elapsed))
        }
        let endedAt = Date()
        Task { @MainActor in PlayLog.ended(videoId: videoId, elapsed: elapsed, at: endedAt) }
        Log.playbackState.debug("Stopped tracking videoId=\(videoId) totalElapsed=\(String(format: "%.1f", elapsed))s")
        defer { reset() }

        // Bank the remainder first (down to 1s) so short plays count.
        await bankPlayTime(videoId: videoId, elapsedMs: Int64(elapsed * 1000), minimumMs: 1_000)
        if elapsed >= historyDurationThreshold, !hasRecordedPlayback {
            await firePlayback(videoId: videoId, playTimeMs: Int64(elapsed * 1000))
        } else if elapsed < historyDurationThreshold {
            Log.playbackState.debug(
                "Elapsed \(String(format: "%.1f", elapsed))s below threshold \(self.historyDurationThreshold)s — skipping history recording"
            )
        }
        // Lo apuntado a los 30 s se queda con lo que ha sonado al final (si no habia apunte, no hace nada).
        if elapsed >= historyDurationThreshold {
            await stretchHistory(videoId: videoId, since: start, elapsed: elapsed)
        }
    }

    private func stretchHistory(videoId: String, since: Date, elapsed: TimeInterval) async {
        guard SettingsStore.shared.trackPlayHistory, !SleepSession.shared.isActive, !videoId.isEmpty else { return }
        do {
            try await db.stretchEvent(songId: videoId, since: since, playTimeMs: Int64(elapsed * 1000))
        } catch {
            Log.playbackState.error("Failed to update play time in history: \(error)")
        }
    }

    private func firePlayback(videoId: String, playTimeMs: Int64) async {
        hasRecordedPlayback = true
        // En una sesion de dormir (ver SleepSession) la cancion se marca como de dormir y NO se registra en el historial, el Top 100 ni la cuenta de YouTube.
        if SleepSession.shared.isActive {
            await SleepSession.shared.markPlaying(videoId: videoId)
            return
        }
        await recordPlayback(videoId: videoId, playTimeMs: playTimeMs)
    }

    @discardableResult
    private func bankPlayTime(videoId: String, elapsedMs: Int64, minimumMs: Int64) async -> Int64 {
        guard SettingsStore.shared.trackPlayHistory, !SleepSession.shared.isActive else { return 0 }
        let delta = elapsedMs - bankedPlayTimeMs
        guard delta >= minimumMs, delta > 0, !videoId.isEmpty else { return 0 }
        do {
            await ensureSongEntity(videoId: videoId)
            try await db.incrementTotalPlayTime(songId: videoId, playTimeMs: delta)
            bankedPlayTimeMs = elapsedMs
            return delta
        } catch {
            Log.playbackState.error("Failed to bank play time: \(error)")
            return 0
        }
    }

    /// Inserts the song row when missing (title/artwork from the queue),
    /// so banking and history never hit a missing row. No-op when present.
    private func ensureSongEntity(videoId: String) async {
        let queueSong: SongItem? = await MainActor.run {
            NowPlaying.shared.queueSongs.first(where: { $0.videoId == videoId })
        }
        do {
            try await db.write { db in
                guard try SongEntity.fetchOne(db, key: videoId) == nil else { return }
                let entity = SongEntity(
                    id: videoId,
                    title: queueSong?.title ?? videoId,
                    artistName: queueSong.flatMap { $0.artists.first?.name ?? $0.artistNamesDisplay },
                    albumName: queueSong?.album,
                    duration: queueSong?.duration ?? 0,
                    thumbnailUrl: queueSong?.thumbnailUrl ?? ArtworkURLs.fallback(for: videoId),
                    liked: false,
                    totalPlayTime: 0,
                    inLibrary: nil,
                    libraryAddToken: "",
                    libraryRemoveToken: "",
                    isEpisode: false,
                    isUploaded: false,
                    isVideo: false,
                    createDate: Date(),
                    modifyDate: Date()
                )
                try entity.insert(db, onConflict: .ignore)
                Log.playbackState.debug("Ensured SongEntity for \(videoId)")
            }
        } catch {
            Log.playbackState.error("Failed to ensure song entity: \(error)")
        }
    }

    private func recordPlayback(videoId: String, playTimeMs: Int64) async {
        guard SettingsStore.shared.trackPlayHistory else {
            Log.playbackState.debug("Play history tracking disabled — skipping recording")
            return
        }
        Log.playbackState.debug("Recording playback videoId=\(videoId) playTimeMs=\(playTimeMs)")
        await ensureSongEntity(videoId: videoId)
        do {
            try await db.write { db in
                var event = Event(id: nil, songId: videoId, timestamp: Date(), playTime: playTimeMs)
                event = try event.inserted(db, onConflict: .ignore)
                Log.playbackState.debug("Local event recorded id=\(event.id ?? 0)")
            }

            // Con el temporizador de sueño en marcha: se anota la cancion (solo si es larga o tiene palabras de dormir; ver SleepFilter).
            let timerSong: SongItem? = await MainActor.run {
                SleepTimer.shared.endDate != nil ? NowPlaying.shared.queueSongs.first(where: { $0.videoId == videoId }) : nil
            }
            if let timerSong { SleepFilter.shared.noteTimerPlay(timerSong) }

            let now = Date()
            let calendar = Calendar.current
            try await db.incrementPlayCount(songId: videoId, year: calendar.component(.year, from: now), month: calendar.component(.month, from: now))
            Log.playbackState.debug("Play count incremented")

            let banked = await bankPlayTime(videoId: videoId, elapsedMs: playTimeMs, minimumMs: 0)
            if banked > 0 {
                Log.playbackState.debug("Total play time incremented (+\(banked)ms)")
            }

            let trackingUrl = await getCachedTrackingUrl(videoId: videoId)
            if let trackingUrl {
                Log.playbackState.debug("Sending playback to YTM for tracking")
                Task {
                    do {
                        try await InnerTubeClient.tropShared.registerPlayback(trackingUrl: trackingUrl)
                    } catch {
                        Log.playbackState.error("YTM playback registration failed: \(error)")
                    }
                }
            } else {
                Log.playbackState.debug("No cached tracking URL for videoId=\(videoId) — skipping YTM registration")
            }
        } catch {
            Log.playbackState.error("Failed to record playback: \(error)")
        }
    }

    private func getCachedTrackingUrl(videoId: String) async -> String? {
        if let format = try? await db.fetchOne(FormatEntity.self, key: videoId),
           let url = format.playbackUrl {
            return url
        }
        return nil
    }

    private func reset() {
        currentVideoId = nil
        playbackStartTime = nil
        isTracking = false
        bankedPlayTimeMs = 0
        userPaused = false
        silentTotal = 0
        silentSince = nil
        stallTotal = 0
        stallSince = nil
    }
}
