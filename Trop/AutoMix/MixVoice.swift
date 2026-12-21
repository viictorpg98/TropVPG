//
//  MixVoice.swift
//  Trop
//

import AVFoundation
import Foundation
import ffmpegkit

/// Prepara el audio de una mezcla de AutoMix como UN solo archivo.
///
/// Se decodifican los dos tramos con FFmpeg (el mismo decodificador y la misma linea de tiempo que usa mpv, asi que
/// el punto de corte de la saliente y el de entrada de la entrante coinciden al muestreo con lo que suena en mpv), se
/// estiran en tempo si hace falta, se les aplican los filtros, el intercambio de graves y los volumenes, y se suman.
/// mpv reproduce ese archivo entre la saliente y la entrante sin pausa y con un unico reloj, asi que no hay doblados
/// ni ecos.
enum MixRenderer {
    /// Archivo de la mezcla y, de la entrante, donde acaba la parte mezclada y los segundos que se dejan despues.
    struct Output {
        let url: URL
        /// Segundo de la entrante (en su cancion) donde acaba la parte mezclada.
        let mixEndsAt: TimeInterval
        /// Segundos de la entrante tal cual que van detras de la mezcla, hasta el punto de empalme con su archivo.
        let extra: TimeInterval
    }

    /// Lo mas que se guarda de la entrante detras de la mezcla (en segundos): 8 minutos.
    nonisolated static let maxRestSeconds = 480.0

