//
//  SwiftyTubeShared.swift
//  Trop
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation
@_exported import SwiftyTube

/// Shared InnerTube client for the music service (replaces `InnerTube.shared`).
extension InnerTubeClient {
    /// Es el que hay AHORA: se puede sustituir (ver `SharedYouTubeClient`). No guardarlo en una propiedad.
    static var tropShared: InnerTubeClient { SharedYouTubeClient.current }
}

/// El cliente en uso. Se cambia por otro, con la misma sesion y region, cuando su conexion se queda muerta: la libreria no deja cerrarla
/// y cada reintento volvia a usarla (23-12-2026: dos minutos sin cargar canciones con el wifi bien, hasta reabrir la app).
enum SharedYouTubeClient {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var client = make()
    nonisolated(unsafe) private static var renewedAt = Date.distantPast
    /// Desde cuando esta la app fuera de la pantalla (`nil`: delante).
    @MainActor private static var leftAt: Date?

    /// 12 s sin respuesta por intento (la libreria trae 30 y reintenta 3 veces). Es tiempo sin recibir nada, asi que una respuesta
    /// grande que va llegando no se corta.
    private static func make() -> InnerTubeClient {
        var config = SwiftyTubeConfig.music
        config.timeoutSeconds = 12
        return InnerTubeClient(config: config)
    }

    static var current: InnerTubeClient {
        lock.lock()
        defer { lock.unlock() }
        return client
    }

    static var renewedRecently: Bool {
        lock.lock()
        defer { lock.unlock() }
        return Date().timeIntervalSince(renewedAt) < 60
    }

    @MainActor static func appLeftScreen() {
        leftAt = Date()
    }

    @MainActor static func appCameBack() async {
        await renewIfAway()
        leftAt = nil
    }

    /// Tras un rato fuera y sin musica, iOS ha podido congelar la app y la conexion estar muerta sin que se note: se cambia antes de usarla
    /// (25-12-2026: al volver, la radio se quedo sin novedades y la primera cancion espero 6 s con el wifi bien).
    @MainActor static func renewIfAway() async {
        guard let since = leftAt, Date().timeIntervalSince(since) > 20,
              !NowPlaying.shared.isPlaying, NowPlaying.shared.loadingTrackId == nil else { return }
        // Desde el widget o la voz la app sigue fuera: que la siguiente orden seguida no la cambie otra vez.
        leftAt = Date()
        let old = current
        let fresh = InnerTubeClient(config: await old.config, auth: await old.currentAuth())
        // No cuenta como corte: la red de seguridad de `YouTubeRead` sigue puesta.
        if swap(old, for: fresh, afterStall: false) {
            PlaybackReport.record("YouTube: conexion nueva tras \(Int(Date().timeIntervalSince(since))) s fuera sin musica")
        }
    }

    /// Al pasar de Wi-Fi a datos (o al reves) la conexion abierta es de la red de antes y la primera peticion podia quedarse colgada
    /// (28-12-2026: 6 s sin cargar la cancion al salir de casa).
    static func renewForNetworkChange() async {
        let old = current
        let fresh = InnerTubeClient(config: await old.config, auth: await old.currentAuth())
        // No cuenta como corte: la red de seguridad de `YouTubeRead` sigue puesta.
        if swap(old, for: fresh, afterStall: false) {
            PlaybackReport.record("YouTube: conexion nueva por el cambio de red")
        }
    }

    /// Cambia `stalled` por uno nuevo. Si otra peticion ya lo cambio, no hace nada. `true` si lo ha cambiado esta llamada.
    static func renew(replacing stalled: InnerTubeClient) async -> Bool {
        guard current === stalled else { return false }
        let fresh = InnerTubeClient(config: await stalled.config, auth: await stalled.currentAuth())
        return swap(stalled, for: fresh, afterStall: true)
    }

    private static func swap(_ old: InnerTubeClient, for fresh: InnerTubeClient, afterStall: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard client === old else { return false }
        client = fresh
        if afterStall { renewedAt = Date() }
        return true
    }
}

/// Consultas a YouTube (nunca escrituras: repetirlas podria duplicar) con red de seguridad: si no contesta a tiempo, se cambia de
/// conexion y se repite una vez, ya sin limite propio.
enum YouTubeRead {
    private struct Box<Value>: @unchecked Sendable { let value: Value }
    private struct Stalled: Error {}

