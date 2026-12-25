//
//  RadioShapes.swift
//  Trop
//
//  Para que las piezas entre canciones no suenen siempre igual ("habla uno, habla el otro, y seguimos"): cada pieza sale de un PLAN con tres cosas que se sortean
//  y no se repiten seguidas: el PROPOSITO (de que va: chiste, repasar lo que sono, algo de la zona, una dedicatoria...), la FORMA de la conversacion (uno solo,
//  uno cuenta y el otro apenas reacciona, interrupciones, los dos de acuerdo, el dueto clasico) y la LONGITUD (de una frase de 4 segundos a casi un minuto).
//  Las formas se comprueban despues de escribir (si no se cumplen, se reintenta; al ultimo intento sale igual).
//

import Foundation

/// Como se reparte la conversacion.
enum RadioShape: CaseIterable {
    case dry, solo, listens, interrupt, agree, duo

    var instruction: String {
        switch self {
        case .dry:
            return "Habla UN solo locutor, en una frase: presenta la cancion o suelta lo que venga a cuento, como en una radio normal."
        case .solo:
            return "Habla UN solo locutor (el otro no interviene), como cuando en la radio uno coge el micro y ya."
        case .listens:
            return "Uno cuenta algo y el otro solo acompaña con alguna reaccion corta, como alguien que esta escuchando de verdad."
        case .interrupt:
            return "Una de las lineas se corta a mitad de frase (acaba en \"—\") porque el otro entra a completar o a corregir, y sigue justo ahi."
        case .agree:
            return "Los dos estan de buenas: coinciden y se suman el uno al otro."
        case .duo:
            return "Conversacion de ida y vuelta (se alternan), como dos colegas hablando."
        }
    }

    /// `nil` si los turnos cumplen la forma; si no, lo que hay que corregir.
    func problem(in turns: [RadioTurn]) -> String? {
        let speakers = Set(turns.map(\.speaker))
        switch self {
        case .dry:
            return turns.count == 1 ? nil : "debe ser UNA sola linea de un solo locutor"
        case .solo:
            return speakers.count == 1 ? nil : "debe hablar UN solo locutor (el otro no interviene)"
        case .listens:
            guard speakers.count == 2 else { return "deben intervenir los dos: uno cuenta y el otro solo reacciona" }
            var words: [String: Int] = [:]
            for turn in turns { words[turn.speaker, default: 0] += turn.text.split(separator: " ").count }
            let least = words.values.min() ?? 0
            return least <= 10 ? nil : "uno de los dos solo debe reaccionar con frases muy cortas (maximo 4 palabras cada una)"
        case .interrupt:
            let cut = turns.dropLast().contains(where: { (turn: RadioTurn) -> Bool in
                let text = turn.text.trimmingCharacters(in: .whitespaces)
                return text.hasSuffix("—") || text.hasSuffix("-") || text.hasSuffix("…") || text.hasSuffix("...")
            })
            return cut ? nil : "una de las lineas debe quedar cortada a medias (acabar en —) porque el otro entra"
        case .agree:
            return speakers.count == 2 ? nil : "deben hablar los dos"
        case .duo:
            return speakers.count == 2 && turns.count >= 2 ? nil : "deben alternarse los dos"
        }
    }
}

/// Cuanto dura la pieza.
enum RadioLength {
    case tiny, short, medium, long

    var instruction: String {
        switch self {
        case .tiny: return "UNA sola frase, unas 10 a 15 palabras (unos 5 segundos)."
        case .short: return "Dos o tres frases en total, unas 30 a 40 palabras (10 a 15 segundos)."
        case .medium: return "Unas 60 a 90 palabras en total (20 a 30 segundos), en 3 a 6 lineas."
        case .long: return "Unas 120 a 140 palabras en total (40 a 45 segundos), en 5 a 8 lineas."
        }
    }

    var maxWords: Int {
        switch self {
        case .tiny: return 18
        case .short: return 40
        case .medium: return 115
        case .long: return 170
        }
    }

    /// El minimo se mide en PALABRAS (un monologo puede venir en una sola linea).
    var minWords: Int {
        switch self {
        case .tiny: return 3
        case .short: return 10
        case .medium: return 35
        case .long: return 80
        }
    }

    var maxLines: Int {
        switch self {
        case .tiny: return 2
        case .short: return 3
        case .medium: return 7
        case .long: return 10
        }
    }

    /// Las formas que caben en esta longitud.
    var shapes: [RadioShape] {
        switch self {
        case .tiny: return [.dry]
        case .short: return [.dry, .solo, .listens, .agree, .duo]
        // Sin `.solo` en las charlas: una charla es una conversacion, no un monologo (informe del 2026-12-06).
        case .medium: return [.listens, .interrupt, .agree, .duo]
        case .long: return [.listens, .interrupt, .duo]
        }
    }

    /// Las formas que caben con picante o negro: en una corta puede hablar uno solo o los dos.
    func shapes(for level: RadioHumorLevel) -> [RadioShape] {
        guard level != .mild, self == .short else { return shapes }
        return [.solo, .listens, .agree, .duo]
    }

