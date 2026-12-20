//
//  BackupService.swift
//  Trop
//
//  La copia de seguridad AUTOMATICA: cada dia (cuando hay token de GitHub) se sube una copia de lo que la app ha aprendido y guardado al repo PRIVADO de
//  registros (`copia/AAAA-MM-DD.bin`; se guardan las ultimas 7, nunca se sobrescribe la de un dia anterior). Con SideStore el contenedor de la app muere
//  con ella (reinstalar borrandola, cambiar de movil), asi que la copia tiene que vivir fuera: el repo privado es lo unico a lo que se llega sin iCloud.
//
//  Que va: la base de datos (historial de escuchas, Me gusta, listas...) y los ajustes y la memoria propios (gustos, saltos, marcas de dormir, radio...).
//  Que NO va: las claves y tokens (Gemini, Fish, GitHub), el estado que no se debe restaurar (cola de descargas, latido, mezcla sin conexion...) ni los
//  archivos de audio. Restaurar es manual: se elige una copia en Ajustes > Acerca de, queda preparada y se aplica al abrir la app de nuevo.
//

import Foundation
import GRDB
import UIKit

enum BackupSettings {
    static let autoKey = "backup.auto"
    static let lastAtKey = "backup.lastAt"
    static let statusKey = "backup.status"
    static let pendingName = "pending-restore.bin"
    static let folder = "copia"
    static let interval: TimeInterval = 20 * 3600
    static let keepCopies = 7