    /// - Saliente: desde `outgoingStart`, durante `duration` s, un paso bajo que se cierra de 20 kHz a 200 Hz, con el
    ///   volumen bajando por coseno y los graves intactos hasta el intercambio. Si hace falta, estirada hasta
    ///   `outgoingRatio` veces su velocidad.
    /// - Entrante: desde `incomingStart`, durante `duration` s, un paso alto que se abre de 2 kHz a 20 Hz, con el
    ///   volumen subiendo por seno, los graves entrando en el intercambio y el volumen igualado al de la saliente.
    ///   Si hace falta, empieza a `incomingRatio` veces su velocidad y vuelve a la normal al final.
    /// `plainFade`: un fundido simple (la saliente baja por coseno y la entrante sube por seno, sin filtros ni intercambio de graves) en
    /// vez de la mezcla con filtros.
    /// `isPreview`: es para escuchar en el editor (no se apunta en el informe como una mezcla de verdad).
    /// `effectKind` (0 nada, 1 eco, 2 reverb) y `loopBars` (compases de la saliente que se repiten, de `beatSeconds` s por pulso) solo se usan con
    /// `curveTables`.
    /// `curveTables`: las siete curvas del editor ya muestreadas (volumen, graves y filtro de la saliente y de la entrante, y el efecto; ver `MixCurves`). Con ellas
    /// la mezcla se hace por ese camino; sin ellas (`nil`), exactamente como siempre.
    /// `tailStream`: la entrante es larga (no cabe entera en el archivo de la mezcla): el archivo lleva solo unos segundos de ella
    /// detras de la mezcla (`Output.extra`) y mpv sigue luego con su direccion de internet desde ahi.
    nonisolated static func render(
        outgoingURL: URL, outgoingStart: TimeInterval,
        incomingURL: URL, incomingStart: TimeInterval,
        duration: TimeInterval, outgoingRatio: Double, incomingRatio: Double,
        tailStream: Bool = false, plainFade: Bool = false, curveTables: [[Double]]? = nil,
        effectKind: Int = 0, loopBars: Int = 0, beatSeconds: Double = 0.5, isPreview: Bool = false
    ) -> Output? {
        // Misma frecuencia de muestreo que la saliente, para que mpv no tenga que cambiar de formato al encadenar.
        let rate = sampleRate(of: outgoingURL)
        let frames = Int((duration * rate).rounded())
        guard frames > 0 else { return nil }

        let stretchOut = abs(outgoingRatio - 1) > 0.003
        let stretchIn = abs(incomingRatio - 1) > 0.003

        // Segundos de cada cancion que recorre la mezcla (con los cambios de velocidad).
        let advanceOut = AutoMixMath.outgoingAdvance(ratio: outgoingRatio, duration: duration)
        let advanceIn = AutoMixMath.incomingAdvance(startRatio: incomingRatio, duration: duration)

        // Un colchon antes y despues de cada tramo para que el estirado pueda tomar muestras de alrededor.
        let paddingFrames = TimeStretch.grain + TimeStretch.tolerance
        let outPad = min(paddingFrames, Int(max(outgoingStart, 0) * rate))
        let inPad = min(paddingFrames, Int(max(incomingStart, 0) * rate))
        let margin = Double(TimeStretch.grain + 2 * TimeStretch.tolerance) / rate

        // Las dos canciones se leen A LA VEZ: en las largas en streaming cada lectura tarda ~9 s en empezar y, una tras otra,
        // sumaban 18 s.
        let outStart = outgoingStart - Double(outPad) / rate
        let outSeconds = Double(outPad) / rate + advanceOut + margin
        let inStart = incomingStart - Double(inPad) / rate
        let inSeconds = Double(inPad) / rate + advanceIn + margin + 0.2
        // Con una entrante larga solo se guardan unos segundos detras de la mezcla (leer 8 minutos de una cancion de 22 era lo que
        // dejaba la preparacion colgada, y al final fallaba por ser demasiado larga).
        let tailSeconds = 15.0
        // Si la entrante no se estira, donde acaba la mezcla se sabe de antemano y su cola se lee a la vez que lo demas.
        let preReadsTail = tailStream && !stretchIn
        let predictedEnd = incomingStart + Double(frames) / rate
        let reads = ReadBox()
        DispatchQueue.concurrentPerform(iterations: preReadsTail ? 3 : 2) { which in
            switch which {
            case 0:
                reads.setOutgoing(decode(url: outgoingURL, start: outStart, seconds: outSeconds, rate: rate, label: "saliente"))
            case 1:
                reads.setIncoming(decode(url: incomingURL, start: inStart, seconds: inSeconds, rate: rate, label: "entrante"))
            default:
                reads.setRest(decodeToFile(
                    url: incomingURL, start: predictedEnd, seconds: tailSeconds, rate: rate,
                    wholeOnly: false, label: "resto de la entrante"
                ))
            }
        }
        defer { if let pre = reads.rest { try? FileManager.default.removeItem(at: pre.url) } }
        guard let outputSource = reads.outgoing, let incomingSource = reads.incoming else { return nil }

        // Saliente en el tiempo de la mezcla.
        var outgoing: [[Float]]
        if stretchOut {
            outgoing = TimeStretch.render(input: outputSource, start: outPad, frames: frames) {
                AutoMixMath.outgoingRate(ratio: outgoingRatio, progress: $0)
            }.output
        } else {
            outgoing = slice(outputSource, from: outPad, count: frames)
        }
        // Looping: se repite un trozo del principio de la saliente durante toda la mezcla. Solo si la saliente no cambia de tempo (con el
        // estirado los compases no miden lo mismo a lo largo de la mezcla y la vuelta no casaria).
        if curveTables != nil, loopBars > 0, !stretchOut {
            applyLoop(&outgoing, loopFrames: Int(Double(loopBars * 4) * beatSeconds * rate), rate: rate)
        }

        // Entrante en el tiempo de la mezcla, y donde de su cancion acaba la parte mezclada.
        let incoming: [[Float]]
        var tailStart: Int
        var mixEndsAt: TimeInterval
        if stretchIn {
            let stretched = TimeStretch.render(input: incomingSource, start: inPad, frames: frames) {
                AutoMixMath.incomingRate(startRatio: incomingRatio, progress: $0)
            }
            incoming = stretched.output
            tailStart = Int(stretched.endPosition.rounded())
            mixEndsAt = incomingStart + (stretched.endPosition - Double(inPad)) / rate
        } else {
            incoming = slice(incomingSource, from: inPad, count: frames)
            tailStart = inPad + frames
            mixEndsAt = incomingStart + Double(frames) / rate
        }

        // Volumen: la entrante empieza al nivel de la saliente y vuelve al suyo (sin pasarse de +-4 dB).
        let window = Int(min(duration, 8) * rate)
        let outLoudness = loudness(outgoing, count: window)
        let inLoudness = loudness(incoming, count: window)
        var match = 1.0
        if outLoudness > 0, inLoudness > 0 { match = min(max(outLoudness / inLoudness, 0.63), 1.6) }

        var mixed = [[Float]](repeating: [Float](repeating: 0, count: frames), count: 2)
        for channel in 0..<2 {
            var lowpass = Biquad()   // paso bajo que se cierra (agudos de la saliente)
            var highpass = Biquad()  // paso alto que se abre (la entrante llega sin cuerpo)
            var outSplit = Biquad()  // separa los graves de la saliente
            var inSplit = Biquad()   // separa los graves de la entrante
            outSplit.setLowPass(cutoff: bassCrossover, rate: rate)
            inSplit.setLowPass(cutoff: bassCrossover, rate: rate)
            // Pre-rodaje: los filtros arrancaban en cero justo en el primer instante de la mezcla, con la cancion ya sonando, y
            // eso es un escalon (un "pop" seco al empezar). Se les pasa antes el trozo de la saliente anterior al corte (el
            // colchon de `outPad`) para que empiecen ya en marcha.
            let startFilter = ((curveTables?.count ?? 0) >= 6 ? lookup(curveTables![4], 0) : sweepCurve(0))
            lowpass.setLowPass(cutoff: exponential(20_000, 200, startFilter), rate: rate)
            for k in 0..<min(outPad, outputSource[channel].count) {
                let warmed = lowpass.process(Double(outputSource[channel][k]))
                _ = outSplit.process(warmed)
            }
            var echo = EchoLine(delaySamples: Int(beatSeconds * 0.75 * rate))
            var reverb = ReverbLine(rate: rate)
            for i in 0..<frames {
                let progress = Double(i) / Double(frames)
                if let t = curveTables, t.count >= 6 {
                    // Mezcla con las curvas del editor: volumen de toda la cancion x (graves x su ganancia + el resto).
                    if i % 64 == 0 {
                        lowpass.setLowPass(cutoff: exponential(20_000, 200, lookup(t[4], progress)), rate: rate)
                        highpass.setHighPass(cutoff: exponential(20, 2_000, lookup(t[5], progress)), rate: rate)
                    }
                    let outVolume = lookup(t[0], progress)
                    let inVolume = lookup(t[1], progress)
                    let outBassGain = lookup(t[2], progress)
                    let inBassGain = lookup(t[3], progress)
                    let filteredOut = lowpass.process(Double(outgoing[channel][i]))
                    let outBassPart = outSplit.process(filteredOut)
                    let outRestPart = filteredOut - outBassPart
                    let dry = (outBassPart * outBassGain + outRestPart) * outVolume
                    // Efecto sobre la saliente (eco o reverb), alimentado con lo que se oye de ella (ya con su volumen): repite lo audible y sigue
                    // sonando aunque el volumen baje, y se apaga solo en el ultimo ~18 % de la
                    // mezcla para no dejar una cola que se corte de golpe cuando entra la entrante.
                    var wet = 0.0
                    if effectKind == 1 {
                        wet = echo.process(dry) * 0.9
                    } else if effectKind == 2 {
                        wet = reverb.process(dry) * 0.25
                    }
                    let effectAmount = t.count >= 7 ? lookup(t[6], progress) : 0
                    let effectFade = min(1, (1 - progress) / 0.18)
                    let outSample = dry + wet * effectAmount * effectFade
                    let x = Double(incoming[channel][i])
                    let inBassPart = inSplit.process(x)
                    let inRestPart = highpass.process(x - inBassPart)
                    let level = pow(match, 1 - progress)
                    let inSample = (inBassPart * inBassGain + inRestPart) * inVolume * level
                    mixed[channel][i] = Float(max(-1, min(1, outSample + inSample)))
                    continue
                }
                if plainFade {
                    let level = pow(match, 1 - progress)
                    let outSample = Double(outgoing[channel][i]) * cos(progress * Double.pi / 2)
                    let inSample = Double(incoming[channel][i]) * sin(progress * Double.pi / 2) * level
                    mixed[channel][i] = Float(max(-1, min(1, outSample + inSample)))
                    continue
                }
                if i % 64 == 0 {
                    let sweep = sweepCurve(progress)
                    lowpass.setLowPass(cutoff: exponential(20_000, 200, sweep), rate: rate)
                    highpass.setHighPass(cutoff: exponential(2_000, 20, sweep), rate: rate)
                }
                let swap = bassSwap(progress)

                // Saliente: los graves se mantienen enteros hasta el intercambio y se van de golpe; el resto baja con
                // el coseno durante toda la mezcla. Asi los graves nunca faltan ni suenan dos a la vez.
                let filteredOut = lowpass.process(Double(outgoing[channel][i]))
                let outBass = outSplit.process(filteredOut)
                let outRest = filteredOut - outBass
                let outSample = outBass * cos(swap * Double.pi / 2) + outRest * cos(progress * Double.pi / 2)

                // Entrante: los graves entran de golpe en el intercambio; el resto sube con el seno.
                let x = Double(incoming[channel][i])
                let inBass = inSplit.process(x)
                let inRest = highpass.process(x - inBass)
                let level = pow(match, 1 - progress)
                let inSample = (inBass * sin(swap * Double.pi / 2) + inRest * sin(progress * Double.pi / 2)) * level

                mixed[channel][i] = Float(max(-1, min(1, outSample + inSample)))
            }
        }

        // Para el informe: el salto entre la ultima muestra de la saliente antes del corte y la primera de la mezcla, frente a lo
        // que cambia de una muestra a otra de forma natural (si el salto es mucho mayor, se oye un "pop" en el empalme).
        if !isPreview, outPad >= 8, outPad < outputSource[0].count {
            let before = outputSource[0][outPad - 1]
            let natural = abs(outputSource[0][outPad] - before)
            var typical: Float = 0
            for k in (outPad - 8)..<(outPad - 1) { typical += abs(outputSource[0][k + 1] - outputSource[0][k]) }
            typical /= 7
            PlaybackReport.record(String(
                format: "mezcla: empalme con la saliente: salto %.4f (natural %.4f, habitual %.4f)",
                abs(mixed[0][0] - before), natural, typical
            ))
        }

        // Empalme suave entre lo mezclado y lo que sigue (la mezcla ya acaba casi igual que la cancion).
        guard tailStart <= incomingSource[0].count else { return nil }
        let blend = min(Int(0.003 * rate), frames, tailStart)
        if blend > 0 {
            for channel in 0..<2 {
                for i in 0..<blend {
                    let t = Float(i) / Float(blend)
                    let raw = incomingSource[channel][tailStart - blend + i]
                    let index = frames - blend + i
                    mixed[channel][index] = mixed[channel][index] * (1 - t) + raw * t
                }
            }
        }
        // Detras de la mezcla va el resto de la entrante tal cual, hasta el final de su cancion, en el MISMO archivo: asi mpv no
        // tiene que cambiar de archivo al acabar la mezcla (ese cambio era lo que dejaba el microcorte). Si la cancion es
        // demasiado larga para guardarla entera, no se mezcla.
        let rest: (url: URL, seconds: Double)
        if preReadsTail {
            guard let pre = reads.rest else { return nil }
            rest = pre
        } else {
            guard let read = decodeToFile(
                url: incomingURL, start: mixEndsAt, seconds: tailStream ? tailSeconds : maxRestSeconds, rate: rate,
                wholeOnly: !tailStream, label: "resto de la entrante"
            ) else { return nil }
            rest = read
        }
        defer { try? FileManager.default.removeItem(at: rest.url) }
        guard let url = write(mixed, followedBy: rest.url, rate: rate) else { return nil }
        // Si la cancion acaba antes de esos segundos, el archivo ya la lleva entera y no hace falta seguir con internet.
        let extra = (tailStream && rest.seconds >= tailSeconds - 1) ? rest.seconds : 0
        return Output(url: url, mixEndsAt: mixEndsAt, extra: extra)
    }

