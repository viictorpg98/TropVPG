//
//  AutoMixSource.swift
//  Trop
//

import AVFoundation
import Foundation

/// De donde sale el audio de una cancion para AutoMix: el archivo descargado o, si no lo esta (y hay Wi-Fi), su
/// direccion de streaming, que FFmpeg decodifica directamente (misma linea de tiempo que mpv, que la reproduce igual).
@MainActor
enum AutoMixSource {
    struct Source {
        let url: URL
        let isLocal: Bool
        /// Cuanto dura, en segundos, si se sabe (la respuesta de YouTube o el propio archivo).
        var duration: TimeInterval?
        /// La direccion de internet por la que mpv puede seguir sonando (`url` puede ser la copia temporal).
        let streamURL: URL
    }

    /// Se puede decodificar una cancion en streaming: hay red y, si no es Wi-Fi, el usuario ha permitido los datos moviles.
    private static var streamingAllowed: Bool {
        NetworkMonitor.shared.hasConnection
            && (DownloadManager.shared.isOnWiFiNow || SettingsStore.shared.autoMixUsesMobileData)
    }

    /// Se puede mezclar con esta cancion: descargada, o en streaming si la red lo permite.
    static func isAvailable(videoId: String) -> Bool {
        DownloadManager.shared.isDownloaded(videoId: videoId) || AutoMixAudioCache.entry(videoId) != nil || streamingAllowed
    }

    /// Canciones cuya direccion de reproduccion no se pudo leer con FFmpeg (p. ej. "403 Forbidden"): para ellas se prueba la direccion de
    /// DESCARGA (otra cadena de clientes de YouTube), una sola vez por sesion y cancion (cada intento cuesta una tanda de peticiones).
    private static var useDownloadAddress = Set<String>()
    private static var triedDownloadAddress = Set<String>()
    /// La direccion de descarga ya pedida de cada cancion (cada peticion cuesta una tanda de llamadas a YouTube); se reutiliza 20 minutos.
    private static var downloadAddressCache: [String: (source: Source, date: Date)] = [:]
    private static let downloadAddressLifetime: TimeInterval = 20 * 60

    /// Canciones de las que no se consiguio direccion para la mezcla o el analisis: no se vuelve a pedir hasta pasado un rato. Sin esto, el motor de mezcla
    /// replanificaba cada segundo y cada vez pedia otra tanda de /player (informe 258: unas 100 peticiones en 28 s con la entrante dando 403).
    private static var unresolvedUntil: [String: Date] = [:]
    private static let unresolvedPause: TimeInterval = 60

    /// La reproduccion acaba de encontrar una direccion que funciona: se vuelve a pedir ya.
    static func noteFreshAddress(videoId: String) {
        unresolvedUntil[videoId] = nil
    }

    /// El analisis o la preparacion de una mezcla no pudo leer esta cancion en streaming.
    static func noteReadFailure(videoId: String) {
        AutoMixAudioCache.remove(videoId)
        // La direccion que no se pudo leer (403) no se guarda para reproducir: si no, la cancion la usaba al llegar su turno y fallaba al cargar con la radio hablando
        // (informe 250: la misma direccion con 403 en el analisis a los 1970 s y en la reproduccion a los 2617 s).
        Task { await StreamCache.shared.remove(videoId: videoId) }
        if useDownloadAddress.contains(videoId) {
            useDownloadAddress.remove(videoId)
            downloadAddressCache[videoId] = nil
            PlaybackReport.record("automix: \(videoId) direccion de descarga: tampoco se pudo leer")
            return
        }
        guard !triedDownloadAddress.contains(videoId) else { return }
        triedDownloadAddress.insert(videoId)
        useDownloadAddress.insert(videoId)
        PlaybackReport.record("automix: \(videoId) no se pudo leer; la proxima vez se prueba la direccion de descarga")
    }

    /// La preparacion de una mezcla no pudo leer la cancion entrante en streaming (p. ej. YouTube no da direccion por el cliente principal y la
    /// otra da 403). Activa el plan B (la direccion de descarga, otra cadena de clientes) y devuelve `true` si se va a reintentar con ella: una sola
    /// vez por cancion y sesion, para no multiplicar las peticiones a YouTube.
    static func noteMixReadFailure(videoId: String) -> Bool {
        let alreadyTrying = useDownloadAddress.contains(videoId)
        let alreadyTried = triedDownloadAddress.contains(videoId)
        noteReadFailure(videoId: videoId)
        return !alreadyTrying && !alreadyTried
    }