    static var isAuto: Bool { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
    static var hasToken: Bool { !RadioSettings.githubLogToken.isEmpty }

    static var lastAt: Date? {
        (UserDefaults.standard.object(forKey: lastAtKey) as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    static var status: String {
        get { UserDefaults.standard.string(forKey: statusKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: statusKey) }
    }

    private static let prefixes = [
        "settings.", "taste.", "sleepFilter.", "radio.", "likeStore.", "hiddenArtists.", "automix.", "playback.skips",
        "counters.", "episode.positions", "Search."
    ]

    /// Que claves de los ajustes entran en la copia: solo las de la lista, y nunca nada que parezca una clave o un token.
    static func keep(_ key: String) -> Bool {
        guard prefixes.contains(where: { key.hasPrefix($0) }) else { return false }
        let lower = key.lowercased()
        let secret = ["fallback", "token", "secret", "cookie", "password", "apikey", "key.fallback"]
        if secret.contains(where: { lower.contains($0) }) { return false }
        return key != "radio.status"
    }
}

struct BackupCopy: Identifiable, Hashable {
    let name: String
    let size: Int
    let sha: String
    var id: String { name }

    /// `2026-12-20.bin` -> `2026-12-20`.
    var dayText: String { name.replacingOccurrences(of: ".bin", with: "") }

    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
}

/// Lo que se aplica AL ARRANCAR, antes de que nada abra la base de datos ni lea los ajustes (ver TropApp): una copia preparada se vuelca encima.
enum BackupRestore {
    static func applyPending() -> Bool {
        let fileManager = FileManager.default
        guard let support = try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return false }
        let pending = support.appendingPathComponent(BackupSettings.pendingName)
        guard fileManager.fileExists(atPath: pending.path) else { return false }
        defer { try? fileManager.removeItem(at: pending) }
        guard let data = try? Data(contentsOf: pending),
              let plist = try? BackupService.decode(data),
              let database = plist["database"] as? Data, !database.isEmpty else {
            BackupSettings.status = NSLocalizedString("The prepared copy could not be read. Nothing was changed.", comment: "")
            return false
        }
        let databaseURL = support.appendingPathComponent("trop.sqlite")
        // La base de ahora se guarda aparte por si la copia no era la buena (solo el archivo principal: sirve como foto de hace un rato).
        let before = support.appendingPathComponent("trop-antes-de-restaurar.sqlite")
        try? fileManager.removeItem(at: before)
        try? fileManager.copyItem(at: databaseURL, to: before)
        for suffix in ["", "-wal", "-shm"] {
            try? fileManager.removeItem(at: support.appendingPathComponent("trop.sqlite" + suffix))
        }
        do {
            try database.write(to: databaseURL)
        } catch {
            BackupSettings.status = String(format: NSLocalizedString("Restore failed: %@", comment: ""), error.localizedDescription)
            return false
        }
        if let defaults = plist["defaults"] as? [String: Any] {
            for (key, value) in defaults where BackupSettings.keep(key) { UserDefaults.standard.set(value, forKey: key) }
        }
        let day = (plist["date"] as? Date).map { Self.dayFormatter.string(from: $0) } ?? "?"
        BackupSettings.status = String(format: NSLocalizedString("Copy from %@ restored.", comment: ""), day)
        return true
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

extension DatabaseService {
    /// Una foto limpia de la base de datos en un solo archivo (la base va en modo WAL: copiar el archivo a pelo perderia lo ultimo escrito).
    func snapshot() async throws -> (data: Data, events: Int, songs: Int) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sonar-copia-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        try await dbPool.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM INTO ?", arguments: [url.path])
        }
        let counts = try await dbPool.read { db -> (Int, Int) in
            (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM event") ?? 0, try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM song") ?? 0)
        }
        return (try Data(contentsOf: url), counts.0, counts.1)
    }
}

actor BackupService {
    static let shared = BackupService()

    private var busy = false
    private init() {}

    private struct BackupError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: - Subir

    /// La copia de cada dia: la lanza el planificador (ver LogUploadScheduler). `force`: el boton de Ajustes (sin esperar y aunque este apagada la automatica).
    func runIfDue(force: Bool = false) async {
        guard !busy else { return }
        guard BackupSettings.hasToken else {
            if force { BackupSettings.status = NSLocalizedString("Add the GitHub token first.", comment: "") }
            return
        }
        if !force {
            guard BackupSettings.isAuto else { return }
            if let last = BackupSettings.lastAt, Date().timeIntervalSince(last) < BackupSettings.interval { return }
        }
        busy = true
        defer { busy = false }
        do {
            try await backUp()
        } catch {
            BackupSettings.status = String(format: NSLocalizedString("Backup failed: %@", comment: ""), error.localizedDescription)
        }
    }

    private func backUp() async throws {
        // Con la base temporal (la del disco no se pudo abrir) no hay nada que guardar: seria una copia vacia.
        guard !DatabaseService.shared.usingFallback else {
            BackupSettings.status = NSLocalizedString("The database could not be opened, so no backup was made.", comment: "")
            return
        }
        let snapshot = try await DatabaseService.shared.snapshot()
        guard snapshot.events > 0 || snapshot.songs > 0 else {
            BackupSettings.status = NSLocalizedString("Nothing to back up yet.", comment: "")
            return
        }
        let payload = try Self.encode(database: snapshot.data, events: snapshot.events)
        let existing = try await listCopies()
        // Defensa contra una copia casi vacia (por ejemplo la app recien reinstalada): si pesa mucho menos que la mayor de las que hay, no se sube.
        if let biggest = existing.map(\.size).max(), biggest > 100_000, payload.count * 10 < biggest * 3 {
            BackupSettings.status = NSLocalizedString("The new copy is much smaller than the earlier ones, so it was not uploaded. Restore first if you reinstalled.", comment: "")
            return
        }
        let name = Self.todayName() + ".bin"
        let path = BackupSettings.folder + "/" + name
        var body: [String: Any] = ["message": "copia \(Self.todayName())", "content": payload.base64EncodedString()]
        if let sha = existing.first(where: { $0.name == name })?.sha { body["sha"] = sha }
        let (response, status) = try await send(path: path, method: "PUT", body: try JSONSerialization.data(withJSONObject: body))
        guard status == 200 || status == 201 else { throw BackupError(message: Self.describe(status: status, data: response)) }

        // Se guardan las ultimas 7: las mas antiguas se borran.
        let all = (existing.filter { $0.name != name } + [BackupCopy(name: name, size: payload.count, sha: "")]).sorted { $0.name > $1.name }
        for old in all.dropFirst(BackupSettings.keepCopies) where !old.sha.isEmpty {
            let remove: [String: Any] = ["message": "borrar copia antigua", "sha": old.sha]
            _ = try? await send(path: BackupSettings.folder + "/" + old.name, method: "DELETE", body: try JSONSerialization.data(withJSONObject: remove))
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: BackupSettings.lastAtKey)
        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM HH:mm"
        BackupSettings.status = String(format: NSLocalizedString("Backup uploaded on %@ (%@).", comment: ""), formatter.string(from: Date()), ByteCountFormatter.string(fromByteCount: Int64(payload.count), countStyle: .file))
    }

    // MARK: - Restaurar

    func listCopies() async throws -> [BackupCopy] {
        let (data, status) = try await send(path: BackupSettings.folder, method: "GET", body: nil)
        if status == 404 { return [] }
        guard status == 200 else { throw BackupError(message: Self.describe(status: status, data: data)) }
        let items = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        return items.compactMap { item -> BackupCopy? in
            guard let name = item["name"] as? String, name.hasSuffix(".bin"), let sha = item["sha"] as? String else { return nil }
            return BackupCopy(name: name, size: item["size"] as? Int ?? 0, sha: sha)
        }
        .sorted { $0.name > $1.name }
    }

    /// Baja una copia, comprueba que se puede leer y la deja preparada: se aplica al abrir la app de nuevo (antes de abrir la base de datos).
    func stageRestore(_ copy: BackupCopy) async throws {
        let (data, status) = try await send(path: BackupSettings.folder + "/" + copy.name, method: "GET", body: nil, raw: true)
        guard status == 200 else { throw BackupError(message: Self.describe(status: status, data: data)) }
        let plist = try Self.decode(data)
        guard let database = plist["database"] as? Data, !database.isEmpty else {
            throw BackupError(message: NSLocalizedString("The copy is empty or damaged.", comment: ""))
        }
        // Se abre la base de la copia y se cuentan las canciones: si no se puede, no se prepara nada.
        let check = FileManager.default.temporaryDirectory.appendingPathComponent("sonar-comprobar-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: check) }
        try database.write(to: check)
        do {
            let queue = try DatabaseQueue(path: check.path)
            _ = try await queue.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM song") }
        } catch {
            throw BackupError(message: NSLocalizedString("The copy is empty or damaged.", comment: ""))
        }
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try data.write(to: support.appendingPathComponent(BackupSettings.pendingName), options: .atomic)
    }

    // MARK: - Formato

    /// Un plist binario comprimido con zlib: la base de datos y los ajustes de la lista.
    static func encode(database: Data, events: Int) throws -> Data {
        var defaults: [String: Any] = [:]
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where BackupSettings.keep(key) { defaults[key] = value }
        let dictionary: [String: Any] = ["version": 1, "date": Date(), "events": events, "defaults": defaults, "database": database]
        let plist = try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
        return try (plist as NSData).compressed(using: .zlib) as Data
    }

    static func decode(_ data: Data) throws -> [String: Any] {
        let plist = try (data as NSData).decompressed(using: .zlib) as Data
        guard let dictionary = try PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any],
              (dictionary["version"] as? Int) == 1 else {
            throw BackupError(message: NSLocalizedString("The copy is empty or damaged.", comment: ""))
        }
        return dictionary
    }

    private static func todayName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    // MARK: - GitHub

    private static func describe(status: Int, data: Data) -> String {
        switch status {
        case 401, 403: return NSLocalizedString("the token is not valid or has no permission.", comment: "")
        case 404: return NSLocalizedString("repository not found (or the token cannot see it).", comment: "")
        default:
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String ?? ""
            return "\(status) \(message)"
        }
    }

    private func send(path: String, method: String, body: Data?, raw: Bool = false) async throws -> (Data, Int) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        // La copia lleva tu historial: nunca va al repositorio publico de la app.
        guard !LogUploadSettings.repo.lowercased().contains("tropvpg") else {
            throw BackupError(message: NSLocalizedString("the repository name is not valid.", comment: ""))
        }
        guard let url = URL(string: "https://api.github.com/repos/\(LogUploadSettings.repo)/contents/\(encoded)") else {
            throw BackupError(message: NSLocalizedString("the repository name is not valid.", comment: ""))
        }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(RadioSettings.githubLogToken)", forHTTPHeaderField: "Authorization")
        request.setValue(raw ? "application/vnd.github.raw+json" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Sonar", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

/// Cuando se hace la copia: a los 2 minutos de arrancar y despues cada 5 minutos mira si toca (una vez al dia), y al pasar a segundo plano pide unos
/// segundos extra al sistema para que no se corte. Va aparte de la subida de registros: no depende de que esa este activada.
@MainActor
enum BackupScheduler {
    private static var started = false

    static func start() {
        guard !started else { return }
        started = true
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            while !Task.isCancelled {
                await BackupService.shared.runIfDue()
                try? await Task.sleep(nanoseconds: 300_000_000_000)
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in runBeforeSuspending() }
        }
    }

    private static func runBeforeSuspending() {
        guard BackupSettings.hasToken, BackupSettings.isAuto else { return }
        if let last = BackupSettings.lastAt, Date().timeIntervalSince(last) < BackupSettings.interval { return }
        let box = BackupTaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "sonar-copia") {
            Task { @MainActor in box.end() }
        }
        Task.detached(priority: .utility) {
            await BackupService.shared.runIfDue()
            await MainActor.run { box.end() }
        }
    }
}

@MainActor
private final class BackupTaskBox {
    var id = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
