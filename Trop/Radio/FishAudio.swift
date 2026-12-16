//
//  FishAudio.swift
//  Trop
//
//  La voz de los locutores de la radio con Fish Audio (POST https://api.fish.audio/v1/tts, probado antes en el PC con speechify-prueba\fish-prueba.py): una o varias voces en UNA
//  sola peticion (`<|speaker:N|>` + una lista en `reference_id`), emociones entre corchetes ("[laughing]", "[whispering]") y el modelo gratuito `s3-pro-free`
//  ("para pruebas y desarrollo", con limites de uso razonable sin cifras: si un dia deja de ser gratis da error 402 y se apunta en el informe).
//
//  Es el motor principal si hay clave de Fish; si falla (sin red, cupo, 402...) `RadioVoice` pasa a Gemini en ese mismo clip. Tras un error de clave, de saldo o de limite
//  se deja de insistir un rato (como hace Gemini) para no esperar a Fish en cada pieza. La clave va en el llavero del movil y nunca en el repositorio.
//

import Foundation

/// Que motor de voz usa la radio.
enum RadioVoiceEngine: String, CaseIterable {
    /// Fish primero y, si falla, Gemini (si no hay clave de Fish, solo Gemini).
    case auto
    case gemini
    case fish
}

enum FishAudio {
    struct Failure: Error, LocalizedError {
        let code: Int
        let message: String
        var errorDescription: String? { message }
    }

    private static let endpoint = "https://api.fish.audio/v1/tts"
    /// Codigo del error "el audio salio cortado" (no es un fallo del servicio: no pone a Fish en pausa).
    static let truncatedCode = -2
    /// Mas caracteres por segundo que esto en un clip de 60 o mas caracteres = Fish dejo parte del texto sin decir.
    static let maxCharactersPerSecond = 28.0
    nonisolated(unsafe) private static var coolDownUntil = Date.distantPast
    nonisolated(unsafe) private static var failuresInRow = 0

    // MARK: - Estado

    static var hasKey: Bool { !RadioSettings.fishKey.isEmpty }

    /// Fish es el motor que se prueba primero (hay clave y no se ha elegido "solo Gemini").
    static var isPrimary: Bool { RadioSettings.voiceEngine != .gemini && hasKey }

    /// Se puede pedir ahora (no esta en pausa por un error reciente).
    static var canTry: Bool { isPrimary && Date() >= coolDownUntil }

    // MARK: - Voces

    /// Fish dice lo de los dos locutores y lo del Narrador (la voz de terror de la letra pequeña y de la Historia de medianoche; va siempre en su propio clip). Los oyentes
    /// (notas de voz de WhatsApp, llamadas) siguen con sus voces diseñadas de Gemini: las voces de Fish que probamos para ellos sonaban genericas, "a IA" (decision del
    /// usuario, 2026-12-03). Cada clip lleva un solo tipo de voz (las notas y las llamadas se piden en clips separados).
    static func handles(_ turns: [RadioTurn]) -> Bool {
        !turns.isEmpty && turns.allSatisfy { $0.speaker == "Pitirre" || $0.speaker == "Chuleta" || $0.speaker == "Narrador" }
    }

    /// La voz de Fish de un locutor (o del Narrador).
    static func voiceId(for speaker: String) -> String {
        switch speaker {
        case "Chuleta": return RadioSettings.fishChuletaVoice
        case "Narrador": return RadioSettings.fishNarratorVoice
        default: return RadioSettings.fishPitirreVoice
        }
    }

    // MARK: - Texto

    /// Cada tono de la radio como indicacion corta entre corchetes (las descripciones largas en ingles que usa Gemini no valen aqui: Fish las leeria o las ignoraria).
    private static let toneCues: [String: String] = [
        "susurro": "[whispering]", "grito": "[upbeat]", "sarcasmo": "[deadpan, sarcastic]", "cansado": "[tired]",
        "emocionado": "[excited]", "tierno": "[soft, warm]", "incredulo": "[disbelief]", "animado": "[upbeat]",
        "calido": "[warm]", "tranquilo": "[calm]", "complice": "[playful]", "burlon": "[teasing]", "serio": "[serious]"
    ]