    /// `urgent`: alguien espera (preparar una mezcla, el editor): la copia se baja sin ceder el turno.
    static func source(for videoId: String, urgent: Bool = false) async -> Source? {
        if let local = await DownloadManager.shared.localURL(for: videoId) {
            let seconds = (try? await AVURLAsset(url: local).load(.duration))?.seconds
            return Source(url: local, isLocal: true, duration: seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }, streamURL: local)
        }
        // Ya esta copiada: no hace falta red ni pedir nada a YouTube. Si despues de la mezcla queda cancion (las de mas de 7,5 min), mpv
        // sigue por la propia copia.
        if let entry = AutoMixAudioCache.entry(videoId) {
            return Source(url: entry.file, isLocal: false, duration: entry.duration, streamURL: entry.file)
        }
        guard streamingAllowed else { return nil }
        if let until = unresolvedUntil[videoId], until > Date() { return nil }
        let wantsDownloadAddress = useDownloadAddress.contains(videoId)
        if wantsDownloadAddress, let cached = downloadAddressCache[videoId],
           Date().timeIntervalSince(cached.date) < downloadAddressLifetime {
            return await withLocalCopy(cached.source, videoId: videoId, urgent: urgent)
        }
        guard let result = try? await PlaybackManager.shared.resolve(videoId: videoId, forDownload: wantsDownloadAddress),
              let url = URL(string: result.streamUrl) else {
            if let copy = await hlsCopy(videoId: videoId) { return copy }
            unresolvedUntil[videoId] = Date().addingTimeInterval(unresolvedPause)
            PlaybackReport.record("automix: \(videoId) sin direccion para la mezcla; no se vuelve a pedir en \(Int(unresolvedPause)) s")
            return nil
        }
        unresolvedUntil[videoId] = nil
        let source = Source(url: url, isLocal: false, duration: result.duration.flatMap { $0 > 0 ? TimeInterval($0) : nil }, streamURL: url)
        if wantsDownloadAddress {
            PlaybackReport.record("automix: \(videoId) direccion de descarga obtenida, se intenta leer con ella")
            downloadAddressCache[videoId] = (source, Date())
        }
        return await withLocalCopy(source, videoId: videoId, urgent: urgent)
    }

    /// Baja la cancion a trozos y devuelve la copia para que FFmpeg la lea del telefono. Sigue `isLocal == false`: un fallo al leerla no
    /// descarta la cancion para siempre. Las largas (o de duracion desconocida) se quedan en streaming: FFmpeg lee solo lo que necesita.
    private static func withLocalCopy(_ remote: Source, videoId: String, urgent: Bool) async -> Source? {
        guard let duration = remote.duration, duration <= TrackAnalysisStore.longSeconds else { return remote }
        if ChunkedDownload.isPlaylist(remote.url) {
            // FFmpeg no puede leer la lista: si no se saca la copia, no hay audio para la mezcla.
            guard let file = await AutoMixAudioCache.fetchHLS(videoId: videoId, url: remote.url, duration: duration) else {
                unresolvedUntil[videoId] = Date().addingTimeInterval(unresolvedPause)
                return nil
            }
            return Source(url: file, isLocal: false, duration: duration, streamURL: file)
        }
        let alreadyCopied = AutoMixAudioCache.entry(videoId) != nil
        // Si no se guarda lo oido, el reproductor no usa la copia: se comprueba que la direccion sirve tambien para sonar.
        let playerUsesCopy = SettingsStore.shared.keepHeardSongs
        switch await AutoMixAudioCache.fetch(videoId: videoId, url: remote.url, duration: duration, urgent: urgent) {
        case .file(let file):
            // Los trozos no prueban que mpv pueda leer la direccion de corrido: si no puede, no se deja guardada para reproducir.
            if !alreadyCopied, !playerUsesCopy, await ChunkedDownload.openEndedStatus(remote.url) == 403 {
                PlaybackReport.record("automix: \(videoId) bajada a trozos, pero la lectura seguida da 403: la direccion no se guarda para reproducir")
                await StreamCache.shared.remove(videoId: videoId)
            }
            return Source(url: file, isLocal: false, duration: duration, streamURL: file)
        case .useStream:
            // YouTube no deja bajarla (FFmpeg tampoco podra leerla): se prueba el HLS y, si no, como antes.
            if let copy = await hlsCopy(videoId: videoId) { return copy }
            return remote
        case .failed:
            unresolvedUntil[videoId] = Date().addingTimeInterval(unresolvedPause)
            return nil
        }
    }

    /// La cancion sacada del audio HLS a una copia temporal (respaldo cuando la direccion normal da 403 o no la hay).
    private static func hlsCopy(videoId: String) async -> Source? {
        guard let result = await PlaybackManager.shared.hlsFallback(videoId: videoId),
              let url = URL(string: result.streamUrl),
              let duration = result.duration.flatMap({ $0 > 0 ? TimeInterval($0) : nil }),
              duration <= TrackAnalysisStore.longSeconds,
              let file = await AutoMixAudioCache.fetchHLS(videoId: videoId, url: url, duration: duration) else { return nil }
        return Source(url: file, isLocal: false, duration: duration, streamURL: file)
    }

    nonisolated static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15" +
        " (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// Opciones de FFmpeg para leer una direccion de internet (para archivos locales no hacen falta).
    nonisolated static func inputOptions(for url: URL) -> [String] {
        guard !url.isFileURL else { return [] }
        var options = ["-rw_timeout", "20000000", "-user_agent", userAgent]
        if let caPath = Bundle.main.path(forResource: "cacert", ofType: "pem") {
            options += ["-cafile", caPath]
        }
        return options
    }
}
