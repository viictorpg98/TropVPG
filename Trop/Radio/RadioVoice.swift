//
//  RadioVoice.swift
//  Trop
//
//  Audio de las frases de la radio con cache en el movil: el mismo texto, con las mismas voces y el mismo motor, no se vuelve a generar. Las frases
//  fijas (preguntas, rellenos, cuñas) se guardan sin caducidad. El motor principal es Fish Audio (si hay clave); si falla en un clip, ese clip se genera con
//  Gemini y se guarda con la clave de Gemini (nunca como si fuera de Fish: asi, cuando Fish vuelva, ese clip se hace de nuevo con las voces buenas). Los clips con
//  oyentes (notas de voz, llamadas) van siempre con Gemini.
//

import Foundation

enum RadioVoice {
    private enum Engine {
        case gemini
        case fish
    }

    /// El audio de unos turnos: de la cache o generado ahora (`nil` si no se puede: sin clave, sin red, tope de gasto...).
    static func clip(_ turns: [RadioTurn], style: String? = nil, fixed: Bool = false, timeout: Double = 15) async -> RadioClip? {
        await attempt(turns, style: style, fixed: fixed, timeout: timeout).clip
    }

    /// `true` si no hay voz posible por el limite diario: Gemini parado y Fish sin poder (sin clave o en pausa).
    static var exhaustedForDay: Bool {
        !FishAudio.canTry && Gemini.voiceExhaustedForDay
    }

    /// Lo mismo, pero diciendo tambien si Google se ha negado a decirlo (`blocked`): quien lo llama puede reescribir el texto mas suave.
    static func attempt(_ turns: [RadioTurn], style: String? = nil, fixed: Bool = false, timeout requested: Double = 15) async -> (clip: RadioClip?, blocked: Bool) {
        guard !turns.isEmpty else { return (nil, false) }
        let started = Date()
        // Una pieza larga tarda mas en generarse (Fish, ~0,5 s por segundo de audio; se habla a unos 15 caracteres por segundo): con 15 s fijos, Fish se cortaba a los 11 s en una
        // charla de unos 30 s de audio y Gemini, con los 6 s que quedaban, tampoco llegaba (informe 243: la charla se perdio). El plazo crece con el texto, hasta 40 s.
        let characters = turns.reduce(0) { $0 + $1.text.count }
        let timeout = max(requested, min(40, 6 + Double(characters) / 15 * 0.6))
        // Fish a veces tarda 15-25 s en empezar a contestar (informe del 14-12: desde las 14:14, 10 primeros intentos sin respuesta y 7 de 25 clips caidos a Gemini con 11 s de plazo).
        // Las piezas se preparan con 60-80 s de margen, asi que Fish espera al menos 22 s por intento.
        let fishTimeout = max(timeout * 0.75, 22)
        var fishFailed = false
        if FishAudio.isPrimary, FishAudio.handles(turns) {
            let fishKey = cacheKey(turns, style: style, engine: .fish)
            if let cached = RadioAudio.cached(key: fishKey, fixed: fixed) { return (cached, false) }
            if FishAudio.canTry {
                do {
                    // Fish usa como mucho el 75 % del plazo (una seccion larga tarda 20-30 s en generarse): si falla, a Gemini le queda al menos el 40 % para hacer el clip.
                    let generated: RadioClip
                    do {
                        generated = try await FishAudio.speech(turns, style: style, timeout: fishTimeout)
                    } catch let failure as FishAudio.Failure where failure.code == FishAudio.truncatedCode {
                        // Fish dejo parte del texto sin decir: se repite una vez (la peticion no cuesta nada) antes de recurrir a Gemini.
                        PlaybackReport.record("radio: voz Fish: audio cortado (\(failure.message)); se repite una vez")
                        generated = try await FishAudio.speech(turns, style: style, timeout: fishTimeout)
                    }
                    RadioAudio.store(generated, key: fishKey, fixed: fixed)
                    PlaybackReport.record("radio: voz Fish (\(String(format: "%.1f", Date().timeIntervalSince(started))) s para \(Int(generated.seconds.rounded())) s de audio)")
                    return (generated, false)
                } catch {
                    fishFailed = true
                    let next = RadioSettings.voiceEngine == .auto ? "; se usa Gemini" : ""
                    PlaybackReport.record("radio: voz Fish fallo (\(error.localizedDescription))\(next)")
                }
            } else {
                fishFailed = true
            }
            // "Solo Fish": sin respaldo.
            if RadioSettings.voiceEngine == .fish { return (nil, false) }
        }
        // Gemini no tiene la voz del Narrador (y solo admite dos voces por peticion): sus lineas las dice Pitirre, con un estilo grave y lento si el clip es solo del Narrador.
        let (geminiTurns, geminiStyle) = forGemini(turns, style: style)
        let key = cacheKey(geminiTurns, style: geminiStyle, engine: .gemini)
        if let cached = RadioAudio.cached(key: key, fixed: fixed) { return (cached, false) }
        let geminiTimeout = fishFailed ? max(timeout - Date().timeIntervalSince(started), max(timeout * 0.4, 12)) : timeout
        do {
            let generated: RadioClip
            do {
                generated = try await Gemini.speech(geminiTurns, style: geminiStyle, timeout: geminiTimeout)
            } catch let failure as Gemini.Failure where failure.code == -1 {
                // Sin respuesta (el tiempo se agoto o se corto la red un instante): una pieza perdida es una peticion de voz tirada, asi que se reintenta una vez.
                PlaybackReport.record("radio: voz sin respuesta; se reintenta una vez")
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                generated = try await Gemini.speech(geminiTurns, style: geminiStyle, timeout: geminiTimeout)
            }
            RadioAudio.store(generated, key: key, fixed: fixed)
            if fishFailed { PlaybackReport.record("radio: clip hecho con la voz de Gemini (respaldo)") }
            return (generated, false)
        } catch {
            PlaybackReport.record("radio: voz fallo (\(error.localizedDescription))")
            return (nil, (error as? Gemini.Failure)?.isBlocked ?? false)
        }
    }

