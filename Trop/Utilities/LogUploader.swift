//
//  LogUploader.swift
//  Trop
//
//  Sube el registro de la app a un repositorio privado de GitHub (API de contenidos), para poder revisar sesiones pasadas y
//  no solo la ultima. Es opcional: viene apagado y necesita un token de GitHub que se escribe en Ajustes (Acerca de) y se
//  guarda en el llavero; el token nunca esta en el repo de la app.
//
//  Que se sube (ver LogSpool): por cada sesion, `sesiones/<dia>/<hora de arranque>/`
//  - `parte-NNN.txt`: el registro completo en trozos; cada trozo se sube UNA vez (nunca se reescribe).
//  - `reproducciones.tsv`: una linea por cancion que ha sonado.
//  - `resumen.txt`: el resumen de la sesion (CPU, memoria, red, pantallas...), que se va reescribiendo.
//  Cuando: a los 45 s de arrancar, cada 5 minutos, al pasar a segundo plano y al parar la radio. Lo que no se pudo subir
//  (sin red, app cerrada) queda en disco y se sube en el siguiente arranque.
//

import Foundation
import UIKit

enum LogUploadSettings {
    static let enabledKey = "logs.upload.enabled"
    static let repoKey = "logs.upload.repo"
    static let statusKey = "logs.upload.status"
    static let heartbeatKey = "logs.heartbeat"
    static let defaultRepo = "viictorpg98/sonar-logs"
    static let interval: UInt64 = 300

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var repo: String {
        let saved = (UserDefaults.standard.string(forKey: repoKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return saved.isEmpty ? defaultRepo : saved
    }

    static var isConfigured: Bool { isEnabled && !RadioSettings.githubLogToken.isEmpty }

    /// Lo ultimo que paso con la subida (se ensena en Ajustes).
    static var status: String {
        get { UserDefaults.standard.string(forKey: statusKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: statusKey) }
    }
}

actor LogUploader {
    static let shared = LogUploader()

    /// El sha de cada archivo que se reescribe (el repo lo pide para cambiar un archivo que ya existe).
    private var shas: [String: String] = [:]
    private var playsSize: [String: Int] = [:]
    private var busy = false
    private var lastUpload = Date.distantPast
    private let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private init() {}

    /// Sube lo pendiente. `manual`: el boton de Ajustes o el paso a segundo plano (sin esperar entre subidas).
    func upload(manual: Bool = false) async {
        guard LogUploadSettings.isConfigured else {
            if manual { LogUploadSettings.status = NSLocalizedString("Turn it on and add the token first.", comment: "") }
            return
        }
        // Una sola subida a la vez (el temporizador, el segundo plano y la radio pueden coincidir).
        guard !busy else { return }
        guard manual || Date().timeIntervalSince(lastUpload) >= 15 else { return }
        busy = true
        defer { busy = false }
        lastUpload = Date()
        let spool = LogSpool.shared
        spool.rotate()
        do {
            for name in spool.otherSessions() { try await uploadSession(name, isCurrent: false) }
            try await uploadSession(spool.sessionName, isCurrent: true)
            LogUploadSettings.status = String(format: NSLocalizedString("Uploaded at %@.", comment: ""), stamp.string(from: Date()))
        } catch {
            LogUploadSettings.status = String(format: NSLocalizedString("Upload failed: %@", comment: ""), error.localizedDescription)
        }
    }

    /// `2026-12-07_120605` -> `sesiones/2026-12-07/120605`.
    private static func remoteFolder(for session: String) -> String {
        let parts = session.split(separator: "_", maxSplits: 1).map(String.init)
        return parts.count == 2 ? "sesiones/\(parts[0])/\(parts[1])" : "sesiones/\(session)"
    }

    private func uploadSession(_ session: String, isCurrent: Bool) async throws {
        let spool = LogSpool.shared
        let folder = Self.remoteFolder(for: session)
        for file in spool.chunks(in: session) {
            if let data = try? Data(contentsOf: file), !data.isEmpty {
                try await putFile(path: folder + "/" + file.lastPathComponent, data: Data(Self.redacted(String(decoding: data, as: UTF8.self)).utf8))
            }
            spool.remove(file)
        }
        if let plays = spool.playsFile(in: session), let data = try? Data(contentsOf: plays), !data.isEmpty {
            let path = folder + "/reproducciones.tsv"
            if !isCurrent || playsSize[path] != data.count {
                try await putFile(path: path, data: data)
                playsSize[path] = data.count
            }
        }
        if isCurrent {
            let summary = DiagLog.isEnabled ? DiagLog.shared.report(summaryOnly: true) : PlaybackReport.text
            if !summary.isEmpty {
                let text = "Subido a las \(stamp.string(from: Date()))\n" + Self.redacted(summary)
                try await putFile(path: folder + "/resumen.txt", data: Data(text.utf8))
            }
        } else {
            spool.removeSession(session)
        }
    }

    // MARK: - GitHub

    private struct UploadError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func putFile(path: String, data: Data, retry: Bool = true) async throws {
        var body: [String: Any] = [
            "message": "registro \(stamp.string(from: Date()))",
            "content": data.base64EncodedString()
        ]
        if let sha = shas[path] { body["sha"] = sha }
        let (response, status) = try await send(path: path, method: "PUT", body: try JSONSerialization.data(withJSONObject: body))
        switch status {
        case 200, 201:
            let json = try? JSONSerialization.jsonObject(with: response) as? [String: Any]
            shas[path] = (json?["content"] as? [String: Any])?["sha"] as? String
        case 409, 422:
            // El archivo ya existe y no teniamos su sha (o el que teniamos ya no vale): se pide y se repite una vez.
            guard retry else { throw UploadError(message: "\(status)") }
            shas[path] = try await currentSha(path: path)
            try await putFile(path: path, data: data, retry: false)
        case 401, 403:
            throw UploadError(message: NSLocalizedString("the token is not valid or has no permission.", comment: ""))
        case 404:
            throw UploadError(message: NSLocalizedString("repository not found (or the token cannot see it).", comment: ""))
        default:
            let json = try? JSONSerialization.jsonObject(with: response) as? [String: Any]
            throw UploadError(message: "\(status) \(json?["message"] as? String ?? "")")
        }
    }

    private func currentSha(path: String) async throws -> String? {
        let (data, status) = try await send(path: path, method: "GET", body: nil)
        guard status == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["sha"] as? String
    }

    private func send(path: String, method: String, body: Data?) async throws -> (Data, Int) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        guard let url = URL(string: "https://api.github.com/repos/\(LogUploadSettings.repo)/contents/\(encoded)") else {
            throw UploadError(message: NSLocalizedString("the repository name is not valid.", comment: ""))
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(RadioSettings.githubLogToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Sonar", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // MARK: - Limpieza

    /// Por si alguna clave llegara a colarse en una linea del registro, no se sube.
    nonisolated(unsafe) private static let secretPatterns: [NSRegularExpression] = [
        #"AIza[0-9A-Za-z_\-]{30,}"#,
        #"github_pat_[A-Za-z0-9_]+"#,
        #"gh[pousr]_[A-Za-z0-9]{20,}"#,
        #"(?i)(api[_-]?key|token|authorization|bearer)([\"'=: ]+)[A-Za-z0-9_\-\.]{16,}"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func redacted(_ text: String) -> String {
        var result = text
        for pattern in secretPatterns {
            let range = NSRange(result.startIndex..., in: result)
            result = pattern.stringByReplacingMatches(in: result, range: range, withTemplate: "[oculto]")
        }
        return result
    }
}

/// Cuando se sube: poco despues de arrancar, cada 5 minutos y al pasar a segundo plano (la radio, al pararse, lo pide ella).
/// Ademas, el "latido" (ver abajo) y la foto de los ajustes.
@MainActor
enum LogUploadScheduler {
    private static var started = false

    static func start() {
        guard !started else { return }
        started = true
        LogSpool.shared.cleanOld()
        reportPreviousSession()
        LogSnapshot.record()
        beat()
        Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                beat()
            }
        }
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            while !Task.isCancelled {
                await LogUploader.shared.upload()
                try? await Task.sleep(nanoseconds: LogUploadSettings.interval * 1_000_000_000)
            }
        }
        let center = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification,
                     UIApplication.willEnterForegroundNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in beat() }
            }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                beat()
                uploadBeforeSuspending()
            }
        }
    }

    /// El "latido": cada 30 s y en cada cambio de estado se apunta la hora, si la app esta abierta o en segundo plano y si suena algo.
    /// iOS casi nunca avisa al cerrar la app, asi que en el siguiente arranque el ultimo latido dice como acabo la sesion anterior:
    /// abierta en pantalla = cierre inesperado probable; en segundo plano = el sistema la cerro (normal).
    private static func beat() {
        let state: String
        switch UIApplication.shared.applicationState {
        case .active: state = "abierta"
        case .inactive: state = "inactiva"
        default: state = "segundo plano"
        }
        UserDefaults.standard.set([
            "at": Date().timeIntervalSince1970,
            "state": state,
            "playing": NowPlaying.shared.isPlaying,
            "session": LogSpool.shared.sessionName
        ] as [String: Any], forKey: LogUploadSettings.heartbeatKey)
    }

    private static func reportPreviousSession() {
        guard let saved = UserDefaults.standard.dictionary(forKey: LogUploadSettings.heartbeatKey),
              let at = saved["at"] as? Double else { return }
        let state = saved["state"] as? String ?? "?"
        let playing = saved["playing"] as? Bool ?? false
        let session = saved["session"] as? String ?? "?"
        let gap = Int(Date().timeIntervalSince1970 - at)
        let verdict: String
        switch state {
        case "abierta": verdict = "estaba abierta en pantalla: cierre inesperado probable"
        case "inactiva": verdict = "estaba inactiva (control o notificacion encima): cierre inesperado posible"
        default: verdict = "estaba en segundo plano: lo normal si el sistema la cerro"
        }
        PlaybackReport.record("sesion anterior (\(session)): ultimo latido hace \(gap) s con la app \(state)\(playing ? " y sonando" : ""); \(verdict)")
    }

    /// Pide unos segundos extra al sistema para que la subida termine aunque la app pase a segundo plano.
    private static func uploadBeforeSuspending() {
        guard LogUploadSettings.isConfigured else { return }
        let box = BackgroundTaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "sonar-logs") {
            Task { @MainActor in box.end() }
        }
        Task.detached(priority: .utility) {
            await LogUploader.shared.upload(manual: true)
            await MainActor.run { box.end() }
        }
    }
}

@MainActor
private final class BackgroundTaskBox {
    var id = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