    /// La mezcla para escucharla en el editor: unos segundos de la saliente tal cual (`leadSeconds`, o los que haya), la mezcla y unos segundos de la
    /// entrante despues. Devuelve el archivo (el que llama lo borra al acabar).
    nonisolated static func renderPreview(
        outgoingURL: URL, outgoingStart: TimeInterval, incomingURL: URL, incomingStart: TimeInterval,
        duration: TimeInterval, outgoingRatio: Double, incomingRatio: Double, plainFade: Bool,
        curveTables: [[Double]]?, effectKind: Int, loopBars: Int, beatSeconds: Double, leadSeconds: TimeInterval
    ) -> URL? {
        // Siempre con `tailStream`: solo unos segundos de la entrante detras de la mezcla (no la cancion entera).
        guard let mix = render(
            outgoingURL: outgoingURL, outgoingStart: outgoingStart, incomingURL: incomingURL, incomingStart: incomingStart,
            duration: duration, outgoingRatio: outgoingRatio, incomingRatio: incomingRatio, tailStream: true,
            plainFade: plainFade, curveTables: curveTables, effectKind: effectKind, loopBars: loopBars,
            beatSeconds: beatSeconds, isPreview: true
        ) else { return nil }
        let lead = min(leadSeconds, max(outgoingStart, 0))
        // Mismo muestreo que uso la mezcla, o el archivo final sonaria a otra velocidad.
        let rate = sampleRate(of: outgoingURL)
        if lead > 0.5,
           let leadIn = decode(url: outgoingURL, start: outgoingStart - lead, seconds: lead, rate: rate, label: "vista previa: saliente"),
           let combined = write(leadIn, followedBy: mix.url, rate: rate) {
            try? FileManager.default.removeItem(at: mix.url)
            return combined
        }
        return mix.url
    }

