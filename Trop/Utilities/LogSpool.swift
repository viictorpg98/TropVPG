//
//  LogSpool.swift
//  Trop
//
//  El registro COMPLETO de la sesion, guardado en disco en trozos para subirlo al repo de registros (ver LogUploader):
//  - Cada evento de DiagLog se apunta aqui (no solo los destacados), en `actual.log`.
//  - Cada vez que se sube, `actual.log` se cierra como `parte-NNN.txt` y cada parte se sube UNA vez y se borra.
//  - Si la subida falla o la app se cierra, las partes siguen en disco y se suben en el siguiente arranque.
//  - `reproducciones.tsv`: una linea por cancion que ha sonado (ver PlayLog), para contar repeticiones entre sesiones.
//  Solo se apunta con la subida activada en Ajustes (Acerca de).
//

import Foundation

final class LogSpool: @unchecked Sendable {
    static let shared = LogSpool()

    /// `2026-12-07_120605`: la hora de arranque de esta sesion.
    let sessionName: String
    private let root: URL
    private let directory: URL
    private let queue = DispatchQueue(label: "com.686udjie.Trop.LogSpool", qos: .utility)
    private let clock: DateFormatter
    private var buffer: [String] = []
    private var flushScheduled = false
    private var chunkCounter = 0

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let rootURL = base.appendingPathComponent("logspool", isDirectory: true)
        let namer = DateFormatter()
        namer.locale = Locale(identifier: "en_US_POSIX")
        namer.dateFormat = "yyyy-MM-dd_HHmmss"
        let name = namer.string(from: LaunchClock.start)
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm:ss"
        root = rootURL
        sessionName = name
        directory = rootURL.appendingPathComponent(name, isDirectory: true)
        clock = timeFormatter
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: - Apuntar

    /// Un evento del registro (se llama desde cualquier hilo).
    func append(ms: Int, category: String, text: String) {
        queue.async { [self] in
            guard LogUploadSettings.isEnabled else { return }
            let seconds = String(format: "%7.1f", Double(ms) / 1000)
            let flat = text.replacingOccurrences(of: "\n", with: " / ")
            buffer.append("\(clock.string(from: Date())) \(seconds) s \(category) \(flat)")
            if buffer.count >= 100 {
                flushBuffer()
            } else if !flushScheduled {
                flushScheduled = true
                queue.asyncAfter(deadline: .now() + 5) { [self] in flushBuffer() }
            }
        }
    }

    /// Una linea de `reproducciones.tsv`.
    func appendPlay(_ line: String) {
        queue.async { [self] in
            guard LogUploadSettings.isEnabled else { return }
            write(Data((line + "\n").utf8), to: "reproducciones.tsv")
        }
    }

    private func flushBuffer() {
        flushScheduled = false
        guard !buffer.isEmpty else { return }
        let data = Data((buffer.joined(separator: "\n") + "\n").utf8)
        buffer.removeAll(keepingCapacity: true)
        write(data, to: "actual.log")
    }

    private func write(_ data: Data, to name: String) {
        let url = directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    // MARK: - Partes

    /// Cierra el trozo en curso: queda como `parte-NNN.txt`, listo para subir.
    func rotate() {
        queue.sync {
            flushBuffer()
            chunkCounter += 1
            closeOpenChunk(in: directory, name: String(format: "parte-%03d", chunkCounter))
        }
    }

    /// `actual.log` pasa a ser `<name>.txt` (o se borra si esta vacio).
    private func closeOpenChunk(in folder: URL, name: String) {
        let open = folder.appendingPathComponent("actual.log")
        guard FileManager.default.fileExists(atPath: open.path) else { return }
        let size = (try? FileManager.default.attributesOfItem(atPath: open.path)[.size] as? Int) ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: open)
            return
        }
        var target = folder.appendingPathComponent(name + ".txt")
        if FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(6)).txt")
        }
        try? FileManager.default.moveItem(at: open, to: target)
    }

    /// Las sesiones anteriores que aun tienen algo en disco (su `actual.log` se cierra como parte).
    func otherSessions() -> [String] {
        queue.sync { () -> [String] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            var result: [String] = []
            for name in names.sorted() where name != sessionName {
                let folder = root.appendingPathComponent(name, isDirectory: true)
                var isFolder: ObjCBool = false
                guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
                closeOpenChunk(in: folder, name: "parte-recuperada")
                result.append(name)
            }
            return result
        }
    }

    /// Las partes cerradas de una sesion, en orden.
    func chunks(in session: String) -> [URL] {
        let folder = root.appendingPathComponent(session, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names
            .filter { $0.hasPrefix("parte-") && $0.hasSuffix(".txt") }
            .sorted()
            .map { folder.appendingPathComponent($0) }
    }

    /// `reproducciones.tsv` de una sesion, si existe.
    func playsFile(in session: String) -> URL? {
        let url = root.appendingPathComponent(session, isDirectory: true).appendingPathComponent("reproducciones.tsv")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    func removeSession(_ session: String) {
        guard session != sessionName else { return }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(session, isDirectory: true))
    }

    /// Al arrancar: lo que lleva mas de una semana sin subirse (sin red, sin token...) se borra, y las carpetas vacias tambien.
    func cleanOld() {
        queue.async { [self] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            for name in names where name != sessionName {
                let folder = root.appendingPathComponent(name, isDirectory: true)
                let modified = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                let empty = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty
                if empty || Date().timeIntervalSince(modified) > 7 * 86_400 {
                    try? FileManager.default.removeItem(at: folder)
                }
            }
        }
    }
}

