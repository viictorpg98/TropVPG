//
//  RadioAudio.swift
//  Trop
//
//  Audio de la radio: leer lo que devuelve Gemini (WAV con cabecera o PCM de 16 bits sin ella), subirle el volumen con un limitador suave (las voces de
//  Gemini salen mucho mas bajas que las canciones), la cache en el movil y el reproductor de clips.
//

import AVFoundation
import CryptoKit
import Foundation

struct RadioTurn: Codable, Hashable {
    let speaker: String
    let text: String
    /// El tono de esta frase (una clave de `RadioTone`: susurro, grito, sarcasmo...), o `nil` para el de siempre del personaje.
    var tone: String? = nil
}

/// Un audio ya generado (WAV de 16 bits, sin subir de volumen) y lo que dura.
struct RadioClip {
    let wav: Data
    let seconds: Double
    /// `false` para los audios ya preparados a su nivel (las cuñas): no se les sube el volumen al reproducirlos.
    var needsBoost: Bool = true
    /// El texto que dice (solo para el informe de la sesion; los gritos lo rellenan).
    var label: String = ""
    /// Las frases del grito, para iluminar en pantalla a quien lo dice (los demas audios llevan sus turnos aparte).
    var turns: [RadioTurn]? = nil
    /// En que segundo empieza cada frase, si se sabe exacto (el audio de varias voces unido frase por frase); si no, se estima mirando los silencios.
    var starts: [Double]? = nil
}

enum RadioAudio {
    // MARK: - WAV

    /// Muestras de 16 bits mono de lo que devuelve Gemini: un WAV con cabecera (se busca el bloque `data`, no se da por hecha una cabecera de 44 bytes)
    /// o PCM crudo de 24 kHz.
    static func samples(from data: Data) -> (samples: [Int16], rate: Int)? {
        let bytes = [UInt8](data)
        guard bytes.count > 2 else { return nil }
        if bytes.count > 12, Array(bytes[0..<4]) == Array("RIFF".utf8) {
            var offset = 12
            var rate = 24_000
            var channels = 1
            var bits = 16
            while offset + 8 <= bytes.count {
                let id = String(decoding: bytes[offset..<offset + 4], as: UTF8.self)
                let size = Int(le32(bytes, offset + 4))
                let body = offset + 8
                if id == "fmt ", body + 16 <= bytes.count {
                    channels = max(1, Int(le16(bytes, body + 2)))
                    rate = Int(le32(bytes, body + 4))
                    bits = Int(le16(bytes, body + 14))
                } else if id == "data" {
                    guard bits == 16 else { return nil }
                    let end = (size == 0 || size == 0xFFFF_FFFF || body + size > bytes.count) ? bytes.count : body + size
                    return (pcm(bytes, from: body, to: end, channels: channels), rate)
                }
                offset = body + size + (size & 1)
            }
            return nil
        }
        return (pcm(bytes, from: 0, to: bytes.count, channels: 1), 24_000)
    }