    // MARK: - Decodificacion con FFmpeg

    /// Frecuencia de muestreo de la cancion: la de su archivo, o la habitual de su formato si es una direccion de internet.
    nonisolated private static func sampleRate(of url: URL) -> Double {
        if url.isFileURL, let file = try? AVAudioFile(forReading: url) { return file.processingFormat.sampleRate }
        let text = url.absoluteString.lowercased()
        return (text.contains("webm") || text.contains("opus")) ? 48_000 : 44_100
    }

    /// La forma de onda de la cancion entera con `buckets` barras (0 a 1), para el editor de mezclas: se lee a 8 kHz y se toma, en cada barra,
    /// el nivel (media de los valores absolutos) con una curva que realza lo suave. Devuelve tambien cuanto dura lo leido.
    nonisolated static func detailedWaveform(url: URL, maxSeconds: TimeInterval, buckets: Int) -> (wave: [Float], seconds: Double)? {
        guard buckets > 8, let pcm = decode(url: url, start: 0, seconds: maxSeconds, rate: 8_000, label: "onda con detalle"),
              pcm[0].count > buckets else { return nil }
        let count = pcm[0].count
        let size = Double(count) / Double(buckets)
        var levels = [Float](repeating: 0, count: buckets)
        for bucket in 0..<buckets {
            let from = Int(Double(bucket) * size)
            let to = min(Int(Double(bucket + 1) * size), count)
            guard to > from else { continue }
            var sum: Float = 0
            for i in from..<to { sum += (abs(pcm[0][i]) + abs(pcm[1][i])) * 0.5 }
            levels[bucket] = sum / Float(to - from)
        }
        // Se normaliza con un valor alto (no el maximo, que un solo golpe fijaria demasiado arriba) y se realzan los pasajes suaves.
        let sorted = levels.sorted()
        let reference = max(sorted[min(Int(Double(sorted.count) * 0.97), sorted.count - 1)], 0.0001)
        let wave = levels.map { min(pow($0 / reference, 0.7), 1) }
        return (wave, Double(count) / 8_000)
    }