// MARK: - Lo que suena

/// Una linea por cancion que ha sonado, al acabar (en `reproducciones.tsv`): para ver repeticiones, saltos y de donde sale cada cancion.
/// Columnas: inicio, id, titulo, artista, duracion, origen, fuente, posicion en la cola, segundos oidos, como acabo (entera, saltada, automatica, cortada o fallo), "dormir" (vacio si no fue en una sesion de dormir).
@MainActor
enum PlayLog {
    private struct Info {
        let videoId: String
        let title: String
        let artist: String
        var duration: Double
        /// La duracion venia en la cola: no se cambia por la del reproductor.
        let durationListed: Bool
        let startedAt: Date
        let origin: String
        let source: String
        let position: String
        /// El primer artista, para la clave de gustos (el de arriba es el texto de pantalla con todos).
        let firstArtist: String
        /// Sono con la sesion de dormir en marcha: no cuenta para los gustos y se marca en el registro.
        let sleep: Bool
    }

    private static var current: Info?
    /// De que boton sale la cola que suena (si no es la Sonar FM): "toque-youtube" (tocar una cancion en Inicio), "iniciar-radio", "lista:<contexto>", "para-ti"...
    /// Solo vale mientras la cancion de la que parte siga en la cola.
    private static var queueLabel: (text: String, seed: String)?

    static func setQueueLabel(_ text: String, seed: String) {
        queueLabel = (text, seed)
    }
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    /// Empieza a contar una cancion (la llama PlaybackStateService, que ya cubre descargas, streaming y los relevos de AutoMix).
    static func began(videoId: String, at date: Date) {
        let np = NowPlaying.shared
        let song = np.queueSongs.first(where: { $0.videoId == videoId })
        // Algunas canciones de la cola no traen su duracion: entonces se usa la que dio el reproductor.
        var length = Double(song?.duration ?? 0)
        if length <= 0, np.videoId == videoId, np.duration.isFinite { length = max(0, np.duration) }
        var origin = song.map { RadioSession.shared.logOrigin(for: $0) } ?? ""
        if origin.isEmpty, let label = queueLabel, np.queueSongs.contains(where: { $0.videoId == label.seed }) { origin = label.text }
        let info = Info(
            videoId: videoId,
            title: song?.title ?? "?",
            artist: song?.artistNamesDisplay ?? "?",
            duration: length,
            durationListed: (song?.duration ?? 0) > 0,
            startedAt: date,
            origin: origin,
            source: DownloadManager.shared.isDownloaded(videoId: videoId) ? "descarga" : "stream",
            position: "\(np.queueIndex + 1)/\(np.queueSongs.count)",
            firstArtist: song?.artists.first?.name ?? "",
            sleep: SleepSession.shared.isActive
        )
        current = info
        PlaybackReport.record("reproduccion: empieza \(videoId) «\(info.title)» de \(info.artist) (\(Int(info.duration)) s; \(info.source); \(info.origin.isEmpty ? "cola" : info.origin); puesto \(info.position))")
    }

    /// La duracion que da el reproductor. Muchas canciones de radio llegan sin ella y asi no contaban nunca como oidas enteras.
    static func noteDuration(_ seconds: Double, videoId: String) {
        guard var info = current, info.videoId == videoId, !info.durationListed, seconds.isFinite, seconds > 0 else { return }
        info.duration = seconds
        current = info
    }