    /// Solo lo que ya esta guardado (para no esperar red en el momento). Con Fish como motor, un clip de Gemini guardado solo vale si Fish no esta disponible ahora
    /// (si no, sonaria la voz antigua de Pitirre y Chuleta).
    static func cachedClip(_ turns: [RadioTurn], style: String? = nil, fixed: Bool = false) -> RadioClip? {
        if FishAudio.isPrimary, FishAudio.handles(turns) {
            if let cached = RadioAudio.cached(key: cacheKey(turns, style: style, engine: .fish), fixed: fixed) { return cached }
            if RadioSettings.voiceEngine == .fish || FishAudio.canTry { return nil }
        }
        let (geminiTurns, geminiStyle) = forGemini(turns, style: style)
        return RadioAudio.cached(key: cacheKey(geminiTurns, style: geminiStyle, engine: .gemini), fixed: fixed)
    }

    /// Los turnos y el estilo para Gemini: las lineas del Narrador pasan a Pitirre (sin su tono) y, si todo el clip es del Narrador, se le pide el estilo de narrador.
    private static func forGemini(_ turns: [RadioTurn], style: String?) -> (turns: [RadioTurn], style: String?) {
        guard turns.contains(where: { $0.speaker == "Narrador" }) else { return (turns, style) }
        let mapped = turns.map { $0.speaker == "Narrador" ? RadioTurn(speaker: "Pitirre", text: $0.text) : $0 }
        let onlyNarrator = turns.allSatisfy { $0.speaker == "Narrador" }
        return (mapped, style ?? (onlyNarrator ? Gemini.narratorStyle : nil))
    }

    /// Las frases sin tono (las fijas) dan la misma clave de siempre, asi las ya guardadas siguen valiendo; con tono, el tono forma parte de la clave. La clave de Fish
    /// lleva "fish2" (sube el numero si cambia como se preparan los textos) y sus voces; la de Gemini no cambia.
    private static func cacheKey(_ turns: [RadioTurn], style: String?, engine: Engine) -> String {
        let lines = turns.map { turn in
            "\(turn.speaker):\(turn.text)" + (turn.tone.map { "~\($0)" } ?? "")
        }.joined(separator: "|")
        switch engine {
        case .gemini:
            return [RadioSettings.voiceModel, RadioSettings.pitirreVoice, RadioSettings.chuletaVoice, style ?? "", lines].joined(separator: "#")
        case .fish:
            // La voz del Narrador solo entra en la clave de los clips que la llevan (asi no se invalidan los clips fijos ya guardados).
            var parts = ["fish2", RadioSettings.fishPitirreVoice, RadioSettings.fishChuletaVoice]
            if turns.contains(where: { $0.speaker == "Narrador" }) { parts.append(RadioSettings.fishNarratorVoice) }
            return (parts + [style ?? "", lines]).joined(separator: "#")
        }
    }
}