    /// Si ningun intento cumple la longitud, se usa el mas cercano recortado (mejor eso que dejar el paso sin voz): el tiny se queda en su primera linea y los demas
    /// pierden lineas del final mientras se pasen de palabras.
    func trimmed(_ turns: [RadioTurn]) -> [RadioTurn] {
        if self == .tiny { return Array(turns.prefix(1)) }
        var result = turns
        func count(_ list: [RadioTurn]) -> Int { list.reduce(0) { $0 + $1.text.split(separator: " ").count } }
        while result.count > 1, count(result) > maxWords { result.removeLast() }
        return result
    }

    /// `nil` si cumple; si no, lo que hay que corregir.
    func problem(words: Int, lines: Int) -> String? {
        if lines < 1 || lines > maxLines || words < minWords || words > maxWords {
            return "NO CUMPLE LA LONGITUD (\(lines) lineas, \(words) palabras). " + instruction
        }
        return nil
    }
}

/// De que va la pieza.
enum RadioPurpose {
    case banter, backAnnounce, reaction, local, dedication, question

    /// El texto del propósito (el del chiste lo pone el mazo de formatos de `RadioContent`).
    var instruction: String {
        switch self {
        case .banter:
            return ""
        case .backAnnounce:
            return "repasan lo que ACABA de sonar (titulo y artista, y el disco o el año solo si se te dan) y presentan la siguiente, como una radio normal."
        case .reaction:
            return "una reaccion espontanea a lo que acaba de sonar o a la que viene, la que tendria alguien que lo esta oyendo; si no se les ocurre nada que venga a cuento, solo presentan la siguiente."
        case .local:
            return "comentan UNA cosa de la zona usando SOLO el dato de la zona de abajo, y presentan la siguiente."
        case .dedication:
            return "dedican la cancion que viene a quien esta escuchando, hablandole directamente, con SOLO uno de sus datos reales de la lista de abajo, con cariño y sin inventar nada."
        case .question:
            return "le hacen a quien esta escuchando una pregunta cercana y concreta, hablandole directamente (sin esperar respuesta), y presentan la siguiente."
        }
    }
}

/// El plan de una pieza: proposito, forma y longitud, sorteados sin repetir lo ultimo que salio.
struct RadioBlueprint {
    let purpose: RadioPurpose
    let shape: RadioShape
    let length: RadioLength

    nonisolated(unsafe) private static var recentShapes: [RadioShape] = []
    nonisolated(unsafe) private static var lastPurpose: RadioPurpose?

    static func draw(kind: RadioPieceKind, hasPrevious: Bool, hasLocal: Bool, hasFacts: Bool, humor: RadioHumorLevel = .mild) -> RadioBlueprint {
        // Longitud: una de cada tres minis es una sola frase y el resto, algo corto; la charla, mediana o (de vez en cuando) larga.
        let length: RadioLength
        if kind == .mini {
            length = Int.random(in: 0..<100) < 33 ? .tiny : .short
        } else {
            length = Int.random(in: 0..<100) < 18 ? .long : .medium
        }
        // Proposito: el chiste pesa como mucho un 30 %; el resto, radio normal.
        var options: [(purpose: RadioPurpose, weight: Int)] = [
            (purpose: RadioPurpose.banter, weight: 30), (purpose: RadioPurpose.reaction, weight: 12), (purpose: RadioPurpose.question, weight: 10)
        ]
        if hasPrevious { options.append((purpose: RadioPurpose.backAnnounce, weight: 20)) }
        // Los datos de la zona (titulares, LaLiga) ya NO se sortean entre canciones (salian como cifras sueltas sin relacion con nada, informe del 2026-12-04): viven en las secciones.
        if hasFacts { options.append((purpose: RadioPurpose.dedication, weight: 12)) }
        if let last = lastPurpose, options.count > 1 { options.removeAll { $0.purpose == last } }
        let total = options.reduce(0) { $0 + $1.weight }
        var roll = Int.random(in: 0..<max(1, total))
        var purpose = RadioPurpose.banter
        for option in options {
            if roll < option.weight {
                purpose = option.purpose
                break
            }
            roll -= option.weight
        }
        lastPurpose = purpose
        // Forma: sin repetir las dos ultimas; el dueto clasico pesa la mitad que las demas.
        let shape = drawShape(from: length.shapes(for: humor))
        return RadioBlueprint(purpose: purpose, shape: shape, length: length)
    }

    /// Una forma de entre las permitidas, sin repetir las dos ultimas (tambien la usan las secciones).
    static func drawShape(from allowed: [RadioShape]) -> RadioShape {
        var shapes = allowed.filter { !recentShapes.suffix(2).contains($0) }
        if shapes.isEmpty { shapes = allowed }
        let weighted = shapes + shapes.filter { $0 != .duo }
        let shape = weighted.randomElement() ?? .duo
        recentShapes.append(shape)
        if recentShapes.count > 6 { recentShapes.removeFirst(recentShapes.count - 6) }
        return shape
    }
}
