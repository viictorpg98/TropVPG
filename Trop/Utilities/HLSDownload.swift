//
//  HLSDownload.swift
//  Trop
//
//  El audio de una lista HLS de YouTube en un archivo .m4a: respaldo de las mezclas, las ondas y las descargas cuando la direccion normal da
//  403 o no la hay (informe 300: el HLS era lo unico que sonaba). Los trozos los baja la app: el lector HLS de FFmpeg fallaba siempre con
//  "Invalid data" sin decir por que (registros del 2026-12-23). FFmpeg solo los junta, ya en el telefono.
//

import AVFoundation
import Foundation
import ffmpegkit

enum HLSDownload {
    enum Failure: Error, LocalizedError {
        case list(String)
        case piece(index: Int, total: Int, status: Int)
        case join
        case timedOut

        var errorDescription: String? {
            switch self {
            case .list(let why): return "la lista no sirve: \(why)"
            case .piece(let index, let total, let status): return "el trozo \(index + 1) de \(total) contesto \(status)"
            case .join: return "no se pudieron unir los trozos"
            case .timedOut: return "tiempo agotado"
            }
        }
    }

    private static let piecesAtOnce = 4

    /// Deja en `file` (un .m4a) el audio de la lista `url` y devuelve cuantos bytes se bajaron. Fuera del hilo principal; cancelar la
    /// tarea que espera cancela la bajada. `label` es para el registro. `timeout`: tope para la bajada entera.
    @discardableResult
    static func fetch(
        _ url: URL, to file: URL, label: String, allowsCellular: Bool, timeout: TimeInterval? = nil,
        onProgress: @escaping @Sendable (Double) async -> Void = { _ in }
    ) async throws -> Int {
        let task = Task.detached { () async throws -> Int in
            try await transfer(
                url, to: file, label: label, allowsCellular: allowsCellular,
                deadline: timeout.map { Date().addingTimeInterval($0) }, onProgress: onProgress
            )
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func transfer(
        _ url: URL, to file: URL, label: String, allowsCellular: Bool, deadline: Date?,
        onProgress: @escaping @Sendable (Double) async -> Void
    ) async throws -> Int {
        let (status, listData) = try await request(url, allowsCellular: allowsCellular)
        guard status == 200, let text = String(data: listData, encoding: .utf8) else {
            await noteRejection(status)
            throw Failure.list("contesto \(status)")
        }
        let (initial, pieces) = try parse(text, base: url)
        let total = pieces.count

        let joined = FileManager.default.temporaryDirectory.appendingPathComponent("hls-\(UUID().uuidString)")
        // La extension le dice a FFmpeg que ha quedado; se pone al final, cuando se sabe.
        var source = joined
        defer {
            try? FileManager.default.removeItem(at: joined)
            try? FileManager.default.removeItem(at: source)
        }
        FileManager.default.createFile(atPath: joined.path, contents: nil)
        let handle = try FileHandle(forWritingTo: joined)
        defer { try? handle.close() }

        var bytes = 0
        var first: UInt8?
        if let initial {
            let data = try await pieceData(initial, index: 0, total: total, allowsCellular: allowsCellular)
            try handle.write(contentsOf: data)
            bytes += data.count
        }

        // Varios a la vez, pero se escriben en orden.
        var ready: [Int: Data] = [:]
        var written = 0
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            var next = 0
            while next < min(piecesAtOnce, total) {
                let index = next
                let address = pieces[index]
                group.addTask {
                    let data = try await pieceData(address, index: index, total: total, allowsCellular: allowsCellular)
                    return (index, data)
                }
                next += 1
            }
            while let done = try await group.next() {
                ready[done.0] = done.1
                while let piece = ready.removeValue(forKey: written) {
                    let audio = withoutID3(piece)
                    if first == nil { first = audio.first }
                    try handle.write(contentsOf: audio)
                    bytes += audio.count
                    written += 1
                }
                if written < total, let deadline, Date() > deadline { throw Failure.timedOut }
                await onProgress(Double(written) / Double(total))
                if next < total {
                    let following = next
                    let address = pieces[following]
                    group.addTask {
                        let data = try await pieceData(address, index: following, total: total, allowsCellular: allowsCellular)
                        return (following, data)
                    }
                    next += 1
                }
            }
        }
        try handle.close()

        // MP4 a trozos, MPEG-TS o AAC suelto.
        let kind = initial != nil ? "mp4" : (first == 0x47 ? "ts" : "aac")
        source = joined.appendingPathExtension(kind)
        try FileManager.default.moveItem(at: joined, to: source)
        try? FileManager.default.removeItem(at: file)
        guard await join(source, to: file, label: label) else { throw Failure.join }
        PlaybackReport.record("\(label): \(total) trozos HLS (\(kind)) unidos")
        return bytes
    }

    /// El trozo de arranque (si lo hay) y los trozos de una lista de audio.
    private static func parse(_ text: String, base: URL) throws -> (initial: URL?, pieces: [URL]) {
        var initial: URL?
        var pieces: [URL] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-STREAM-INF") { throw Failure.list("es una lista de listas") }
            if line.hasPrefix("#EXT-X-KEY"), !line.contains("METHOD=NONE") { throw Failure.list("va cifrada") }
            if line.hasPrefix("#EXT-X-BYTERANGE") { throw Failure.list("trozos por rangos") }
            if line.hasPrefix("#EXT-X-MAP:"), let start = line.range(of: "URI=\"") {
                let uri = line[start.upperBound...].prefix { $0 != "\"" }
                initial = URL(string: String(uri), relativeTo: base)?.absoluteURL
            }
            if line.hasPrefix("#") { continue }
            if let address = URL(string: line, relativeTo: base)?.absoluteURL { pieces.append(address) }
        }
        guard !pieces.isEmpty else { throw Failure.list("sin trozos") }
        return (initial, pieces)
    }