    /// La cancion deja de sonar tras `elapsed` segundos oidos (sin las pausas).
    static func ended(videoId: String, elapsed realElapsed: TimeInterval, at date: Date) {
        guard let info = current, info.videoId == videoId else { return }
        current = nil
        let np = NowPlaying.shared
        // "Siguiente" con mezcla: la cancion sigue sonando unos segundos mientras se mezcla, pero el salto fue al pulsar (no vale si ya estaba acabando).
        var mixSkip: NowPlaying.MixSkip?
        if let skip = np.lastMixSkip, skip.videoId == videoId, date.timeIntervalSince(skip.at) < 60, info.duration <= 0 || skip.position < info.duration - 15 {
            mixSkip = skip
        }
        let elapsed = mixSkip.map { min(realElapsed, $0.position + 1) } ?? realElapsed
        let byRadio = np.lastRadioAdvance != nil && np.lastRadioAdvance == np.lastManualSkipTime
        let manual = mixSkip != nil || (!byRadio && (np.lastManualSkipTime.map { date.timeIntervalSince($0) < 3 } ?? false))
        let automatic = date.timeIntervalSince(np.lastAutomaticChange) < 3
        // Un salto entre los 2 y los 20 s se apunta en SkipLog al dejar de sonar la cancion (PlaybackStateService); con mezcla la cancion suena mas de 20 s en total y no se
        // apuntaba. Si el tiempo real aun cae en 2-20 s, ya lo apunto el otro: no se duplica.
        if let skip = mixSkip, skip.position >= 2, skip.position < 20, realElapsed >= 20, !info.sleep { SkipLog.record(videoId: videoId) }
        // La direccion fallo al cargar y se pide de nuevo: no es un salto del usuario y de ahi no se aprende nada.
        let failed = elapsed < 2 && (np.failedLoad.map { $0.videoId == videoId && abs(date.timeIntervalSince($0.at)) < 10 } ?? false)
        if failed { np.failedLoad = nil }
        let reason: String
        if failed {
            reason = "fallo"
        } else if manual {
            reason = "saltada"
        } else if info.duration > 0, elapsed >= info.duration - 6 {
            reason = "entera"
        } else if automatic {
            reason = "automatica"
        } else {
            reason = "cortada"
        }
        func clean(_ text: String) -> String {
            text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        }
        let line = [
            stamp.string(from: info.startedAt), info.videoId, clean(info.title), clean(info.artist), String(Int(info.duration)),
            info.origin.isEmpty ? "cola" : clean(info.origin), info.source, info.position, String(Int(elapsed)), reason,
            info.sleep ? "dormir" : ""
        ].joined(separator: "\t")
        // Lo que sabe la app de tus gustos (TasteMemory) sale de como acaba cada cancion. Nada de esto depende de la subida de registros.
        // Una sesion de dormir, o una cancion marcada como de dormir, no enseña nada.
        if !failed, !info.sleep, !SleepFilter.shared.isSleep(videoId: videoId) {
            TasteMemory.shared.recordPlay(title: info.title, artist: info.firstArtist, duration: info.duration, elapsed: elapsed, reason: reason)
        }
        if !failed {
            ListeningCounters.record(origin: info.origin, reason: reason, elapsed: elapsed, sleep: info.sleep || SleepFilter.shared.isSleep(videoId: videoId))
        }
        LogSpool.shared.appendPlay(line)
        PlaybackReport.record("reproduccion: acaba \(videoId) tras \(Int(elapsed)) s de \(Int(info.duration)) s (\(reason))" + (mixSkip != nil ? "; salto con mezcla (sonaron \(Int(realElapsed)) s en total)" : ""))
    }
}

// MARK: - Acciones, colas y estado

enum SonarLog {
    /// Algo que hace la persona (o que decide la app por ella): sale entre los eventos destacados.
    static func action(_ text: String) {
        PlaybackReport.record("accion: " + text)
    }

    /// Segundos enteros (sin romper si el valor no es un numero normal).
    static func seconds(_ value: Double) -> String {
        value.isFinite ? String(Int(value)) : "?"
    }

    /// Una cola entera, una linea por cancion (solo en el registro completo, no entre los destacados).
    static func queue(_ label: String, _ songs: [SongItem], tag: (SongItem) -> String = { _ in "" }) {
        DiagLog.event("cola", "\(label): \(songs.count) canciones")
        for (index, song) in songs.enumerated() {
            DiagLog.event("cola", "\(label) \(index + 1). \(song.videoId) | \(song.title) | \(song.artistNamesDisplay) | \(tag(song))")
        }
    }

    /// De una frase de motivo de la radio ("para ti"), una palabra: conocida, olvidada o novedad.
    static func originTag(_ text: String) -> String {
        if text.contains("favorita") { return "olvidada" }
        if text.contains("novedad") { return "novedad" }
        if text.contains("conocidas") { return "conocida" }
        return "radio"
    }
}

/// Foto de los ajustes que importan, al arrancar (para relacionar un cambio de comportamiento con un cambio de ajuste o de version).
@MainActor
enum LogSnapshot {
    static func record() {
        let settings = SettingsStore.shared
        let defaults = UserDefaults.standard
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        PlaybackReport.record("ajustes: version \(version); automix \(settings.autoMixEnabled); gapless \(settings.gaplessPlayback); normalizacion \(settings.audioNormalization); ocultar explicitas \(settings.hideExplicit); historial \(settings.trackPlayHistory)")
        PlaybackReport.record("ajustes de radio: activa \(RadioSettings.enabled); hablan cada \(RadioSettings.talkEvery); humor \(RadioSettings.humor); solo musica \(RadioSettings.musicOnly); motor de voz \(RadioSettings.voiceEngine.rawValue); secciones \(defaults.object(forKey: RadioSettings.sectionsKey) as? Bool ?? true)")
    }
}
