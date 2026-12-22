//
//  ChunkedDownload.swift
//  Trop
//
//  Baja un archivo de audio de YouTube a trozos de 1 MB, varios a la vez, como hace Trop (`fetchInPieces`). FFmpeg lee la direccion de corrido y
//  YouTube a veces la rechaza con 403 (o la suelta a la velocidad de reproduccion) aunque los trozos sueltos pasen. La usan las descargas y AutoMix.
//

import Foundation

enum ChunkedDownload {
    static let pieceBytes = 1024 * 1024

    enum Failure: Error, LocalizedError {
        /// YouTube contesto otra cosa que el trozo pedido (403, 404...).
        case rejected(status: Int, offset: Int)
        case tooBig(bytes: Int)
        case short(offset: Int)
        case timedOut

        var errorDescription: String? {
            switch self {
            case .rejected(let status, let offset): return "HTTP \(status) en el byte \(offset)"
            case .tooBig(let bytes): return "demasiado grande (\(bytes / 1_048_576) MB)"
            case .short(let offset): return "trozo incompleto en el byte \(offset)"
            case .timedOut: return "tiempo agotado"
            }
        }
    }

    /// Una lista HLS no es el audio: no se puede bajar a trozos.
    static func isPlaylist(_ url: URL) -> Bool {
        url.pathExtension == "m3u8" || url.path.contains("/manifest/") || url.host?.hasPrefix("manifest") == true
    }

    /// Escribe `url` en `file` y devuelve cuantos bytes son. Fuera del hilo principal; cancelar la tarea que espera cancela la bajada.
    /// `label` es para el registro. `maxBytes`: si el archivo es mayor no se baja. `timeout`: tope para la bajada entera.
    @discardableResult
    static func fetch(
        _ url: URL, to file: URL, label: String, piecesAtOnce: Int = 3, allowsCellular: Bool = true,
        maxBytes: Int? = nil, timeout: TimeInterval? = nil,
        onProgress: @escaping @Sendable (Double) async -> Void = { _ in }
    ) async throws -> Int {
        let task = Task.detached { () async throws -> Int in
            let started = Date()
            do {
                let total = try await limited(timeout) {
                    try await transfer(url, to: file, piecesAtOnce: piecesAtOnce, allowsCellular: allowsCellular,
                                       maxBytes: maxBytes, onProgress: onProgress)
                }
                PlaybackReport.record(String(
                    format: "%@: %.1f MB a trozos en %.1f s", label, Double(total) / 1_048_576, Date().timeIntervalSince(started)
                ))
                return total
            } catch {
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    // Un 403 cuenta como rechazo de YouTube (la mezcla sin conexion espera).
                    if let failure = error as? Failure, case .rejected(let status, _) = failure, status == 403 {
                        await PlaybackManager.shared.noteRejection()
                    }
                    PlaybackReport.record(String(
                        format: "%@: la bajada a trozos fallo a los %.1f s (%@)", label, Date().timeIntervalSince(started), error.localizedDescription
                    ))
                }
                throw error
            }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// El estado con el que YouTube contesta a una lectura seguida (como la hacen FFmpeg y mpv), sin bajar el archivo.
    static func openEndedStatus(_ url: URL) async -> Int? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.setValue("bytes=0-", forHTTPHeaderField: "Range")
        request.setValue(SonarClients.playerUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (stream, response) = try? await URLSession.shared.bytes(for: request) else { return nil }
        stream.task.cancel()
        return (response as? HTTPURLResponse)?.statusCode
    }

    private static func limited(_ seconds: TimeInterval?, _ work: @escaping @Sendable () async throws -> Int) async throws -> Int {
        guard let seconds else { return try await work() }
        return try await withThrowingTaskGroup(of: Int.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw Failure.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw Failure.timedOut }
            return first
        }
    }

    private static func transfer(
        _ url: URL, to file: URL, piecesAtOnce: Int, allowsCellular: Bool, maxBytes: Int?,
        onProgress: @escaping @Sendable (Double) async -> Void
    ) async throws -> Int {
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }

        // El primer trozo dice ademas cuanto mide el archivo.
        let first = try await piece(url, at: 0, total: nil, allowsCellular: allowsCellular)
        let total = first.total
        if let maxBytes, total > maxBytes { throw Failure.tooBig(bytes: total) }
        try handle.write(contentsOf: first.data)
        var done = first.data.count
        await onProgress(Double(done) / Double(total))

        try await withThrowingTaskGroup(of: (offset: Int, data: Data).self) { group in
            var next = done
            for _ in 0..<piecesAtOnce where next < total {
                let offset = next
                next += pieceBytes
                group.addTask {
                    let data = try await piece(url, at: offset, total: total, allowsCellular: allowsCellular).data
                    return (offset, data)
                }
            }
            while let part = try await group.next() {
                if next < total {
                    let offset = next
                    next += pieceBytes
                    group.addTask {
                        let data = try await piece(url, at: offset, total: total, allowsCellular: allowsCellular).data
                        return (offset, data)
                    }
                }
                try handle.seek(toOffset: UInt64(part.offset))
                try handle.write(contentsOf: part.data)
                done += part.data.count
                await onProgress(Double(done) / Double(total))
            }
        }
        guard done == total else { throw Failure.short(offset: done) }
        return total
    }

    /// Un trozo, con hasta tres intentos si se corta la conexion o el servidor falla. Un rechazo (403...) no se repite.
    private static func piece(_ url: URL, at offset: Int, total: Int?, allowsCellular: Bool) async throws -> (data: Data, total: Int) {
        let end = total.map { min(offset + pieceBytes, $0) } ?? offset + pieceBytes
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("bytes=\(offset)-\(end - 1)", forHTTPHeaderField: "Range")
        request.setValue(SonarClients.playerUserAgent, forHTTPHeaderField: "User-Agent")
        request.allowsCellularAccess = allowsCellular

        var attempt = 1
        while true {
            try Task.checkCancellation()
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let http = response as? HTTPURLResponse
                let status = http?.statusCode ?? 0
                // 200: no ha hecho caso del trozo y manda el archivo entero (solo vale pidiendo desde el principio).
                if status == 200, offset == 0, !data.isEmpty { return (data, data.count) }
                if status == 206,
                   let whole = http?.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int($0) }),
                   data.count == min(pieceBytes, whole - offset) {
                    return (data, whole)
                }
                if status != 206, status < 500 { throw Failure.rejected(status: status, offset: offset) }
                if attempt >= 3 {
                    throw status == 206 ? Failure.short(offset: offset) : Failure.rejected(status: status, offset: offset)
                }
            } catch let error as URLError where error.code != .cancelled && attempt < 3 {
                // Se reintenta.
            }
            try await Task.sleep(for: .seconds(attempt))
            attempt += 1
        }
    }
}