    /// Lo que se manda para una frase: el tono (o el de locutor de cuñas) delante y la risa en la sintaxis de Fish.
    private static func spoken(_ turn: RadioTurn, announcer: Bool, after previous: RadioTurn? = nil) -> String {
        var text = turn.text.replacingOccurrences(of: "<laugh>", with: "[laughing]")
        // El que interrumpe suele escribir "—o quedarse" repitiendo la ultima palabra del cortado: en la voz sobran la raya y la palabra repetida (sonaria "o... o quedarse").
        text = continuation(text, after: previous?.text)
        // Una frase cortada va sin el guion final (con el, Fish alarga la ultima palabra y suena a que da paso al otro). El guion sigue en el texto de la pieza.
        if endsDash(text) { text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) }
        // El Narrador ya suena a narrador de cine: sin indicacion de tono (en la prueba sonaba bien asi), salvo el susurro.
        let cue: String? = announcer ? "[upbeat]" : (turn.speaker == "Narrador" ? (turn.tone == "susurro" ? "[whispering]" : nil) : turn.tone.flatMap { toneCues[$0] })
        guard let cue else { return text }
        return cue + " " + text
    }

    // MARK: - Voz

    /// El audio de uno o varios locutores. `style` solo se mira para las cuñas ("¡Sónar efe eme!"): con el estilo de locutor de Gemini, Fish lo dice con indicacion de locutor.
    static func speech(_ turns: [RadioTurn], style: String?, timeout: Double) async throws -> RadioClip {
        guard hasKey else { throw Failure(code: 401, message: "falta la clave de Fish") }
        guard handles(turns) else { throw Failure(code: 0, message: "Fish solo dice lo de Pitirre, Chuleta y el Narrador") }
        if Date() < coolDownUntil { throw Failure(code: 429, message: "Fish en pausa tras un error reciente") }
        guard !turns.isEmpty else { throw Failure(code: 0, message: "nada que decir") }
        var order: [String] = []
        for turn in turns where !order.contains(turn.speaker) { order.append(turn.speaker) }
        // Hay voces que, en una peticion con varias, se comen a las demas (la voz nueva de Pitirre: solo hablaba ella y el Narrador salia con su voz): sus clips con mas
        // voces se piden frase por frase y se unen aqui.
        if order.count > 1, order.contains(where: { perTurnVoices.contains(voiceId(for: $0)) }) {
            return try await speechPerTurn(turns, timeout: timeout)
        }
        let text: String
        let voices: [String]
        if order.count == 1 {
            let announcer = style != nil && style == Gemini.announcerStyle
            text = turns.enumerated().map { spoken($1, announcer: announcer, after: $0 > 0 ? turns[$0 - 1] : nil) }.joined(separator: " ")
            voices = [voiceId(for: order[0])]
        } else {
            text = turns.enumerated().map { index, turn in
                "<|speaker:\(order.firstIndex(of: turn.speaker) ?? 0)|>" + spoken(turn, announcer: false, after: index > 0 ? turns[index - 1] : nil)
            }.joined()
            voices = order.map { voiceId(for: $0) }
        }
        let parsed = try await fetchRetrying(text: text, voices: voices, timeout: timeout)
        let seconds = Double(parsed.samples.count) / Double(parsed.rate)
        // A veces Fish corta el audio y deja fuera parte del texto (informe 244: una mini de 192 caracteres duro 6,5 s). Lo normal son 13-17 caracteres por segundo (medido en
        // las pruebas y en los informes): un clip a mas de 28 se descarta (la voz nueva de Pitirre habla a unos 23 normalmente; un audio cortado de verdad sale a 30 o mas) (`RadioVoice` lo repite una vez antes de pasar a Gemini). Los clips cortos no se miden.
        let characters = turns.reduce(0) { $0 + $1.text.replacingOccurrences(of: "<laugh>", with: "").count }
        if characters >= 60, Double(characters) / max(seconds, 0.1) > Self.maxCharactersPerSecond {
            throw Failure(code: Self.truncatedCode, message: "audio demasiado corto para el texto (\(characters) caracteres en \(String(format: "%.1f", seconds)) s): Fish lo corto")
        }
        // Con dos locutores en una sola pista, uno puede salir mas bajo que el otro (hasta 4-5 dB con tonos como [sarcasmo]): se igualan antes de nivelar el clip entero.
        let samples = order.count == 2 ? balanced(parsed.samples, rate: parsed.rate, turns: turns, order: order) : parsed.samples
        return RadioClip(wav: RadioAudio.wav(leveled(samples), rate: parsed.rate), seconds: seconds)
    }

    /// Voces de Fish que no mezclan bien con otras en una sola peticion (pruebas del PC, 2026-12-04: con "44ed0b4d..." como voz de Pitirre, la charla salia con la mitad de las
    /// frases y su voz tambien en las de los demas; por frases sale bien).
    /// La voz nueva de Chuleta ("53bfcc16...") tambien: sin probar mezclada en una peticion, asi va siempre por frases.
    static let perTurnVoices: Set<String> = ["44ed0b4defd0427e88e6f6e6b9ac771f", "53bfcc16f3ce409c8d515c3500563196", "7b76cfc49d6b4b59bff355a2601351f3"]

    /// Una peticion a Fish (una voz, o varias con etiquetas `<|speaker:N|>` en el texto): el audio ya leido o un error.
    private static func fetch(text: String, voices: [String], timeout: Double) async throws -> (samples: [Int16], rate: Int) {
        // WAV de 24 kHz (el mismo formato que Gemini): se lee con el lector de siempre. Fish lo manda por trozos, sin tamaño final en la cabecera (el lector lo admite).
        let reference: Any = voices.count == 1 ? voices[0] : voices
        let body: [String: Any] = [
            "text": text, "reference_id": reference, "format": "wav", "sample_rate": 24_000,
            "normalize": true, "language": "es", "latency": "normal"
        ]
        guard let url = URL(string: endpoint) else { throw Failure(code: 0, message: "direccion no valida") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(RadioSettings.fishKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(RadioSettings.fishModel, forHTTPHeaderField: "model")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 1
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch {
            noteFailure(code: -1)
            throw Failure(code: -1, message: "sin respuesta (\((error as NSError).code))")
        }
        let code = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            noteFailure(code: code)
            throw Failure(code: code, message: explain(code, result.0))
        }
        guard let parsed = RadioAudio.samples(from: result.0), parsed.rate > 0, !parsed.samples.isEmpty else {
            noteFailure(code: 0)
            throw Failure(code: 0, message: "la respuesta de Fish no traia audio")
        }
        failuresInRow = 0
        return (parsed.samples, parsed.rate)
    }

    /// Como `fetch`, pero si la peticion no obtiene respuesta (un corte de red, tipico con datos moviles) la repite UNA vez: perder una sola frase mandaba a Gemini toda la
    /// seccion (informe 251: un `-1005` en el rincon deportivo). Los errores de Fish (401, 402, 429...) no se repiten.
    private static func fetchRetrying(text: String, voices: [String], timeout: Double) async throws -> (samples: [Int16], rate: Int) {
        do {
            return try await fetch(text: text, voices: voices, timeout: timeout)
        } catch let failure as Failure where failure.code == -1 {
            try await Task.sleep(nanoseconds: 400_000_000)
            PlaybackReport.record("radio: voz Fish: sin respuesta, se repite la frase una vez")
            return try await fetch(text: text, voices: voices, timeout: timeout)
        }
    }

    /// Un clip de varias voces pedido frase por frase (de tres en tres, para no pasar de los limites de peticiones a la vez) y unido con una pausa corta entre frases. Cada frase se
    /// nivela por separado, asi las voces quedan al mismo nivel sin mas ajustes.
    private static func speechPerTurn(_ turns: [RadioTurn], timeout: Double) async throws -> RadioClip {
        let texts = turns.enumerated().map { spoken($1, announcer: false, after: $0 > 0 ? turns[$0 - 1] : nil) }
        let voices = turns.map { voiceId(for: $0.speaker) }
        let window = 3
        let (pieces, rate) = try await withThrowingTaskGroup(of: (Int, [Int16], Int).self, returning: ([[Int16]], Int).self) { group in
            var pieces = [[Int16]](repeating: [], count: texts.count)
            var rate = 0
            var started = 0
            while started < min(window, texts.count) {
                let index = started
                group.addTask {
                    let part = try await fetchRetrying(text: texts[index], voices: [voices[index]], timeout: timeout)
                    return (index, part.samples, part.rate)
                }
                started += 1
            }
            while let done = try await group.next() {
                pieces[done.0] = done.1
                rate = done.2
                if started < texts.count {
                    let index = started
                    group.addTask {
                        let part = try await fetchRetrying(text: texts[index], voices: [voices[index]], timeout: timeout)
                        return (index, part.samples, part.rate)
                    }
                    started += 1
                }
            }
            return (pieces, rate)
        }
        guard rate > 0 else { throw Failure(code: 0, message: "la respuesta de Fish no traia audio") }
        var joined: [Int16] = []
        var starts: [Double] = []
        var overlaps = 0
        // Donde empieza en `joined` la ultima frase puesta (para poder cortarla si la siguiente la interrumpe).
        var lastStart = 0
        var shortest = Double.greatestFiniteMagnitude
        for (index, turn) in turns.enumerated() {
            // Lo mismo que en una peticion entera: una frase larga dicha a mas de 28 caracteres por segundo es que Fish la corto.
            let characters = turn.text.replacingOccurrences(of: "<laugh>", with: "").count
            let seconds = Double(pieces[index].count) / Double(rate)
            if characters >= 60, Double(characters) / max(seconds, 0.1) > Self.maxCharactersPerSecond {
                throw Failure(code: Self.truncatedCode, message: "frase cortada (\(characters) caracteres en \(String(format: "%.1f", seconds)) s): Fish la corto")
            }
            // Sin el silencio que Fish deja alrededor de cada frase: el hueco entre locutores lo decide `pause`, no el audio.
            let piece = trimmed(leveled(pieces[index]), rate: rate)
            if index == 0 || joined.isEmpty {
                starts.append(0)
                lastStart = 0
                joined += piece
                continue
            }
            // Frase cortada con guion: se corta mientras aun suena a su nivel (sin la caida natural del final de frase) y el otro entra justo en ese punto (elegido a oido, 2026-12-15).
            if Self.endsDash(turns[index - 1].text), lastStart < joined.count {
                let cutEnd = Self.abruptEnd(Array(joined[lastStart...]), rate: rate)
                joined.removeSubrange(lastStart...)
                joined += cutEnd
                starts.append(Double(joined.count) / Double(rate))
                lastStart = joined.count
                joined += piece
                overlaps += 1
                shortest = min(shortest, 0)
                continue
            }
            let pause = Self.pause(after: turns[index - 1], before: turn, nextSeconds: Double(piece.count) / Double(rate))
            if pause >= 0 {
                joined += [Int16](repeating: 0, count: Int(pause * Double(rate)))
                starts.append(Double(joined.count) / Double(rate))
                lastStart = joined.count
                joined += piece
                shortest = min(shortest, pause)
            } else {
                // Se pisan: la frase nueva entra antes de que acabe la anterior, y la anterior baja al final (como cuando alguien te corta).
                let overlap = min(Int(-pause * Double(rate)), joined.count / 2, piece.count / 2)
                let begin = joined.count - overlap
                let cut = Self.endsCut(turns[index - 1].text)
                for offset in 0..<overlap {
                    let progress = Double(offset) / Double(max(1, overlap))
                    let fade = cut ? 1 - 0.85 * progress : 1 - 0.4 * progress
                    let mixed = Double(joined[begin + offset]) * fade + Double(piece[offset])
                    joined[begin + offset] = Int16(max(-32_768, min(32_767, mixed.rounded())))
                }
                starts.append(Double(begin) / Double(rate))
                lastStart = begin
                joined += piece[overlap...]
                overlaps += 1
                shortest = min(shortest, -Double(overlap) / Double(rate))
            }
        }
        PlaybackReport.record("radio: voz Fish por frases (\(turns.count) peticiones; \(overlaps) con solape; hueco mas corto \(String(format: "%.2f", shortest == .greatestFiniteMagnitude ? 0 : shortest)) s)")
        return RadioClip(wav: RadioAudio.wav(leveled(joined), rate: rate), seconds: Double(joined.count) / Double(rate), starts: starts.count == turns.count ? starts : nil)
    }

    /// El texto de una frase tal como se dice: sin la raya de dialogo del principio y, si la anterior quedo cortada, sin la palabra con la que el otro "repite" donde le cortaron
    /// ("o—" / "—o quedarse" se dice "o—" / "quedarse"). Solo toca la voz: el texto de la pieza queda igual.
    private static func continuation(_ text: String, after previous: String?) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let dashes = CharacterSet(charactersIn: "—–-").union(.whitespaces)
        var strippedDash = false
        while let first = result.unicodeScalars.first, dashes.contains(first) {
            if first != " " { strippedDash = true }
            result.removeFirst()
        }
        guard strippedDash, let previous, endsDash(previous) else { return result }
        let folded: (String) -> String = { $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .punctuationCharacters) }
        let before = previous.trimmingCharacters(in: .whitespacesAndNewlines).dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lastWord = before.split(separator: " ").last, let space = result.firstIndex(of: " ") else { return result }
        let firstWord = String(result[..<space])
        if !folded(firstWord).isEmpty, folded(firstWord) == folded(String(lastWord)) {
            return String(result[result.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    /// `true` si la frase acaba en guion ("—" o "-"): una interrupcion de verdad (con "…" solo se queda a medias).
    private static func endsDash(_ text: String) -> Bool {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedText.hasSuffix("—") || trimmedText.hasSuffix("-")
    }

    /// Corta una frase interrumpida mientras aun suena a su nivel (donde empieza a caer la voz, mirando los ultimos 1,2 s en trozos de 20 ms) y la apaga en 12 ms: asi se oye que
    /// le cortan, no que da paso. Misma logica que `corte_brusco` de speechify-prueba\fish-corte.py (variante "muy seco", elegida a oido). Nunca quita mas del 40 % de la frase.
    private static func abruptEnd(_ samples: [Int16], rate: Int) -> [Int16] {
        let frame = max(1, Int(0.02 * Double(rate)))
        let window = min(samples.count, Int(1.2 * Double(rate)))
        let frames = window / frame
        guard frames >= 3 else { return samples }
        let base = samples.count - window
        var rms: [Double] = []
        rms.reserveCapacity(frames)
        for i in 0..<frames {
            var sum = 0.0
            for sample in samples[(base + i * frame)..<(base + (i + 1) * frame)] {
                let value = Double(sample)
                sum += value * value
            }
            rms.append((sum / Double(frame)).squareRoot())
        }
        guard let peak = rms.max(), peak > 0 else { return samples }
        let active = rms.filter { $0 > peak * 0.1 }.sorted()
        let level = active.isEmpty ? peak : active[active.count / 2]
        guard let last = rms.lastIndex(where: { $0 >= 0.9 * level }) else { return samples }
        let end = max(Int(Double(samples.count) * 0.6), min(base + (last + 1) * frame, samples.count))
        var result = Array(samples[..<end])
        let fade = min(Int(0.012 * Double(rate)), result.count)
        if fade > 1 {
            for k in 0..<fade {
                let gain = 1.0 - Double(k) / Double(fade - 1)
                let index = result.count - fade + k
                result[index] = Int16((Double(result[index]) * gain).rounded())
            }
        }
        return result
    }

    /// `true` si la frase queda cortada a medias (acaba en "—", "-" o "…"): el otro locutor entra encima.
    private static func endsCut(_ text: String) -> Bool {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["—", "-", "…", "..."].contains { trimmedText.hasSuffix($0) }
    }

    /// El silencio (en segundos) que va entre una frase y la siguiente; un valor NEGATIVO es que la siguiente entra antes de que acabe la anterior (se pisan).
    /// Misma persona: una pausa normal de respiracion. Frase cortada: la nueva entra 0,3 s encima. Reaccion muy corta ("Ja", "Ey"): entra casi pegada. Tras una pregunta, un
    /// poco mas de aire; en lo demas, un hueco corto de conversacion.
    private static func pause(after previous: RadioTurn, before next: RadioTurn, nextSeconds: Double) -> Double {
        if previous.speaker == next.speaker { return 0.2 }
        if endsCut(previous.text) { return -0.3 }
        if nextSeconds <= 1.3 { return -0.12 }
        let text = previous.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("?") { return 0.2 }
        return 0.12
    }

    /// Quita el silencio del principio y del final de una frase (Fish deja medio segundo o mas), con un pequeño margen para que no suene a corte seco.
    private static func trimmed(_ samples: [Int16], rate: Int) -> [Int16] {
        guard !samples.isEmpty, rate > 0 else { return samples }
        let peak = samples.reduce(UInt(0)) { max($0, Int($1).magnitude) }
        guard peak > 0 else { return samples }
        let threshold = Double(peak) * 0.03
        guard let first = samples.firstIndex(where: { Double(Int($0).magnitude) > threshold }),
              let last = samples.lastIndex(where: { Double(Int($0).magnitude) > threshold }) else { return samples }
        let from = max(0, first - Int(0.03 * Double(rate)))
        let to = min(samples.count, last + 1 + Int(0.08 * Double(rate)))
        guard to > from else { return samples }
        return Array(samples[from..<to])
    }

    /// Iguala el nivel de los dos locutores de un clip: se mide cada uno donde habla (los cambios de hablante se estiman con `RadioAudio.turnStarts`) y se BAJA al mas alto
    /// hasta el nivel del mas bajo (como mucho 6 dB; nunca se sube a nadie, asi no hay recortes). Entre un hablante y otro la ganancia cambia con una rampa de 80 ms justo
    /// antes de que empiece el siguiente (en el silencio de entre los dos), para que no se oiga el salto. Si no se pueden ubicar los turnos, el clip queda como esta.
    private static func balanced(_ samples: [Int16], rate: Int, turns: [RadioTurn], order: [String]) -> [Int16] {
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

    /// Lleva cada clip al nivel de las voces de Gemini (el nivel de Fish cambia mucho de una voz a otra: de -14 a -25 LUFS en las pruebas) para que el ajuste "Nivel de
    /// voz" y la mezcla con la musica valgan igual con las dos. Se mide solo donde hay voz y no se deja que los picos pasen del 97 %.
    private static func leveled(_ samples: [Int16]) -> [Int16] {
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

    // MARK: - Errores

    private static func noteFailure(code: Int) {
        let now = Date()
        switch code {
        case 401, 403:
            coolDownUntil = now.addingTimeInterval(3_600)
        case 402:
            coolDownUntil = now.addingTimeInterval(6 * 3_600)
        case 429:
            coolDownUntil = now.addingTimeInterval(60)
        default:
            // Un fallo suelto (red, tiempo agotado) no para nada; dos seguidos, dos minutos de pausa.
            failuresInRow += 1
            if failuresInRow >= 2 {
                coolDownUntil = now.addingTimeInterval(120)
                failuresInRow = 0
            }
        }
    }

    private static func explain(_ code: Int, _ data: Data) -> String {
        let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
        switch code {
        case 401, 403:
            return "error \(code): la clave de Fish no vale o no tiene permiso"
        case 402:
            PlaybackReport.record("radio: Fish: sin saldo para el modelo \(RadioSettings.fishModel) (402): si es el gratuito, ya no lo es; prueba s3-pro en Ajustes o deja solo Gemini")
            return "error 402: sin saldo para \(RadioSettings.fishModel) (¿ya no es gratis?)"
        case 429:
            return "error 429: demasiadas peticiones a la vez (pausa de 1 minuto)"
        default:
            return "error \(code)" + (detail.map { ": \($0)" } ?? "")
        }
    }
}
