//
//  TropApp.swift
//  Trop
//
//  Created by 686udjie on 28/06/2026.
//

import Nuke
import SwiftUI
import UserNotifications

@main
struct TropApp: App {
    /// Lo primero de todo: si hay una copia de seguridad preparada para restaurar, se vuelca ANTES de que se abra la base de datos o se lean los ajustes
    /// (los inicializadores de las propiedades se ejecutan en el orden en que estan escritas).
    private let restoredBackup: Bool = BackupRestore.applyPending()
    @State private var settings = SettingsStore.shared

    init() {
        _ = LaunchClock.start
        // La base de datos se abre en segundo plano al arrancar, no la primera vez que una pantalla la pide en el hilo principal.
        Task.detached(priority: .userInitiated) { _ = DatabaseService.shared }
        // El informe de reproduccion empieza de cero en cada arranque de la app.
        // La sesion anterior queda guardada ("Copiar sesion anterior"): sirve si la app se cerro sola o fallo.
        DiagLog.shared.archivePreviousSession()
        PlaybackReport.clear()
        PlaybackReport.record("app iniciada")
        // La voz de Speechify se quito de la app: se borran su clave, sus ajustes y sus frases guardadas.
        RadioSettings.removeSpeechifyLeftovers()
        Task { @MainActor in DiagLog.shared.start() }
        Task { @MainActor in LogUploadScheduler.start() }
        Task { @MainActor in BackupScheduler.start() }
        // El que recibe el toque de la notificacion tiene que estar puesto antes de que acabe el arranque.
        UNUserNotificationCenter.current().delegate = UpdateNotificationDelegate.shared
        Task { @MainActor in UpdateChecker.shared.start() }
        configureNuke()
        // El circulo del sistema al recargar tirando hacia abajo se deja transparente: lo sustituye el logo (`sonarRefreshable`).
        UIRefreshControl.appearance().tintColor = .clear
        ensureDirectories()
        Log.wireSwiftyTube()
        // Las duraciones que se piden para pintar las filas se guardan: sin esto se volvian a pedir todas en cada arranque (un /player por cancion).
        DurationCache.persist(to: URL.cachesDirectory.appending(path: "duraciones.json"))
        PlayerController.registerRemoteControlSupport()
        observePlaybackSettings()
        // El informe de reproduccion se guarda a disco cada segundo; al pasar a segundo plano, de inmediato.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { _ in
            PlaybackReport.flush()
            Task { @MainActor in SharedYouTubeClient.appLeftScreen() }
        }
        Task { await InnerTubeClient.tropShared.syncTropLocale() }
        // El widget de portadas: deja su marca en la carpeta compartida al abrir la app y al volver a ella.
        Task { @MainActor in WidgetDataStore.shared.start() }
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil
        ) { _ in
            Task { @MainActor in
                // Antes que nada: lo que se pida al volver ya sale por la conexion nueva.
                await SharedYouTubeClient.appCameBack()
                WidgetDataStore.shared.appBecameActive()
            }
        }
    }

    /// Re-applies mpv playback settings whenever the user changes the
    /// equalizer or the audio filters from any screen.
    private func observePlaybackSettings() {
        func register() {
            withObservationTracking {
                let settings = SettingsStore.shared
                _ = settings.equalizerEnabled
                _ = settings.equalizerGains
                _ = settings.audioNormalization
                _ = settings.gaplessPlayback
            } onChange: {
                Task { @MainActor in
                    PlayerController.shared.applyPlaybackSettings()
                    // La observacion salta una sola vez: se vuelve a registrar para el siguiente cambio.
                    register()
                }
            }
        }
        register()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(settings.preferredColorScheme)
                .tint(settings.accentColor)
                .environment(settings)
                .environment(\.downloadManager, DownloadManager.shared)
        }
    }

    private func configureNuke() {
        let dataCache = try? DataCache(name: "com.trop.nuke")
        dataCache?.sizeLimit = 2 * 1024 * 1024 * 1024

        var config = ImagePipeline.Configuration()
        config.dataCache = dataCache
        config.imageCache = ImageCache(costLimit: 100 * 1024 * 1024)

        ImagePipeline.shared = ImagePipeline(configuration: config)
    }

    private func ensureDirectories() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: docs.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: docs.appendingPathComponent("Player"), withIntermediateDirectories: true)
    }
}