    /// `seconds` s de `url` desde `start`, a `rate` Hz y en estereo.
    nonisolated private static func decode(
        url: URL, start: TimeInterval, seconds: TimeInterval, rate: Double, label: String = "audio"
    ) -> [[Float]]? {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("automix-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let input = url.isFileURL ? url.path : url.absoluteString
        let arguments = ["-y", "-v", "error"] + AutoMixSource.inputOptions(for: url) + [
            "-ss", String(format: "%.6f", max(0, start)),
            "-t", String(format: "%.6f", seconds),
            "-i", input,
            "-vn", "-ac", "2", "-ar", String(Int(rate)),
            "-acodec", "pcm_f32le", "-f", "wav",
            temporary.path
        ]
        guard runFFmpeg(arguments, timeout: 30, label: label),
              let file = try? AVAudioFile(forReading: temporary),
              file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            return nil
        }
        do { try file.read(into: buffer) } catch { return nil }
        guard let data = buffer.floatChannelData else { return nil }
        let available = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        var result = [[Float]](repeating: [Float](repeating: 0, count: available), count: 2)
        for channel in 0..<2 {
            let source = data[min(channel, channels - 1)]
            for i in 0..<available { result[channel][i] = source[i] }
        }
        return result
    }

    /// `count` muestras desde `from` (rellenando con silencio lo que falte).
    nonisolated private static func slice(_ channels: [[Float]], from: Int, count: Int) -> [[Float]] {
        var result = [[Float]](repeating: [Float](repeating: 0, count: count), count: 2)
        for channel in 0..<2 {
            let source = channels[channel]
            let available = max(min(count, source.count - from), 0)
            if available > 0 {
                for i in 0..<available { result[channel][i] = source[from + i] }
            }
        }
        return result
    }

    nonisolated private static func loudness(_ channels: [[Float]], count: Int) -> Double {
        let total = min(count, channels[0].count)
        guard total > 0 else { return 0 }
        var sum = 0.0
        for channel in channels {
            for i in 0..<total { sum += Double(channel[i]) * Double(channel[i]) }
        }
        return (sum / Double(total * channels.count)).squareRoot()
    }

    /// Decodifica `url` desde `start` hasta el final (como mucho `seconds`) a un archivo WAV temporal. `nil` si no se puede o si la
    /// cancion es mas larga que el limite (el archivo quedaria corto).
    nonisolated private static func decodeToFile(
        url: URL, start: TimeInterval, seconds: TimeInterval, rate: Double, wholeOnly: Bool = true, label: String = "audio"
    ) -> (url: URL, seconds: Double)? {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("automix-\(UUID().uuidString).wav")
        let input = url.isFileURL ? url.path : url.absoluteString
        let arguments = ["-y", "-v", "error"] + AutoMixSource.inputOptions(for: url) + [
            "-ss", String(format: "%.6f", max(0, start)),
            "-t", String(format: "%.6f", seconds),
            "-i", input,
            "-vn", "-ac", "2", "-ar", String(Int(rate)),
            "-acodec", "pcm_s16le", "-f", "wav",
            temporary.path
        ]
        guard runFFmpeg(arguments, timeout: wholeOnly ? 60 : 30, label: label),
              let file = try? AVAudioFile(forReading: temporary), file.length > 0,
              !wholeOnly || Double(file.length) / rate < seconds - 1 else {
            try? FileManager.default.removeItem(at: temporary)
            return nil
        }
        return (temporary, Double(file.length) / rate)
    }