    private static func request(_ url: URL, allowsCellular: Bool) async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(SonarClients.playerUserAgent, forHTTPHeaderField: "User-Agent")
        request.allowsCellularAccess = allowsCellular
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    /// Un trozo, con un segundo intento si falla la red (un 403 no se repite).
    private static func pieceData(_ url: URL, index: Int, total: Int, allowsCellular: Bool) async throws -> Data {
        var attempt = 0
        while true {
            do {
                let (status, data) = try await request(url, allowsCellular: allowsCellular)
                if (200...299).contains(status), !data.isEmpty { return data }
                if status == 403 || attempt > 0 {
                    await noteRejection(status)
                    throw Failure.piece(index: index, total: total, status: status)
                }
            } catch let error as URLError where attempt == 0 && error.code != .cancelled {
                // Se prueba otra vez.
            }
            attempt += 1
        }
    }

    private static func noteRejection(_ status: Int) async {
        if status == 403 { await PlaybackManager.shared.noteRejection() }
    }

    /// El audio AAC suelto trae una etiqueta ID3 delante de cada trozo: en medio del archivo sobra.
    private static func withoutID3(_ data: Data) -> Data {
        let head = [UInt8](data.prefix(10))
        guard head.count == 10, head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 else { return data }
        let size = (Int(head[6] & 0x7F) << 21) | (Int(head[7] & 0x7F) << 14) | (Int(head[8] & 0x7F) << 7) | Int(head[9] & 0x7F)
        let length = 10 + size + (head[5] & 0x10 != 0 ? 10 : 0)
        guard length < data.count else { return data }
        return withoutID3(Data(data.dropFirst(length)))
    }

    /// FFmpeg puede saltarse trozos que fallan y dar el archivo por bueno: se comprueba que dura lo que la cancion.
    static func isComplete(_ file: URL, expected: TimeInterval) async -> Bool {
        guard expected > 0 else { return true }
        let seconds = (try? await AVURLAsset(url: file).load(.duration))?.seconds ?? 0
        if seconds >= expected - max(4, expected * 0.02) { return true }
        PlaybackReport.record(String(format: "hls: archivo incompleto (%.0f de %.0f s), se descarta", seconds, expected))
        return false
    }

    /// Copia el audio a un .m4a sin recodificar. `true` si FFmpeg termino bien.
    private static func join(_ source: URL, to file: URL, label: String) async -> Bool {
        let command = ["-y", "-v", "error", "-i", source.path, "-vn", "-c", "copy", file.path]
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let done = DispatchSemaphore(value: 0)
                let session = FFmpegKit.execute(
                    withArgumentsAsync: command,
                    withCompleteCallback: { _ in done.signal() },
                    withLogCallback: nil,
                    withStatisticsCallback: nil
                )
                if done.wait(timeout: .now() + 60) == .timedOut {
                    session?.cancel()
                    _ = done.wait(timeout: .now() + 10)
                    PlaybackReport.record("\(label): unir los trozos no termino en 60 s")
                    continuation.resume(returning: false)
                    return
                }
                let success = ReturnCode.isSuccess(session?.getReturnCode())
                if !success { noteFailure(session?.getOutput() ?? "", label: label) }
                continuation.resume(returning: success)
            }
        }
    }

    /// Apunta lo ultimo que dijo FFmpeg (y las lineas que explican un rechazo) y, si fue un 403, el rechazo.
    static func noteFailure(_ output: String, label: String) {
        if output.contains("403 Forbidden") {
            Task { await PlaybackManager.shared.noteRejection() }
        }
        let lines = output.split(separator: "\n")
        let reasons = lines.dropLast(3).filter { $0.contains("403 Forbidden") || $0.contains("Failed to open segment") }
        let said = (reasons.prefix(2) + lines.suffix(3)).joined(separator: " | ")
        PlaybackReport.record("\(label): FFmpeg fallo (\(String(said.prefix(320))))")
    }
}