    private static func pcm(_ bytes: [UInt8], from start: Int, to end: Int, channels: Int) -> [Int16] {
        var result: [Int16] = []
        result.reserveCapacity((end - start) / (2 * channels))
        var index = start
        while index + 1 < end {
            result.append(Int16(bitPattern: UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)))
            index += 2 * channels
        }
        return result
    }

    private static func le16(_ bytes: [UInt8], _ at: Int) -> UInt16 {
        UInt16(bytes[at]) | (UInt16(bytes[at + 1]) << 8)
    }

    private static func le32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | (UInt32(bytes[at + 1]) << 8) | (UInt32(bytes[at + 2]) << 16) | (UInt32(bytes[at + 3]) << 24)
    }

    /// Un WAV de 16 bits mono con cabecera de 44 bytes.
    static func wav(_ samples: [Int16], rate: Int) -> Data {
        var data = Data()
        func append32(_ value: UInt32) {
            var little = value.littleEndian
            data.append(Data(bytes: &little, count: 4))
        }
        func append16(_ value: UInt16) {
            var little = value.littleEndian
            data.append(Data(bytes: &little, count: 2))
        }
        let byteCount = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8))
        append32(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append32(16)
        append16(1)
        append16(1)
        append32(UInt32(rate))
        append32(UInt32(rate * 2))
        append16(2)
        append16(16)
        data.append(contentsOf: Array("data".utf8))
        append32(UInt32(byteCount))
        samples.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
        return data
    }

    /// Duracion de cada ventana del mapa de voz.
    static let activityWindow = 0.05

    /// Donde hay voz en un audio, por ventanas de 50 ms (`true` = habla). Las pausas de menos de 0,4 s entre palabras no cuentan como pausa, para que la
    /// musica solo suba en los silencios de verdad.
    static func activity(of wavData: Data, bridge: Int = 8) -> [Bool] {
        guard let parsed = samples(from: wavData), parsed.rate > 0, !parsed.samples.isEmpty else { return [] }
        let size = max(1, Int(Double(parsed.rate) * activityWindow))
        var levels: [Float] = []
        var index = 0
        while index < parsed.samples.count {
            let end = min(index + size, parsed.samples.count)
            var sum: Float = 0
            for position in index..<end {
                let value = Float(parsed.samples[position]) / 32768
                sum += value * value
            }
            levels.append((sum / Float(end - index)).squareRoot())
            index = end
        }
        let peak = levels.max() ?? 0
        guard peak > 0 else { return levels.map { _ in false } }
        let threshold = peak * 0.08
        var active = levels.map { $0 > threshold }
        // Rellena los huecos cortos entre dos trozos con voz.
        var position = 0
        while position < active.count {
            if active[position] {
                position += 1
                continue
            }
            var end = position
            while end < active.count, !active[end] { end += 1 }
            if position > 0, end < active.count, end - position < bridge {
                for fill in position..<end { active[fill] = true }
            }
            position = end
        }
        return active
    }

    /// En que segundo empieza cada frase de un audio de varios turnos (mismo numero de valores que `turns`; vacio si no se puede saber). Los audios de Fish y de Gemini son
    /// UNA sola pista, asi que el cambio de hablante se estima: el reparto por letras se hace solo sobre el tiempo en que HAY voz (sin contar silencios) y cada cambio se
    /// pega al silencio real mas cercano (a menos de 1,2 s), porque entre dos hablantes siempre hay una pausa.
    static func turnStarts(of wavData: Data, turns: [RadioTurn]) -> [Double] {
        guard !turns.isEmpty else { return [] }
        guard turns.count > 1 else { return [0] }
        let active = activity(of: wavData, bridge: 3)
        guard let first = active.firstIndex(of: true) else { return [] }
        let voiced = Double(active.filter { $0 }.count)
        // Los silencios entre dos trozos con voz (ventana de inicio y de fin, sin incluir).
        var gaps: [(start: Int, end: Int)] = []
        var position = first
        while position < active.count {
            if active[position] {
                position += 1
                continue
            }
            var end = position
            while end < active.count, !active[end] { end += 1 }
            if end < active.count { gaps.append((position, end)) }
            position = end
        }
        let weights = turns.map { Double(max(1, $0.text.count)) }
        let totalWeight = weights.reduce(0, +)
        var starts: [Double] = [0]
        var accumulated = 0.0
        var previous = 0
        for index in 0..<(turns.count - 1) {
            accumulated += weights[index]
            let target = accumulated / totalWeight * voiced
            var count = 0.0
            var estimate = active.count - 1
            for (window, on) in active.enumerated() where on {
                count += 1
                if count >= target {
                    estimate = window
                    break
                }
            }
            var boundary = estimate
            var best = Double.greatestFiniteMagnitude
            for gap in gaps where gap.end > previous {
                let distance = abs(Double(gap.start + gap.end) / 2 - Double(estimate))
                guard distance <= 24 else { continue }
                // A igual distancia gana el silencio mas largo (el de verdad entre dos personas, no una pausa dentro de una frase).
                let score = distance - Double(min(gap.end - gap.start, 12)) * 0.75
                if score < best {
                    best = score
                    boundary = gap.end
                }
            }
            boundary = max(boundary, previous + 1)
            previous = boundary
            starts.append(Double(boundary) * activityWindow)
        }
        return starts
    }

    /// Donde empieza cada frase de un clip: los segundos exactos si el clip los trae (voz unida frase por frase) y, si no, la estimacion por silencios.
    static func starts(of clip: RadioClip, turns: [RadioTurn]) -> [Double] {
        if let exact = clip.starts, exact.count == turns.count { return exact }
        return turnStarts(of: clip.wav, turns: turns)
    }

    static func duration(of wavData: Data) -> Double {
        guard let parsed = samples(from: wavData), parsed.rate > 0 else { return 0 }
        return Double(parsed.samples.count) / Double(parsed.rate)
    }

    /// Sube el volumen de la voz (se hace al reproducir, asi cambiar el ajuste vale tambien para lo ya guardado) con un limitador suave para que
    /// los picos no recorten.
    static func boosted(_ wavData: Data, gain: Double = RadioSettings.voiceGain) -> Data {
        guard let parsed = samples(from: wavData) else { return wavData }
        let factor = Float(gain)
        let knee: Float = 0.6
        let room: Float = 0.38
        let lifted = parsed.samples.map { sample -> Int16 in
            var value = Float(sample) / 32768 * factor
            let magnitude = abs(value)
            if magnitude > knee {
                value = (value < 0 ? -1 : 1) * (knee + room * tanh((magnitude - knee) / room))
            }
            return Int16(max(-32_767, min(32_767, value * 32_767)))
        }
        return wav(lifted, rate: parsed.rate)
    }

    // MARK: - Igualar niveles

    /// Iguala el nivel de los dos locutores de un clip: se mide cada uno donde habla (los cambios de hablante se estiman con `RadioAudio.turnStarts`) y se BAJA al mas alto
    /// hasta el nivel del mas bajo (como mucho 6 dB; nunca se sube a nadie, asi no hay recortes). Entre un hablante y otro la ganancia cambia con una rampa de 80 ms justo
    /// antes de que empiece el siguiente (en el silencio de entre los dos), para que no se oiga el salto. Si no se pueden ubicar los turnos, el clip queda como esta.
    static func balanced(_ samples: [Int16], rate: Int, turns: [RadioTurn], order: [String]) -> [Int16] {
        guard turns.count > 1, rate > 0 else { return samples }
        let starts = RadioAudio.turnStarts(of: RadioAudio.wav(samples, rate: rate), turns: turns)
        guard starts.count == turns.count else { return samples }
        var bounds = starts.map { min(samples.count, max(0, Int($0 * Double(rate)))) }
        bounds.append(samples.count)
        let gate = 0.01 * 32_767.0
        var sum = [0.0, 0.0]
        var count = [0.0, 0.0]
        for (index, turn) in turns.enumerated() where bounds[index] < bounds[index + 1] {
            let who = order.firstIndex(of: turn.speaker) ?? 0
            for position in bounds[index]..<bounds[index + 1] {
                let value = abs(Double(samples[position]))
                if value > gate {
                    sum[who] += value * value
                    count[who] += 1
                }
            }
        }
        guard count[0] > 0, count[1] > 0 else { return samples }
        let level = [(sum[0] / count[0]).squareRoot(), (sum[1] / count[1]).squareRoot()]
        guard level[0] > 0, level[1] > 0 else { return samples }
        let target = min(level[0], level[1])
        let gains = level.map { max(target / $0, 0.5) }
        // Con menos de 1 dB de diferencia no se toca nada.
        guard abs(20 * log10(level[0] / level[1])) >= 1 else { return samples }
        var gain = [Float](repeating: 1, count: samples.count)
        for (index, turn) in turns.enumerated() where bounds[index] < bounds[index + 1] {
            let value = Float(gains[order.firstIndex(of: turn.speaker) ?? 0])
            for position in bounds[index]..<bounds[index + 1] { gain[position] = value }
        }
        let ramp = max(1, Int(0.08 * Double(rate)))
        for index in 1..<turns.count where bounds[index] > 0 && bounds[index] < samples.count {
            let end = bounds[index]
            let begin = max(0, end - ramp)
            let from = gain[begin]
            let to = gain[end]
            if from == to { continue }
            for position in begin..<end {
                gain[position] = from + (to - from) * Float(position - begin) / Float(end - begin)
            }
        }
        PlaybackReport.record("radio: niveles de voz igualados (\(order[0]) \(String(format: "%.1f", 20 * log10(gains[0]))) dB, \(order[1]) \(String(format: "%.1f", 20 * log10(gains[1]))) dB)")
        return zip(samples, gain).map { Int16(max(-32_768, min(32_767, (Float($0) * $1).rounded()))) }
    }

    /// Lleva cada clip a -19 dBFS: las voces salen muy distintas unas de otras (medido en el PC con Gemini el 2026-12-31: el Narrador 11 dB por debajo de Pitirre; con Fish
    /// pasaba lo mismo), y asi el ajuste "Nivel de voz" y la mezcla con la musica valen igual para todas. Se mide solo donde hay voz y los picos no pasan del 97 %.
    static func leveled(_ samples: [Int16]) -> [Int16] {
        let gate = 0.01 * 32_767.0
        var sum = 0.0
        var count = 0.0
        var peak = 0.0
        for sample in samples {
            let value = abs(Double(sample))
            peak = max(peak, value)
            if value > gate {
                sum += value * value
                count += 1
            }
        }
        guard count > 0, peak > 0 else { return samples }
        let rms = (sum / count).squareRoot()
        let target = 32_767.0 * pow(10.0, -19.0 / 20.0)
        var gain = min(max(target / rms, 0.3), 4.0)
        gain = min(gain, 32_767.0 * 0.97 / peak)
        return samples.map { Int16(max(-32_768.0, min(32_767.0, (Double($0) * gain).rounded()))) }
    }

    // MARK: - Cache

    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("radio-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var fixedDirectory: URL {
        let url = directory.appendingPathComponent("fixed", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func file(for key: String, fixed: Bool) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return (fixed ? fixedDirectory : directory).appendingPathComponent(digest + ".wav")
    }

    static func cached(key: String, fixed: Bool) -> RadioClip? {
        guard let data = try? Data(contentsOf: file(for: key, fixed: fixed)) else { return nil }
        let seconds = duration(of: data)
        return seconds > 0 ? RadioClip(wav: data, seconds: seconds) : nil
    }

    static func store(_ clip: RadioClip, key: String, fixed: Bool) {
        try? clip.wav.write(to: file(for: key, fixed: fixed))
        if !fixed { trim() }
    }

    /// Las frases sueltas (comentarios entre canciones) se borran a los 7 dias o si pasan de 150 MB; las fijas (preguntas, rellenos, cuñas) se quedan.
    private static func trim() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        let wavs = files.filter { $0.pathExtension == "wav" }
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        var kept: [(url: URL, date: Date, size: Int)] = []
        for url in wavs {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let date = values?.contentModificationDate ?? .distantPast
            if date < cutoff {
                try? FileManager.default.removeItem(at: url)
            } else {
                kept.append((url, date, values?.fileSize ?? 0))
            }
        }
        var total = kept.reduce(0) { $0 + $1.size }
        for entry in kept.sorted(by: { $0.date < $1.date }) where total > 150 * 1_024 * 1_024 {
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

/// Reproduce un clip y espera a que acabe; se puede cortar (`stop`). Cada clip lleva su propio plazo para que el de uno anterior no corte el siguiente.
final class RadioClipPlayer: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private var player: AVAudioPlayer?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var currentToken = UUID()

    deinit { RadioAudioHold.end(self) }

    func play(_ data: Data) async -> Bool {
        stop()
        guard let player = try? AVAudioPlayer(data: data) else { return false }
        self.player = player
        player.delegate = self
        player.volume = 1
        player.prepareToPlay()
        let token = UUID()
        currentToken = token
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            self.continuation = continuation
            RadioAudioHold.begin(self)
            if !player.play() {
                finish(false)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + player.duration + 3) { [weak self] in
                guard self?.currentToken == token else { return }
                // Informe 2026-12-10: la voz se quedo a medias con la musica bajada hasta este plazo. Se anota como estaba el reproductor para ver que lo provoca.
                if self?.continuation != nil {
                    let session = AVAudioSession.sharedInstance()
                    PlaybackReport.record("radio: la voz no acabo a tiempo (suena \(player.isPlaying), a los \(String(format: "%.1f", player.currentTime)) s de \(String(format: "%.1f", player.duration)) s; sesion de audio: \(session.category.rawValue), otra app sonando \(session.isOtherAudioPlaying))")
                }
                self?.finish(false)
            }
            self.watch(player, token: token, resumes: 0, started: Date(), lastTime: 0, stalledSince: nil, kicks: 0)
        }
    }

    /// Si el audio se para SOLO antes de acabar (el sistema o el reproductor de musica tocan la sesion de audio justo cuando entra la siguiente cancion), se reanuda donde
    /// iba (hasta 3 veces) y queda anotado en el informe. Si se paro porque alguien lo corto (`stop`, o ya acabo), no se hace nada.
    private func watch(_ player: AVAudioPlayer, token: UUID, resumes: Int, started: Date, lastTime: TimeInterval, stalledSince: Date?, kicks: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (player.isPlaying ? 0.1 : 0.25)) { [weak self] in
            guard let self, self.currentToken == token, self.continuation != nil else { return }
            var count = resumes
            // Atascada: dice que suena pero la posicion no avanza (pasa cuando el reproductor de musica recarga o cambia de cancion y toca la sesion de audio justo ahora).
            // Se reanuda enseguida y se insiste; si a los 1,8 s sigue igual, se da por cortada (antes se esperaban 3 s mas con la musica bajada).
            let now = player.currentTime
            var stalled = stalledSince
            var kickCount = kicks
            if player.isPlaying, now == lastTime, now < player.duration - 0.2 {
                let since = stalled ?? Date()
                stalled = since
                let waited = Date().timeIntervalSince(since)
                // Al arrancar se le da mas margen (Bluetooth o CarPlay tardan en empezar a sonar).
                let threshold = (now > 0.05 ? 0.4 : 0.7) + 0.5 * Double(kickCount)
                if waited >= 1.8 {
                    PlaybackReport.record("radio: la voz sigue atascada a los \(String(format: "%.1f", now)) s; se da por cortada y se devuelve el volumen a la musica")
                    player.stop()
                    self.finish(false)
                    return
                } else if waited >= threshold {
                    if kickCount == 0 {
                        PlaybackReport.record("radio: la voz se atasco a los \(String(format: "%.1f", now)) s de \(String(format: "%.1f", player.duration)) s (suena pero no avanza); se intenta reanudar")
                    }
                    kickCount += 1
                    try? AVAudioSession.sharedInstance().setActive(true)
                    player.pause()
                    _ = player.play()
                }
            } else if now != lastTime {
                stalled = nil
                kickCount = 0
            }
            if !player.isPlaying, player.currentTime > 0.05, player.currentTime < player.duration - 0.2, count < 3 {
                count += 1
                PlaybackReport.record("radio: la voz se paro sola a los \(String(format: "%.1f", player.currentTime)) s de \(String(format: "%.1f", player.duration)) s; se reanuda (\(count))")
                try? AVAudioSession.sharedInstance().setActive(true)
                player.play()
            } else if !player.isPlaying, Date().timeIntervalSince(started) >= player.duration + 0.3 {
                // Ya paso el tiempo que dura el clip y el reproductor no suena, pero el sistema no aviso de que acabo
                // (antes se esperaban 3 s mas con la musica aun en bajito): se da por acabado.
                let finishedWell = player.currentTime >= player.duration - 0.5 || player.currentTime < 0.05
                PlaybackReport.record("radio: la voz acabo sin avisar (a los \(String(format: "%.1f", player.currentTime)) s de \(String(format: "%.1f", player.duration)) s); se da por terminada")
                self.finish(finishedWell)
                return
            }
            self.watch(player, token: token, resumes: count, started: started, lastTime: now, stalledSince: player.isPlaying ? stalled : nil, kicks: kickCount)
        }
    }

    func stop() {
        player?.stop()
        finish(false)
    }

    /// Por donde va el audio que suena (0 si no suena nada).
    var currentTime: TimeInterval {
        player?.currentTime ?? 0
    }

    private func finish(_ ok: Bool) {
        RadioAudioHold.end(self)
        continuation?.resume(returning: ok)
        continuation = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finish(flag)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        finish(false)
    }
}