    /// Ejecuta FFmpeg con un limite de tiempo: si una lectura se queda a medias (direccion lenta) se corta y se da por fallida,
    /// en vez de dejar la mezcla "preparando" para siempre. Apunta en el informe las lentas y las que fallan.
    nonisolated private static func runFFmpeg(_ arguments: [String], timeout: TimeInterval, label: String) -> Bool {
        let began = Date()
        let done = DispatchSemaphore(value: 0)
        let session = FFmpegKit.execute(
            withArgumentsAsync: arguments,
            withCompleteCallback: { _ in done.signal() },
            withLogCallback: nil,
            withStatisticsCallback: nil
        )
        if done.wait(timeout: .now() + timeout) == .timedOut {
            session?.cancel()
            _ = done.wait(timeout: .now() + 10)
            PlaybackReport.record(String(format: "mezcla: lectura de %@ cortada a los %.0f s", label, Date().timeIntervalSince(began)))
            return false
        }
        let succeeded = ReturnCode.isSuccess(session?.getReturnCode())
        let elapsed = Date().timeIntervalSince(began)
        if !succeeded {
            // Lo ultimo que dijo FFmpeg, para saber por que no se pudo leer. Las direcciones se quitan (llevan la IP) antes de recortar.
            let said = session?.getOutput() ?? ""
            if said.contains("403 Forbidden") {
                Task { await PlaybackManager.shared.noteRejection() }
            }
            let detail = said
                .replacingOccurrences(of: "https?://\\S+", with: "<direccion>", options: .regularExpression)
                .split(separator: "\n").suffix(3).joined(separator: " | ")
            let code = session?.getReturnCode()?.getValue() ?? -1
            PlaybackReport.record(String(
                format: "mezcla: lectura de %@ fallo en %.1f s (codigo %d: %@)", label, elapsed, code, String(detail.prefix(240))
            ))
        } else if elapsed > 4 {
            PlaybackReport.record(String(format: "mezcla: lectura de %@ tardo %.1f s", label, elapsed))
        }
        return succeeded
    }

