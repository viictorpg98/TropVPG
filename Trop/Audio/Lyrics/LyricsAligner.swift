//
//  LyricsAligner.swift
//  Trop
//
//  Calcula en el telefono cuando se canta cada palabra: el reconocimiento de voz de Apple (SpeechTranscriber, iOS 26) escucha la cancion
//  entera y sus palabras se casan con las de la letra. No pide permisos ni manda el audio fuera; el modelo de cada idioma lo baja iOS.
//  Adaptado de BitChord (github.com/bagumamartin/BitChord, GPL-3.0): LyricsAudioAligner.
//

import AVFoundation
import CoreMedia
import Foundation
import NaturalLanguage
import Speech

@MainActor
enum LyricsAligner {
    enum Outcome {
        case aligned([LyricLine])
        /// Se escucho y no salio nada util: no se repite.
        case nothing
        /// Ahora no se puede (sin audio o sin modelo): se volvera a intentar.
        case unavailable
    }

    static func align(
        videoId: String, lines: [LyricLine], provider: String?, partial: @escaping @MainActor ([LyricLine]) -> Void
    ) async -> Outcome {
        let started = Date()
        // La letra sin las lineas en blanco: las que hay que colocar.
        let sung = lines.filter { !$0.isInstrumentalMarker }
        guard sung.count >= 3 else { return .nothing }

        var locales: [Locale] = []
        for language in languages(of: sung) {
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)),
               !locales.contains(locale) {
                locales.append(locale)
            }
        }
        guard !locales.isEmpty else {
            DiagLog.event("letra", "alineado \(videoId): el telefono no reconoce el idioma de la letra")
            return .nothing
        }

        // El audio: la descarga o la copia que ya usa AutoMix (si no la hay, se baja como para una mezcla).
        guard let source = await AutoMixSource.source(for: videoId), source.url.isFileURL else {
            DiagLog.event("letra", "alineado \(videoId): sin copia de la cancion")
            return .unavailable
        }
        guard !Task.isCancelled else { return .unavailable }

        let wasSynced = lines.contains { $0.startTime != nil }
        // El modelo de cada idioma es una descarga de iOS: con datos moviles solo si AutoMix tambien los usa.
        let mayDownload = DownloadManager.shared.isOnWiFiNow || SettingsStore.shared.autoMixUsesMobileData
        var heard: [HeardWord] = []
        var latest: [LyricLine]?
        var ran = false
        var fromScratch = false
        var passes = ""
        for locale in locales {
            guard !Task.isCancelled else { return .unavailable }
            guard let words = await transcribe(source.url, locale: locale, lyrics: sung, mayDownload: mayDownload) else { continue }
            ran = true
            heard.append(contentsOf: words)
            let snapshot = heard
            let (aligned, retimed, detail) = await Task.detached(priority: .utility) {
                LyricsAlignmentMatcher.alignRetiming(lines, heard: snapshot)
            }.value
            passes = detail
            // Sin tiempos de partida solo vale si se ha colocado casi todo.
            let placed = aligned.filter { !$0.words.isEmpty && !$0.isInstrumentalMarker }.count
            let anchored = wasSynced && !retimed
            let enough = anchored ? placed > 0 : Double(placed) >= Double(sung.count) * 0.6
            if enough {
                let ready = anchored ? aligned : LyricsAlignmentMatcher.fillMissingStarts(aligned)
                latest = ready
                fromScratch = retimed
                partial(ready)
            }
        }
        guard !Task.isCancelled else { return .unavailable }
        guard ran else { return .unavailable }
        let timed = latest?.filter { !$0.words.isEmpty }.count ?? 0
        DiagLog.event("letra", "alineado \(videoId) en el telefono: \(timed) de \(sung.count) lineas, \(heard.count) palabras oidas, \(Int(Date().timeIntervalSince(started))) s\(fromScratch ? " (desde cero: los tiempos que traia no encajaban)" : ""); letra de \(provider ?? "?"); colocadas: \(passes)")
        if let latest, timed > 0 { return .aligned(latest) }
        return .nothing
    }

    /// Los idiomas de la letra, el que mas se canta primero (una cancion puede mezclar dos).
    private static func languages(of lines: [LyricLine]) -> [String] {
        let texts = lines.map(\.text)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(texts.prefix(200).joined(separator: "\n"))
        let dominant = recognizer.dominantLanguage
        var counts: [NLLanguage: Int] = [:]
        for text in texts {
            recognizer.reset()
            recognizer.processString(text)
            guard let best = recognizer.languageHypotheses(withMaximum: 1).first,
                  best.value >= 0.75 || (best.value >= 0.5 && text.count >= 24) else { continue }
            counts[best.key, default: 0] += 1
        }
        let floor = max(3, texts.count / 10)
        var ordered: [NLLanguage] = dominant.map { [$0] } ?? []
        for (language, count) in counts.sorted(by: { $0.value > $1.value }) where count >= floor && !ordered.contains(language) {
            ordered.append(language)
        }
        return ordered.prefix(2).map(\.rawValue)
    }

    /// Todo lo que se oye en la cancion con un idioma; `nil` si no se puede con el. Fuera del hilo principal: prepara varios MB de audio.
    @concurrent nonisolated private static func transcribe(
        _ url: URL, locale: Locale, lyrics: [LyricLine], mayDownload: Bool
    ) async -> [HeardWord]? {
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange, .transcriptionConfidence]
        )
        do {
            if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                guard mayDownload else {
                    DiagLog.event("letra", "alineado: falta el modelo de voz \(locale.identifier) y no hay Wi-Fi")
                    return nil
                }
                try await installation.downloadAndInstall()
            }
        } catch {
            DiagLog.event("letra", "alineado: modelo de voz \(locale.identifier) no disponible (\(error.localizedDescription))")
            return nil
        }
        guard !Task.isCancelled,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return nil }

        // La cancion entera de una vez, ya a la frecuencia del reconocimiento.
        let rate = Int(format.sampleRate)
        let decoded = await Task.detached(priority: .utility) {
            TrackAnalysisStore.decodePCM(url, isLocal: true, start: 0, length: nil, timeout: 90, rate: rate)
        }.value
        guard let samples = decoded, samples.count > rate else { return nil }

        let context = AnalysisContext()
        let vocabulary = Set(lyrics.flatMap { $0.text.split(whereSeparator: \.isWhitespace) }
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { $0.count >= 4 })
        context.contextualStrings[.general] = Array(vocabulary.prefix(200))
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try? await analyzer.setContext(context)

        let consumer = Task { () async throws -> [HeardWord] in
            var words: [HeardWord] = []
            for try await result in transcriber.results {
                for run in result.text.runs {
                    guard let range = run.audioTimeRange else { continue }
                    let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let start = CMTimeGetSeconds(range.start)
                    let end = CMTimeGetSeconds(range.end)
                    guard start.isFinite, end.isFinite, end > start else { continue }
                    words.append(HeardWord(text: text, start: start, end: end, confidence: run.transcriptionConfidence ?? 0.5))
                }
            }
            return words
        }
        // `start` devuelve en cuanto el reconocimiento ha cogido el audio y sigue por su cuenta.
        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            DiagLog.event("letra", "alineado: el reconocimiento no arranca (\(error.localizedDescription))")
            consumer.cancel()
            return nil
        }
        defer { input.finish() }

        let chunk = rate * 8
        var position = 0
        while position < samples.count, !Task.isCancelled {
            let end = min(samples.count, position + chunk)
            guard let chunked = makeBuffer(samples[position..<end], rate: format.sampleRate, format: format) else { break }
            input.yield(AnalyzerInput(
                buffer: chunked,
                bufferStartTime: CMTime(seconds: Double(position) / format.sampleRate, preferredTimescale: 48_000)
            ))
            position = end
        }
        if Task.isCancelled {
            await analyzer.cancelAndFinishNow()
            consumer.cancel()
            return nil
        }
        input.finish()
        // Si se cambia de cancion mientras transcribe, se corta.
        let finished: Bool = await withTaskCancellationHandler {
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                return true
            } catch {
                DiagLog.event("letra", "alineado: el reconocimiento termino antes de tiempo (\(error.localizedDescription))")
                return false
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
        guard finished, !Task.isCancelled else {
            consumer.cancel()
            return nil
        }
        // Sin una sola palabra oida no se da por probado: se volvera a intentar.
        let heard = try? await consumer.value
        return heard?.isEmpty == false ? heard : nil
    }

    /// Un trozo del audio en el formato que pide el reconocimiento.
    nonisolated private static func makeBuffer(_ samples: ArraySlice<Int16>, rate: Double, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let source = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = source.floatChannelData?[0] else { return nil }
        source.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() {
            channel[index] = Float(sample) / 32_768
        }
        if sourceFormat == format { return source }
        guard let converter = AVAudioConverter(from: sourceFormat, to: format) else { return nil }
        let capacity = AVAudioFrameCount((Double(source.frameLength) * format.sampleRate / rate).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return source
        }
        guard status != .error, error == nil else { return nil }
        return output
    }
}