    /// `/player` contesta en decimas de segundo y ocupa poco.
    static let playerPatience = 6.0
    /// Inicio, listas y busquedas pueden ocupar 2 MB y tardar 10 s sin que pase nada raro.
    static let pagePatience = 15.0

    static func run<Value>(
        _ what: String,
        patience: Double,
        _ operation: @escaping @Sendable (InnerTubeClient) async throws -> Value
    ) async throws -> Value {
        let client = InnerTubeClient.tropShared
        // Recien cambiada la conexion no se corta: con la red lenta de verdad se estaria cambiando sin parar.
        if SharedYouTubeClient.renewedRecently { return try await operation(client) }
        do {
            let first = try await withThrowingTaskGroup(of: Box<Value>.self, returning: Box<Value>.self) { group in
                group.addTask { Box(value: try await operation(client)) }
                group.addTask {
                    try await Task.sleep(for: .seconds(patience))
                    throw Stalled()
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            }
            return first.value
        } catch is Stalled {
            try Task.checkCancellation()
            if await SharedYouTubeClient.renew(replacing: client) {
                PlaybackReport.record("YouTube: \(what) sin respuesta en \(Int(patience)) s, conexion nueva")
            }
            let start = Date()
            do {
                let value = try await operation(InnerTubeClient.tropShared)
                PlaybackReport.record("YouTube: al repetir, \(what) respondio en \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                return value
            } catch {
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                PlaybackReport.record("YouTube: al repetir, \(what) fallo en \(ms) ms: \(error.localizedDescription)")
                throw error
            }
        }
    }

    static func player(videoId: String, client: YouTubeClient? = nil) async throws -> [String: Any] {
        try await run("/player", patience: playerPatience) { try await $0.player(videoId: videoId, client: client) }
    }

    static func browse(
        browseId: String? = nil,
        params: String? = nil,
        continuation: String? = nil,
        formData: [String: Any]? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let form = Box(value: formData)
        return try await run("browse", patience: pagePatience) {
            try await $0.browse(browseId: browseId, params: params, continuation: continuation, formData: form.value, locale: locale)
        }
    }

    static func next(videoId: String? = nil, playlistId: String? = nil) async throws -> [String: Any] {
        try await run("next", patience: pagePatience) { try await $0.next(videoId: videoId, playlistId: playlistId) }
    }

    static func search(
        query: String,
        params: String? = nil,
        continuation: String? = nil,
        client: YouTubeClient? = nil
    ) async throws -> [String: Any] {
        try await run("search", patience: pagePatience) {
            try await $0.search(query: query, params: params, continuation: continuation, client: client)
        }
    }
}

extension CookieStore: AuthStateProvider {}

/// Mirrors the old behavior of reading the region from settings per request.
extension InnerTubeClient {
    func syncTropLocale() {
        let country = SettingsStore.shared.contentCountry
        updateLocale(YouTubeLocale(gl: country.isEmpty ? "US" : country, hl: "en"))
    }
}

extension YouTubeLocale {
    /// Misma region que el resto de la app pero con el idioma del dispositivo. Se usa solo en lo que
    /// ensena titulos de podcasts: pidiendolos en ingles, YouTube los devuelve traducidos al ingles
    /// aunque el podcast sea en espanol. El resto de la app sigue en ingles porque interpreta textos.
    static var deviceLanguage: YouTubeLocale {
        let country = SettingsStore.shared.contentCountry
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        return YouTubeLocale(gl: country.isEmpty ? "US" : country, hl: language)
    }
}

/// Live cipher/PoToken/format-sink wiring for stream resolution.
extension StreamResolveProviders {
    static var tropLive: StreamResolveProviders {
        var providers = StreamResolveProviders.live
        providers.poTokenProvider = { videoId in
            try? await PoTokenSource.shared.generate(
                videoId: videoId,
                sessionId: PlaybackManager.sessionId
            )
        }
        providers.resolvedFormatHandler = { info in
            _ = try? await DatabaseService.shared.insertOrReplace(FormatEntity(
                id: info.videoId,
                itag: info.itag,
                mimeType: info.mimeType,
                codecs: info.codecs,
                bitrate: info.bitrate,
                sampleRate: 0,
                contentLength: info.contentLength,
                loudnessDb: info.loudnessDb,
                perceptualLoudnessDb: nil,
                playbackUrl: info.playbackUrl
            ))
        }
        return providers
    }
}
