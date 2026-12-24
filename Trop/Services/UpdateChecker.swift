//
//  UpdateChecker.swift
//  Trop
//
//  ¿Hay una version mas nueva? Se pregunta a la release "nightly" de GitHub (publica, sin claves): al traer la app delante y, con musica
//  sonando en segundo plano, cada 10 minutos. Al verla sale un icono en la cabecera del Inicio y, con la app en segundo plano, una
//  notificacion. Con la app cerrada no se puede avisar (las notificaciones enviadas desde fuera piden una cuenta de desarrollador de pago).
//

import Foundation
import Observation
import UIKit
import UserNotifications

@Observable
@MainActor
final class UpdateChecker {
    static let shared = UpdateChecker()

    nonisolated static let notificationId = "sonar.update"
    private static let release = "https://api.github.com/repos/viictorpg98/TropVPG/releases/tags/nightly"
    private static let ipa = "https://github.com/viictorpg98/TropVPG/releases/download/nightly/Trop.ipa"
    private static let notifiedKey = "update.notifiedBuild.v1"

    /// El numero de compilacion instalada (el de la ejecucion de GitHub).
    let installedBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    /// La compilacion publicada, si es mas nueva que la instalada.
    private(set) var newBuild: Int?
    @ObservationIgnored private var lastCheck: Date?

    private init() {}

    func start() {
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in UpdateChecker.shared.appBecameActive() }
        }
        if UIApplication.shared.applicationState == .active { appBecameActive() }
    }

    private func appBecameActive() {
        // El iPhone solo pregunta la primera vez.
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) }
        checkIfDue()
    }

    /// Se llama a menudo: solo pregunta a GitHub cada 2 minutos con la app delante y cada 10 en segundo plano.
    func checkIfDue() {
        let wait: TimeInterval = UIApplication.shared.applicationState == .active ? 120 : 600
        if let lastCheck, Date().timeIntervalSince(lastCheck) < wait { return }
        guard installedBuild > 0, NetworkMonitor.shared.hasConnection else { return }
        lastCheck = Date()
        Task { await check() }
    }

    private func check() async {
        guard let url = URL(string: Self.release) else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let notes = json["body"] as? String,
              let published = Self.build(in: notes) else { return }
        let newer = published > installedBuild ? published : nil
        if let newer, newBuild != newer {
            PlaybackReport.record("actualizacion: publicada la \(newer), instalada la \(installedBuild)")
        }
        newBuild = newer
        // Solo en segundo plano de verdad: con la app "inactiva" (centro de control) iOS no la enseñaria y se daria por avisada.
        if let newer, UIApplication.shared.applicationState == .background { await notify(newer) }
    }

    /// Las notas de la release empiezan por "Latest main build (#316)".
    private static func build(in notes: String) -> Int? {
        guard let range = notes.range(of: #"\(#\d+\)"#, options: .regularExpression) else { return nil }
        return Int(notes[range].filter(\.isNumber))
    }

    /// Una sola vez por compilacion, y sin sonido para no tapar la musica.
    private func notify(_ build: Int) async {
        guard UserDefaults.standard.integer(forKey: Self.notifiedKey) < build else { return }
        let content = UNMutableNotificationContent()
        content.title = String(format: NSLocalizedString("Sonar %d is ready", comment: ""), build)
        content.body = NSLocalizedString("Tap to install it", comment: "")
        let request = UNNotificationRequest(identifier: Self.notificationId, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            UserDefaults.standard.set(build, forKey: Self.notifiedKey)
            PlaybackReport.record("actualizacion: notificacion de la \(build)")
        } catch {
            PlaybackReport.record("actualizacion: no se pudo notificar la \(build)")
        }
    }

    /// Abre SideStore con el IPA publicado y, ya delante, cierra Sonar: con la app viva la instalacion parece no terminar.
    func install() {
        guard let link = URL(string: "sidestore://install?url=\(Self.ipa)") else { return }
        PlaybackReport.record("actualizacion: se abre SideStore")
        UIApplication.shared.open(link, options: [:]) { opened in
            Task { @MainActor in
                if opened {
                    await UpdateChecker.shared.quitForInstall()
                } else {
                    PlaybackNotice.shared.show(NSLocalizedString("Could not open SideStore", comment: ""), style: .error)
                }
            }
        }
    }

    /// La cola queda guardada; al volver a abrir, la cancion empieza desde el principio.
    private func quitForInstall() async {
        // Sin musica, iOS la suspenderia enseguida y el cierre llegaria al volver a abrirla.
        let task = UIApplication.shared.beginBackgroundTask(withName: "instalar", expirationHandler: nil)
        // Deja terminar lo que arranca al pasar a segundo plano (registro, copia, gustos); SideStore mientras descarga.
        try? await Task.sleep(for: .seconds(6))
        NowPlaying.shared.persistQueueState()
        PlaybackReport.record("actualizacion: se cierra Sonar para instalar")
        try? await Task.sleep(for: .seconds(0.5))
        // Si no se llego a salir de Sonar (o ya se ha vuelto), no se cierra.
        guard UIApplication.shared.applicationState == .background else {
            PlaybackReport.record("actualizacion: no se cierra, Sonar sigue delante")
            UIApplication.shared.endBackgroundTask(task)
            return
        }
        PlaybackReport.flush()
        LogSpool.shared.flushNow()
        // Como al cerrarla desde el selector de apps: sin pasar por los destructores con el reproductor en marcha.
        _exit(0)
    }
}

/// Al tocar la notificacion de version nueva, se abre SideStore.
final class UpdateNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = UpdateNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.identifier == UpdateChecker.notificationId {
            Task { @MainActor in
                // La app esta volviendo delante: abrir otra antes de que termine no hace nada.
                try? await Task.sleep(for: .seconds(1))
                UpdateChecker.shared.install()
            }
        }
        completionHandler()
    }
}