/// Reproduce la musiquita de una seccion (un MP3 de la app) por debajo de la voz: se puede subir y bajar su volumen. NO usa `RadioAudio` (eso es para WAV).
final class RadioBedPlayer: @unchecked Sendable {
    private var player: AVAudioPlayer?

    /// Empieza a sonar; devuelve lo que dura, o `nil` si no se pudo. Con `loop`, si la musica se acaba vuelve a empezar (las musiquitas de seccion ya traen unos 110 s
    /// con el cruce hecho, asi que esto solo es la red de seguridad: antes, al acabarse sus 30 s, la musica se cortaba con los locutores aun hablando).
    @discardableResult
    func start(url: URL, volume: Float, loop: Bool = false) -> TimeInterval? {
        stop()
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.numberOfLoops = loop ? -1 : 0
        player.volume = volume
        player.prepareToPlay()
        RadioAudioHold.begin(self)
        guard player.play() else {
            RadioAudioHold.end(self)
            return nil
        }
        self.player = player
        return player.duration
    }

    var volume: Float {
        get { player?.volume ?? 0 }
        set { player?.volume = newValue }
    }

    var isPlaying: Bool { player?.isPlaying ?? false }

    func fade(to volume: Float, over seconds: TimeInterval) {
        player?.setVolume(volume, fadeDuration: seconds)
    }

    func stop() {
        RadioAudioHold.end(self)
        player?.stop()
        player = nil
    }

    deinit { RadioAudioHold.end(self) }
}
