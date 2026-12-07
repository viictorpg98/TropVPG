//
//  LogUploader.swift
//  Trop
//
//  Sube el registro de la sesion a un repositorio privado de GitHub (API de contenidos), para poder revisar sesiones
//  pasadas y no solo la ultima. Es opcional: viene apagado y necesita un token de GitHub que se escribe en Ajustes
//  (Acerca de) y se guarda en el llavero; el token nunca esta en el repo de la app.
//
//  Cada sesion de la app tiene su archivo (`sesiones/<dia>/<hora de arranque>.txt`) y se va reescribiendo: cada 5 minutos,
//  al pasar a segundo plano y al parar la radio.
//

import Foundation
import UIKit

enum LogUploadSettings {
    static let enabledKey = "logs.upload.enabled"
    static let repoKey = "logs.upload.repo"
    static let statusKey = "logs.upload.status"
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

    private var sha: String?
    private var lastUpload = Date.distantPast
    private let path: String
    private let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private init() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd/HHmmss"
        path = "sesiones/" + formatter.string(from: LaunchClock.start) + ".txt"
    }

    /// Sube el registro. `manual`: el boton de Ajustes (sin esperar entre subidas y dejando dicho el motivo si falla).
    func upload(manual: Bool = false) async {
        guard LogUploadSettings.isConfigured else {
            if manual { LogUploadSettings.status = NSLocalizedString("Turn it on and add the token first.", comment: "") }
            return
        }
        guard manual || Date().timeIntervalSince(lastUpload) >= 15 else { return }
        lastUpload = Date()
        let raw = DiagLog.isEnabled ? DiagLog.shared.report(full: true) : PlaybackReport.text
        guard !raw.isEmpty else {
            if manual { LogUploadSettings.status = NSLocalizedString("There is nothing to upload yet.", comment: "") }
            return
        }
        let text = "Subido a las \(stamp.string(from: Date()))\n" + Self.redacted(raw)
        do {
            try await put(text)
            LogUploadSettings.status = String(format: NSLocalizedString("Uploaded at %@.", comment: ""), stamp.string(from: Date()))
        } catch {
            LogUploadSettings.status = String(format: NSLocalizedString("Upload failed: %@", comment: ""), error.localizedDescription)
        }
    }

    // MARK: - GitHub

    private struct UploadError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func put(_ text: String, retry: Bool = true) async throws {
        var body: [String: Any] = [
            "message": "registro \(stamp.string(from: Date()))",
            "content": Data(text.utf8).base64EncodedString()
        ]
        if let sha { body["sha"] = sha }
        let (data, status) = try await send(method: "PUT", body: try JSONSerialization.data(withJSONObject: body))
        switch status {
        case 200, 201:
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            sha = (json?["content"] as? [String: Any])?["sha"] as? String
        case 409, 422:
            // El archivo ya existe y no teniamos su sha, o el que teniamos ya no vale: se pide y se repite una vez.
            guard retry else { throw UploadError(message: "\(status)") }
            sha = try await currentSha()
            try await put(text, retry: false)
        case 401, 403:
            throw UploadError(message: NSLocalizedString("the token is not valid or has no permission.", comment: ""))
        case 404:
            throw UploadError(message: NSLocalizedString("repository not found (or the token cannot see it).", comment: ""))
        default:
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw UploadError(message: "\(status) \(json?["message"] as? String ?? "")")
        }
    }

    private func currentSha() async throws -> String? {
        let (data, status) = try await send(method: "GET", body: nil)
        guard status == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["sha"] as? String
    }

    private func send(method: String, body: Data?) async throws -> (Data, Int) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        guard let url = URL(string: "https://api.github.com/repos/\(LogUploadSettings.repo)/contents/\(encoded)") else {
            throw UploadError(message: NSLocalizedString("the repository name is not valid.", comment: ""))
        }
        var request = URLRequest(url: url, timeoutInterval: 45)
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
@MainActor
enum LogUploadScheduler {
    private static var started = false

    static func start() {
        guard !started else { return }
        started = true
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            while !Task.isCancelled {
                await LogUploader.shared.upload()
                try? await Task.sleep(nanoseconds: LogUploadSettings.interval * 1_000_000_000)
            }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in uploadBeforeSuspending() }
        }
    }

    /// Pide unos segundos extra al sistema para que la subida termine aunque la app pase a segundo plano.
    private static func uploadBeforeSuspending() {
        guard LogUploadSettings.isConfigured else { return }
        let box = BackgroundTaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "sonar-logs") {
            Task { @MainActor in box.end() }
        }
        Task.detached(priority: .utility) {
            // El informe a disco se vuelca antes (lo hace DiagLog al pasar a segundo plano); aqui se sube el de memoria.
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
