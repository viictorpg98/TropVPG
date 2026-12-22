//
//  HLSDownload.swift
//  Trop
//
//  Junta el audio de una lista HLS de YouTube en un archivo .m4a (FFmpeg copia los trozos sin recodificar). Es el respaldo de las mezclas y de
//  las descargas cuando la direccion normal da 403 o no la hay (informe 300: el HLS era lo unico que sonaba).
//

import AVFoundation
import Foundation
import ffmpegkit

enum HLSDownload {
    static func arguments(_ url: URL, to file: URL) -> [String] {
        var arguments = ["-y", "-rw_timeout", "30000000"]
        if let caPath = Bundle.main.path(forResource: "cacert", ofType: "pem") { arguments += ["-cafile", caPath] }
        // Los trozos de YouTube no tienen una extension corriente: sin `allowed_extensions`, FFmpeg puede negarse a leerlos.
        arguments += [
            "-user_agent", SonarClients.playerUserAgent, "-allowed_extensions", "ALL",
            "-i", url.absoluteString, "-vn", "-c", "copy", file.path
        ]
        return arguments
    }

    /// FFmpeg puede saltarse trozos que fallan y dar el archivo por bueno: se comprueba que dura lo que la cancion.
    static func isComplete(_ file: URL, expected: TimeInterval) async -> Bool {
        guard expected > 0 else { return true }
        let seconds = (try? await AVURLAsset(url: file).load(.duration))?.seconds ?? 0
        if seconds >= expected - max(4, expected * 0.02) { return true }
        PlaybackReport.record(String(format: "hls: archivo incompleto (%.0f de %.0f s), se descarta", seconds, expected))
        return false
    }

    /// Para AutoMix (las descargas usan su propio FFmpeg, con progreso y cancelacion). `true` si FFmpeg termino bien.
    static func run(_ url: URL, to file: URL, label: String, timeout: TimeInterval) async -> Bool {
        let command = Self.arguments(url, to: file)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let done = DispatchSemaphore(value: 0)
                let session = FFmpegKit.execute(
                    withArgumentsAsync: command,
                    withCompleteCallback: { _ in done.signal() },
                    withLogCallback: nil,
                    withStatisticsCallback: nil
                )
                if done.wait(timeout: .now() + timeout) == .timedOut {
                    session?.cancel()
                    _ = done.wait(timeout: .now() + 10)
                    PlaybackReport.record("\(label): el HLS no termino en \(Int(timeout)) s")
                    continuation.resume(returning: false)
                    return
                }
                let success = ReturnCode.isSuccess(session?.getReturnCode())
                if !success { noteFailure(session?.getOutput() ?? "", label: label) }
                continuation.resume(returning: success)
            }
        }
    }

    /// Apunta lo ultimo que dijo FFmpeg y, si fue un 403, el rechazo.
    static func noteFailure(_ output: String, label: String) {
        if output.contains("403 Forbidden") {
            Task { await PlaybackManager.shared.noteRejection() }
        }
        let tail = output.split(separator: "\n").suffix(3).joined(separator: " | ")
        PlaybackReport.record("\(label): FFmpeg fallo (\(String(tail.prefix(240))))")
    }
}