    /// Escribe la mezcla como WAV de 16 bits (la mitad de espacio y de escritura que en coma flotante; para escuchar es igual)
    /// y, detras, el contenido de
    /// `restURL` (copiado por trozos para no llenar la memoria).
    nonisolated private static func write(_ channels: [[Float]], followedBy restURL: URL, rate: Double) -> URL? {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(channels[0].count)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(channels[0].count)
        for channel in 0..<2 {
            for i in 0..<channels[channel].count { data[channel][i] = channels[channel][i] }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("automix-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            try file.write(from: buffer)
            let rest = try AVAudioFile(forReading: restURL)
            let chunkFrames: AVAudioFrameCount = 65_536
            guard let chunk = AVAudioPCMBuffer(pcmFormat: rest.processingFormat, frameCapacity: chunkFrames) else {
                throw CocoaError(.fileWriteUnknown)
            }
            while rest.framePosition < rest.length {
                try rest.read(into: chunk, frameCount: chunkFrames)
                if chunk.frameLength == 0 { break }
                try file.write(from: chunk)
            }
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    // MARK: - Filtros (biquad RBJ) y curvas

    /// Eco: lo que sono hace un retardo (con realimentacion). `process` mete la muestra y devuelve la repeticion.
    private struct EchoLine {
        private var buffer: [Float]
        private var index = 0

        init(delaySamples: Int) {
            buffer = [Float](repeating: 0, count: max(delaySamples, 64))
        }

        mutating func process(_ x: Double) -> Double {
            let delayed = Double(buffer[index])
            buffer[index] = Float(x + delayed * 0.5)
            index += 1
            if index >= buffer.count { index = 0 }
            return delayed
        }
    }

    /// Reverb sencilla (Schroeder): cuatro peines en paralelo y dos pasa-todo en serie. La salida va ya a la cuarta parte de la suma de los
    /// peines; quien la usa la baja todavia mas.
    private struct ReverbLine {
        private var combs: [[Float]]
        private var combIndex: [Int]
        private var allpasses: [[Float]]
        private var allpassIndex: [Int]

        init(rate: Double) {
            let scale = rate / 44_100
            combs = [1116, 1188, 1277, 1356].map { [Float](repeating: 0, count: max(Int(Double($0) * scale), 16)) }
            combIndex = [0, 0, 0, 0]
            allpasses = [556, 441].map { [Float](repeating: 0, count: max(Int(Double($0) * scale), 16)) }
            allpassIndex = [0, 0]
        }

        mutating func process(_ x: Double) -> Double {
            var sum = 0.0
            for c in 0..<combs.count {
                let delayed = Double(combs[c][combIndex[c]])
                combs[c][combIndex[c]] = Float(x + delayed * 0.84)
                combIndex[c] += 1
                if combIndex[c] >= combs[c].count { combIndex[c] = 0 }
                sum += delayed
            }
            var signal = sum * 0.25
            for a in 0..<allpasses.count {
                let delayed = Double(allpasses[a][allpassIndex[a]])
                let output = -signal * 0.5 + delayed
                allpasses[a][allpassIndex[a]] = Float(signal + delayed * 0.5)
                allpassIndex[a] += 1
                if allpassIndex[a] >= allpasses[a].count { allpassIndex[a] = 0 }
                signal = output
            }
            return signal
        }
    }

    /// Repite los primeros `loopFrames` de la saliente hasta el final de la mezcla, con un fundido de ~5 ms en cada vuelta (entre lo que
    /// seguiria sonando y el principio del trozo) para que no haya un clic.
    nonisolated private static func applyLoop(_ channels: inout [[Float]], loopFrames: Int, rate: Double) {
        guard let first = channels.first else { return }
        let frames = first.count
        guard loopFrames > 256, loopFrames + 512 < frames else { return }
        let fade = min(Int(0.005 * rate), loopFrames / 4)
        for channel in 0..<channels.count {
            let original = channels[channel]
            for i in loopFrames..<frames {
                let phase = i % loopFrames
                if phase < fade {
                    let t = Float(phase) / Float(fade)
                    channels[channel][i] = original[loopFrames + phase] * (1 - t) + original[phase] * t
                } else {
                    channels[channel][i] = original[phase]
                }
            }
        }
    }

    private struct Biquad {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        mutating func setLowPass(cutoff: Double, rate: Double) {
            let w0 = 2 * Double.pi * min(cutoff, rate * 0.45) / rate
            let alpha = sin(w0) / (2 * 0.7071)
            let c = cos(w0)
            let a0 = 1 + alpha
            b0 = (1 - c) / 2 / a0
            b1 = (1 - c) / a0
            b2 = (1 - c) / 2 / a0
            a1 = -2 * c / a0
            a2 = (1 - alpha) / a0
        }

        mutating func setHighPass(cutoff: Double, rate: Double) {
            let w0 = 2 * Double.pi * cutoff / rate
            let alpha = sin(w0) / (2 * 0.7071)
            let c = cos(w0)
            let a0 = 1 + alpha
            b0 = (1 + c) / 2 / a0
            b1 = -(1 + c) / a0
            b2 = (1 + c) / 2 / a0
            a1 = -2 * c / a0
            a2 = (1 - alpha) / a0
        }

        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1
            x1 = x
            y2 = y1
            y1 = y
            return y
        }
    }

    /// Frecuencia por debajo de la cual se hace el intercambio de graves.
    nonisolated private static let bassCrossover = 250.0

    /// El valor de una curva ya muestreada (`table`, de x = 0 a x = 1) en `x`, con interpolacion lineal.
    nonisolated private static func lookup(_ table: [Double], _ x: Double) -> Double {
        guard table.count > 1 else { return table.first ?? 0 }
        let position = min(max(x, 0), 1) * Double(table.count - 1)
        let index = min(Int(position), table.count - 2)
        let fraction = position - Double(index)
        return table[index] + (table[index + 1] - table[index]) * fraction
    }

    /// Intercambio de graves: de 0 a 1 en un tramo corto hacia la mitad de la mezcla (de 42 % a 58 %).
    nonisolated private static func bassSwap(_ progress: Double) -> Double {
        let x = min(max((progress - 0.42) / 0.16, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// Curva en S (valores de SimpMusic): lenta al principio y al final, rapida en el medio.
    nonisolated private static func sweepCurve(_ progress: Double) -> Double {
        1 / (1 + exp(-6 * (progress - 0.5)))
    }

    nonisolated private static func exponential(_ start: Double, _ end: Double, _ t: Double) -> Double {
        exp(log(start) + (log(end) - log(start)) * t)
    }
}

// MARK: - Estirado de tempo (WSOLA)

/// Cambia la velocidad del audio sin cambiar el tono: se toman trozos ("granos") de la entrada a la velocidad pedida y se
/// vuelven a pegar a ritmo normal, eligiendo para cada uno el punto cercano que mejor continua al anterior (WSOLA).
/// A velocidad 1 el resultado es igual a la entrada, muestra a muestra.
enum TimeStretch {
    nonisolated static let grain = 2048
    nonisolated static let hop = 512
    /// Cuanto se mira a cada lado del punto previsto para encontrar el que mejor encaja.
    nonisolated static let tolerance = 192
    nonisolated private static let compare = 512

    /// - Parameters:
    ///   - input: la cancion (estereo) con un colchon por delante y por detras.
    ///   - start: indice de `input` que corresponde al primer fotograma de la salida.
    ///   - frames: fotogramas de salida.
    ///   - rate: velocidad en cada punto (0...1 del avance) de la salida: 1 = normal.
    /// - Returns: la salida y el indice (fraccionario) de `input` que corresponde a su ultimo fotograma, ya con el
    ///   desajuste que haya dejado la busqueda.
    nonisolated static func render(
        input: [[Float]], start: Int, frames: Int, rate: (Double) -> Double
    ) -> (output: [[Float]], endPosition: Double) {
        let count = input[0].count
        var mono = [Float](repeating: 0, count: count)
        for i in 0..<count { mono[i] = (input[0][i] + input[1][i]) * 0.5 }

        let window: [Float] = (0..<grain).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(grain))) }
        let lead = grain
        var accumulated = [[Float]](repeating: [Float](repeating: 0, count: frames + 2 * grain), count: 2)

        // Granos que empiezan antes del fotograma 0 (a velocidad 1) para que el solape este completo desde el principio.
        let firstGrain = -(grain / hop - 1)
        var nominal = Double(start) + Double(firstGrain * hop)
        var previous: Int?
        var m = firstGrain
        mono.withUnsafeBufferPointer { monoBuffer in
            while m * hop < frames {
                let outputStart = m * hop
                var chosen = Int(nominal.rounded())
                if let previous {
                    chosen = bestStart(monoBuffer, nominal: chosen, natural: previous + hop)
                }
                for channel in 0..<2 {
                    input[channel].withUnsafeBufferPointer { source in
                        let base = outputStart + lead
                        for i in 0..<grain {
                            let index = chosen + i
                            if index >= 0, index < count { accumulated[channel][base + i] += window[i] * source[index] }
                        }
                    }
                }
                previous = chosen
                // Velocidad en el medio de este paso de salida (antes del 0: normal).
                let progress = min(max(Double(outputStart + hop / 2) / Double(frames), 0), 1)
                nominal += (outputStart < 0 ? 1 : rate(progress)) * Double(hop)
                m += 1
            }
        }

        // La suma de ventanas de Hann con un cuarto de paso vale 2.
        var output = [[Float]](repeating: [Float](repeating: 0, count: frames), count: 2)
        for channel in 0..<2 {
            for i in 0..<frames { output[channel][i] = accumulated[channel][lead + i] * 0.5 }
        }

        // Donde de la entrada esta el final: la posicion prevista, corregida con el desajuste que haya dejado la busqueda.
        let finalRate = rate(1)
        let nominalEnd = nominal - Double(m * hop - frames) * finalRate
        let probe = min(1024, frames)
        var endPosition = nominalEnd
        mono.withUnsafeBufferPointer { monoBuffer in
            var reference = [Float](repeating: 0, count: probe)
            for i in 0..<probe { reference[i] = (output[0][frames - probe + i] + output[1][frames - probe + i]) * 0.5 }
            let expected = Int((nominalEnd - Double(probe)).rounded())
            var best = expected
            var bestScore = -Double.infinity
            for k in -tolerance...tolerance {
                let candidate = expected + k
                guard candidate >= 0, candidate + probe <= count else { continue }
                var dot = 0.0
                for i in 0..<probe { dot += Double(reference[i]) * Double(monoBuffer[candidate + i]) }
                dot -= Double(abs(k)) * 1e-6
                if dot > bestScore {
                    bestScore = dot
                    best = candidate
                }
            }
            endPosition = nominalEnd + Double(best - expected)
        }
        return (output, endPosition)
    }

    /// El punto de arranque del siguiente grano: cerca del previsto (`nominal`), el que mejor continua lo que sigue al
    /// grano anterior (`natural`). Correlacion normalizada, primero cada dos muestras y luego afinando.
    nonisolated private static func bestStart(_ x: UnsafeBufferPointer<Float>, nominal: Int, natural: Int) -> Int {
        let count = x.count
        guard natural >= 0, natural + compare <= count else { return nominal }
        func score(_ candidate: Int, step: Int) -> Double {
            guard candidate >= 0, candidate + compare <= count else { return -.infinity }
            var dot: Float = 0
            var energy: Float = 0
            var naturalEnergy: Float = 0
            var j = 0
            while j < compare {
                let value = x[candidate + j]
                let reference = x[natural + j]
                dot += value * reference
                energy += value * value
                naturalEnergy += reference * reference
                j += step
            }
            return Double(dot) / Double((energy * naturalEnergy + 1e-9).squareRoot())
        }
        var best = nominal
        var bestScore = -Double.infinity
        var k = -tolerance
        while k <= tolerance {
            let s = score(nominal + k, step: 2) - Double(abs(k)) * 1e-6
            if s > bestScore {
                bestScore = s
                best = nominal + k
            }
            k += 2
        }
        // Afinado a resolucion completa alrededor del mejor.
        for k in -1...1 {
            let candidate = best + k
            let s = score(candidate, step: 1) - Double(abs(candidate - nominal)) * 1e-6
            if s > bestScore {
                bestScore = s
                best = candidate
            }
        }
        return best
    }
}

/// Las dos lecturas de una mezcla (saliente y entrante), que se hacen a la vez desde dos hilos.
private final class ReadBox: @unchecked Sendable {
    private let lock = NSLock()
    private var outgoingValue: [[Float]]?
    private var incomingValue: [[Float]]?
    private var restValue: (url: URL, seconds: Double)?

    func setRest(_ value: (url: URL, seconds: Double)?) {
        lock.lock()
        restValue = value
        lock.unlock()
    }

    var rest: (url: URL, seconds: Double)? {
        lock.lock()
        defer { lock.unlock() }
        return restValue
    }

    func setOutgoing(_ value: [[Float]]?) {
        lock.lock()
        outgoingValue = value
        lock.unlock()
    }

    func setIncoming(_ value: [[Float]]?) {
        lock.lock()
        incomingValue = value
        lock.unlock()
    }

    var outgoing: [[Float]]? {
        lock.lock()
        defer { lock.unlock() }
        return outgoingValue
    }

    var incoming: [[Float]]? {
        lock.lock()
        defer { lock.unlock() }
        return incomingValue
    }
}
