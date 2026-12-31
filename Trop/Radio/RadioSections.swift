//
//  RadioSections.swift
//  Trop
//
//  Las SECCIONES de la radio (noticiero loco, el tiempo, anuncio parodia, lo mas buscado, tus 5 de la semana, un dia como hoy y los mensajes de oyentes):
//  mas largas que una charla y con su propia musiquita. Se emiten como un CORTE (la cancion se funde, suena la sintonia, la voz grita el nombre de la seccion,
//  hablan los locutores, cuña de salida y la siguiente cancion empieza desde cero), asi que no se comen ninguna cancion. Los textos salen de datos REALES
//  (titulares, tendencias, el tiempo, la Wikipedia, tu historial de escuchas): son la UNICA fuente de hechos y el modelo no puede añadir nada. La excepcion son
//  los mensajes de oyentes: son ficcion evidente (oyentes inventados). Probado antes en el PC (speechify-prueba\radio-parodia.py, voces-invitados.py).
//

import Foundation

struct RadioSectionAssets {
    let kind: RadioSectionKind
    let turns: [RadioTurn]
    let voice: RadioClip
    let shout: RadioClip?
    let bed: URL?
    let outro: RadioClip?
    /// La nota de voz del oyente (solo en los mensajes de oyentes) y el aviso de mensaje que suena al empezar y antes de ella.
    var note: RadioClip? = nil
    var noteTurns: [RadioTurn] = []
    /// La llamada en directo: lo que dicen los locutores DESPUES de que hable el oyente (si su voz falla, la seccion sale sin esto).
    var reaction: RadioClip? = nil
    var reactionTurns: [RadioTurn] = []
}

enum RadioSections {
    private static let realRules = """
    REGLAS CON DATOS REALES:
    - Los DATOS de abajo son la UNICA fuente de hechos reales. No añadas hechos, cifras, citas, lugares ni nombres que no esten en ellos.
    - No atribuyas frases ni acciones inventadas a personas con nombre ni las insultes. Si toca politica, se pica a todos por igual. Nada de bromas con muertes, accidentes, violencia ni victimas: si un dato es asi, usa otro.
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". No pongas indicaciones escenicas entre parentesis (lo lee una voz); para una risa usa la etiqueta <laugh>.
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names).
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"tema": "de que ha ido, en pocas palabras y con los nombres propios que salgan", "usados": [los numeros de los DATOS que comentan], "lineas": [{"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Reglas de los mensajes de oyentes: aqui TODO es ficcion evidente, asi que no rige "solo datos reales", pero si no inventar nada de la cancion.
    private static var listenerRules: String { listenerBase.replacingOccurrences(of: "{PUEBLOS}", with: RadioLocal.townsText) }

    private static let listenerBase = """
    REGLAS (MENSAJES DE OYENTES: todo es ficcion evidente):
    - Los oyentes y sus mensajes son INVENTADOS: nombres de pila normales y pueblos y barrios de la zona de la emisora ({PUEBLOS}), nunca famosos ni personas reales.
    - De la cancion SOLO conoces el titulo y el artista que se te dan: no inventes nada mas sobre ellos.
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Sin descripciones entre parentesis (lo lee una voz); para una risa usa <laugh>.
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names) (el oyente de la nota de voz, sin tono: habla como un oyente normal).
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"tema": "de que ha ido, en pocas palabras y con los nombres propios y el detalle que se pueda retomar", "lineas": [{"speaker": "Pitirre" o "Chuleta" o el nombre del oyente, "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Reglas de la Historia de medianoche (el relato de terror lo cuenta el Narrador; los locutores lo presentan y reaccionan). Valen igual para cualquier nivel de humor:
    /// la historia va en serio y el humor es solo de los locutores.
    private static let storyRules = """
    REGLAS (HISTORIA DE MEDIANOCHE: relato de terror INVENTADO):
    - La historia es INVENTADA, original y de terror suave y atmosferico: algo inquietante en un sitio cotidiano que se vuelve raro frase a frase y acaba con un giro o un detalle que da escalofrios. Nada de sangre, violencia grafica, torturas, suicidio, autolesiones ni daño a niños o animales. Ningun dato real, ninguna persona real ni famosos, ni marcas ni sitios reales concretos; solo nombres de pila inventados.
    - El NARRADOR (speaker "Narrador") cuenta TODA la historia SEGUIDA, en una o varias lineas consecutivas: voz grave y serena, frases cortas y claras, sin muletillas, sin humor ni guiños, sin hablar de la radio ni del estudio, sin saludar ni despedirse. Empieza directo en la historia y acaba en la ultima frase inquietante, sin moraleja ni explicar el final. Sin descripciones entre parentesis ni risas.
    - Los locutores (Pitirre y Chuleta) PRESENTAN la historia antes (nombran la Historia de medianoche y le dan paso al Narrador, sin contar nada de ella) y REACCIONAN despues a algo CONCRETO de lo que ha contado el Narrador, como dos colegas a los que se les ha puesto la piel de gallina; si algo les hace gracia, que salga solo. Los dos hablan como boricuas, de USTEDES.
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Para una risa de un locutor usa la etiqueta <laugh>.
    - Cada linea de un locutor puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Si el de siempre encaja, omite el campo. El Narrador nunca lleva tono.
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"tema": "de que ha ido la historia, en pocas palabras", "lineas": [{"speaker": "Pitirre" o "Chuleta" o "Narrador", "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Sitios cotidianos de los que puede partir una historia (solo inspiracion: el modelo puede cambiarlos; sin ellos todas las historias acaban en el mismo ascensor o el mismo faro).
    private static let storySettings = [
        "un ascensor de madrugada", "el turno de noche de una gasolinera", "un piso recien alquilado", "una carretera comarcal sin cobertura",
        "un pueblo donde todos se callan a las doce", "el chat de un grupo en el que escribe alguien que ya no esta", "un portal con una vecina nueva",
        "un parking subterraneo casi vacio", "un campamento de verano", "un hotel con casi todas las habitaciones vacias", "una videollamada con un retardo raro",
        "una aplicacion del movil que sabe demasiado", "una tienda abierta las 24 horas", "un tren nocturno", "una mudanza a una casa heredada",
        "el instituto de noche", "una radio vieja que se enciende sola", "una piscina municipal cerrada"
    ]

    /// Con humor picante o negro las secciones usan las reglas propias de `RadioHumor` (datos tal cual, pensar el chiste antes, humor juvenil, remate al final); en suave,
    /// las de siempre. La Historia de medianoche lleva siempre las suyas.
    private static func adapted(_ rules: String, guest: Bool, story: Bool = false, level: RadioHumorLevel) -> String {
        if story { return rules }
        guard let own = RadioHumor.sectionRules(for: level, listeners: guest) else { return rules }
        return own.replacingOccurrences(of: "{PUEBLOS}", with: RadioLocal.townsText) + RadioHumor.rulesNote(level)
    }

    private struct Spec {
        let instruction: String
        let data: String
        let minWords: Int
        let maxWords: Int
        let minTurns: Int
        /// Para los mensajes de oyentes: el oyente cuya nota de voz se escribe y sus limites de palabras.
        var guest: RadioGuest? = nil
        var rules: String = RadioSections.realRules
        /// Palabras de la voz del oyente (lo que se acepta y lo que se le pide al modelo al reintentar).
        var noteWords: ClosedRange<Int> = 12...60
        var noteAsk: ClosedRange<Int> = 15...45
        /// La llamada en directo: tres bloques seguidos (locutores, oyente, locutores).
        var isCall = false
        /// Mensajes de oyentes y llamada (con o sin oyente con voz): usan las reglas de oyentes y su tarjeta.
        var listeners = false
        /// La Historia de medianoche: relato inventado en tres bloques seguidos (locutores, Narrador, locutores). El bloque del Narrador es la "nota" de la seccion.
        var story = false
        /// La voz del aviso legal ("Aviso") puede cerrar la seccion con UNA linea suelta (la letra pequeña de los anuncios): es un extra, sin ella la seccion sale igual.
        var finePrint = false
        /// Los titulares tal como van numerados en los datos, para apuntar los que se cuenten (ver `RadioToldNews`).
        var news: [String] = []
    }

    /// Quita de una instruccion las duraciones y los numeros de palabras ("de unos 55 a 70 segundos", "de 15 a 45 palabras en total"): sin limites, cada seccion dura lo que le salga.
    private static func unlimited(_ text: String) -> String {
        var result = text
        for pattern in [" de unos \\d+ a \\d+ segundos", ", de \\d+ a \\d+ palabras en total", "de \\d+ a \\d+ palabras en total,? ?", " de \\d+ a \\d+ palabras"] {
            result = result.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return result
    }

    /// La llamada en directo va en tres bloques SEGUIDOS: locutores (presentan), oyente (todas sus lineas) y locutores (reaccionan, al menos 2 lineas). `nil` si no se cumple.
    private static func splitCall(_ turns: [RadioTurn]) -> (intro: [RadioTurn], reaction: [RadioTurn])? {
        var intro: [RadioTurn] = []
        var reaction: [RadioTurn] = []
        var sawGuest = false
        var afterGuest = false
        for turn in turns {
            let isHost = turn.speaker == "Pitirre" || turn.speaker == "Chuleta"
            if isHost {
                if sawGuest {
                    afterGuest = true
                    reaction.append(turn)
                } else {
                    intro.append(turn)
                }
            } else {
                if afterGuest { return nil }
                sawGuest = true
            }
        }
        guard sawGuest, !intro.isEmpty, reaction.count >= 2 else { return nil }
        return (intro: intro, reaction: reaction)
    }

    private static let hoyDayKey = "radio.hoyDay"
    private static let hoyLinesKey = "radio.hoyLines"

    private static func hoyStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    /// Los hechos de "un dia como hoy" que ya se ofrecieron HOY.
    private static func usedHoyLines() -> [String] {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: hoyDayKey) == hoyStamp() else { return [] }
        return defaults.stringArray(forKey: hoyLinesKey) ?? []
    }

    private static func markHoyLines(_ lines: [String]) {
        let defaults = UserDefaults.standard
        defaults.set(hoyStamp(), forKey: hoyDayKey)
        defaults.set(usedHoyLines() + lines, forKey: hoyLinesKey)
    }

    private static func numbered(_ list: [String]) -> String {
        list.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }

    private static func byArtist(_ song: SongItem) -> String {
        RadioSpeech.byArtist(song)
    }

    /// Lo que aun no se ha contado de `pool` (si quedan menos de `minimum`, se completa con lo contado hace mas tiempo), con una linea en el informe.
    private static func untold(_ pool: [String], minimum: Int) -> [String] {
        let result = RadioToldNews.fresh(pool, minimum: minimum)
        if result.dropped > 0 { PlaybackReport.record("radio: \(result.dropped) titulares ya contados se quedan fuera (de \(pool.count))") }
        return result.lines
    }

    /// Lo que pide cada seccion y con que datos; `nil` si no hay datos suficientes para esa seccion.
    private static func spec(for kind: RadioSectionKind, world: RadioWorldData?, top: [String]?, next: SongItem?, guest: RadioGuest?, card: RadioListenerCard?) -> Spec? {
        switch kind {
        case .noticiero:
            guard let world, world.headlines.count >= 6 else { return nil }
            // Los titulares locales (marcados "[Local: ciudad]") siempre entran: la emisora es de alli.
            let local = world.headlines.filter { $0.hasPrefix("[Local") }
            // Con la seccion de tecnologia activa, los titulares de Xataka se dejan para ella (para que la misma noticia no salga dos veces).
            let allNational = world.headlines.filter { !$0.hasPrefix("[Local") }
            let nonTech = allNational.filter { !$0.hasPrefix("[Xataka]") }
            let national = RadioSettings.enabledSections.contains(.tecnologia) && nonTech.count >= 8 ? nonTech : allNational
            let pool = Array(untold(local, minimum: 1).shuffled().prefix(3)) + Array(untold(national, minimum: 8).shuffled().prefix(14))
            let list = pool.shuffled()
            return Spec(
                instruction: "Haz un NOTICIERO LOCO de unos 55 a 70 segundos: los dos locutores comentan 5 de estos titulares (los mas graciosos o absurdos), dando a cada uno su momento y su reaccion, con humor y picandose entre si. Si hay titulares marcados [Local: ciudad], comenta al menos uno como vecinos de esa ciudad (pueden venir en catalan: cuentalos en español con naturalidad, sin inventar nada). Cita cada titular de forma natural, sin leerlo entero. Cierra devolviendo a la musica.",
                data: numbered(list), minWords: 120, maxWords: 190, minTurns: 9, news: list
            )
        case .tiempo:
            guard let weather = world?.weather else { return nil }
            let text = "\(weather.city) ahora: \(Int(weather.now.rounded())) grados, \(weather.text). Hoy: maxima \(Int(weather.max.rounded())), minima \(Int(weather.min.rounded())), probabilidad de lluvia \(weather.rain)%."
            return Spec(
                instruction: "Haz la seccion del TIEMPO de unos 15 a 20 segundos con el tiempo de hoy en \(weather.city), con humor y mirando el clima cada uno con sus ojos. Cierra devolviendo a la musica.",
                data: text, minWords: 35, maxWords: 65, minTurns: 3
            )
        case .anuncios:
            guard let world else { return nil }
            let base = Array(untold(world.headlines, minimum: 6).shuffled().prefix(6)) + untold(world.trends.map { "[Tendencia] \($0)" }, minimum: 4).shuffled().prefix(6)
            guard base.count >= 4 else { return nil }
            return Spec(
                instruction: "Haz un ANUNCIO PARODIA de radio de unos 25 a 30 segundos: una marca o cadena REAL muy conocida en España pero con el NOMBRE ALTERADO (cambia letras o juega con el nombre) de modo que se reconozca claramente a quien parodia; un producto o servicio absurdo ligado a una de estas noticias o tendencias de hoy. No afirmes nada real malo de la empresa (nada de fraudes, defectos ni escandalos): es absurdo evidente. Acaba con un eslogan y devuelve a la musica. Si el anuncio lleva LETRA PEQUEÑA (el remate clasico: una condicion absurda o siniestra, leida a toda prisa), NO la dicen los locutores: la lee un tercer personaje, la voz del aviso legal (speaker \"Aviso\", rapida y sin ninguna emocion), en UNA sola linea de 12 a 40 palabras que va SIEMPRE la ultima, despues del eslogan; los locutores no hablan despues de ella ni la comentan. No hace falta que todos los anuncios la lleven.",
                data: numbered(base), minWords: 45, maxWords: 100, minTurns: 4, finePrint: true, news: base
            )
        case .top5:
            guard let top, top.count >= 3 else { return nil }
            return Spec(
                instruction: "Haz MIS 5 DE LA SEMANA de unos 25 a 35 segundos: una cuenta atras de lo que esta persona MAS ha escuchado esta semana en su movil (los DATOS de abajo, ya ordenados del puesto 1 al \(top.count): empieza por el ultimo y acaba en el puesto 1). Comenta cada puesto en una frase, diciendo titulo y artista, y vacilale con cariño, hablandole directamente, por las veces que la ha puesto. No inventes nada mas sobre las canciones ni sobre la persona. Cierra devolviendo a la musica.",
                data: top.joined(separator: "\n"), minWords: 55, maxWords: 115, minTurns: 5
            )
        case .hoy:
            guard let world else { return nil }
            // Los hechos que ya salieron HOY no vuelven (si no quedan 4, esta seccion no sale mas hoy); los de 1995 en adelante van primero (los mas conocidos).
            let events = RadioWorld.onThisDayToday(world).filter { !usedHoyLines().contains($0) }
            guard events.count >= 4 else { return nil }
            let recent = events.filter { (Int($0.prefix(4)) ?? 0) >= 1995 }
            let shown = Array((recent.count >= 4 ? recent : events).shuffled().prefix(6))
            markHoyLines(shown)
            return Spec(
                instruction: "Haz UN DIA COMO HOY de unos 20 a 25 segundos: los locutores comentan 2 de estos hechos que ocurrieron un dia como hoy (los 2 mas conocidos o mas cercanos a la vida de hoy: musica, cine, deporte, tecnologia; di el año tal cual viene), en una frase clara cada uno y como dos colegas en un bar, sin dar una clase de historia, sin inventar ni causas, ni consecuencias, ni personas, ni detalles que no esten en el dato. Cierra devolviendo a la musica.",
                data: numbered(shown), minWords: 45, maxWords: 90, minTurns: 3
            )
        case .deportes:
            // Tambien se filtra lo ya guardado (el mundo se reutiliza durante horas): un titular de juicios o lesiones bajado antes no vuelve a salir.
            let sports = (world?.sports ?? []).filter { !RadioWorld.isSportsNoise($0) }
            guard sports.count >= 6 else { return nil }
            let favorites = RadioSettings.sportsTopics.joined(separator: ", ")
            let list = untold(sports, minimum: 6).shuffled()
            return Spec(
                instruction: "Haz EL RINCON DEPORTIVO de unos 55 a 70 segundos: los locutores comentan 5 de estos titulares de deporte de hoy (los mas importantes o graciosos), con humor de vestuario y picandose entre si. Mezcla deporte y LaLiga en general con, como mucho, DOS titulares de los temas favoritos de quien escucha (los marcados 'Tu tema'; sus temas son: \(favorites)) y solo si de verdad son destacados (un resultado, un partido importante, una polemica); si no lo son, no los metas. La Chuleta comparte los gustos de quien escucha (si entre sus temas hay un equipo, es de ese equipo) y El Pitirre la pica con cariño siendo de un equipo rival cualquiera. Las lineas marcadas 'Dato LaLiga' son datos exactos (clasificacion y, del equipo de quien escucha, su posicion, su ultimo partido y el proximo): usalos con naturalidad si encajan (por ejemplo, su posicion o con quien juega a continuacion), tal cual. Cita marcadores y datos solo tal cual vienen; un resultado se cuenta con el GANADOR primero (\"el Barça ganó 4-0 al Betis\", \"empataron 1-1\"), nunca al reves, y sin decidir tu quien gano si el dato no lo dice. Nada de burlas personales a jugadores ni arbitros con nombre, nada de lesiones (ni reales ni hipoteticas, y menos de alguien con nombre), desgracias ni apuestas. Cierra devolviendo a la musica.",
                data: numbered(list), minWords: 120, maxWords: 190, minTurns: 8, news: list
            )
        case .tecnologia:
            guard let tech = world?.tech, tech.count >= 5 else { return nil }
            let list = Array(untold(tech, minimum: 5).shuffled().prefix(10))
            return Spec(
                instruction: "Haz la seccion de TECNOLOGIA Y VIDEOJUEGOS de unos 40 a 50 segundos: los locutores comentan 4 de estos titulares (los mas llamativos o absurdos; mezcla tecnologia y videojuegos), como dos frikis en el estudio picandose entre si. Cuenta cada titular de forma clara, sin leerlo entero, y no inventes nada mas sobre productos, empresas, juegos ni precios. Cierra devolviendo a la musica.",
                data: numbered(list), minWords: 90, maxWords: 150, minTurns: 7, news: list
            )
        case .medianoche:
            let setting = storySettings.randomElement() ?? storySettings[0]
            return Spec(
                instruction: "Haz la HISTORIA DE MEDIANOCHE de unos 60 a 80 segundos: un relato de terror corto, INVENTADO y original que cuenta el NARRADOR (speaker \"Narrador\"), una voz grave y serena. Va en TRES BLOQUES, EN ESTE ORDEN: (1) Los dos locutores presentan la historia en 3 o 4 lineas cortas, como un espacio fijo de la emisora: dicen que es la Historia de medianoche y que la cuenta el Narrador, con teatro (bajan la voz, se vacilan, se hacen los valientes), SIN contar nada de ella, y la ultima linea le da paso al Narrador por su nombre. (2) El NARRADOR cuenta TODA la historia SEGUIDA, sin que nadie le interrumpa, de 60 a 100 palabras en total: arranca directo en la historia, la inquietud crece frase a frase y acaba en una ultima frase que da escalofrios (sin moraleja ni explicar el final). (3) Los locutores REACCIONAN en 2 a 4 lineas a algo concreto de lo que ha contado, como dos colegas a los que se les ha puesto la piel de gallina (un miedo mal disimulado, una pulla entre ellos; si algo les hace gracia, que salga solo), y devuelven a la musica. El Narrador NO vuelve a hablar despues de los locutores.",
                data: "Punto de partida, solo para inspirarte (cambialo si se te ocurre algo mejor y no repitas ninguna historia anterior): \(setting).",
                minWords: 40, maxWords: 100, minTurns: 5, rules: storyRules, noteWords: 45...125, noteAsk: 60...100, story: true
            )
        case .llamada:
            guard let guest, let next, let card else { return nil }
            let short = card.format == .short
            return Spec(
                instruction: card.instruction(guest: guest),
                data: "La cancion que suena a continuacion (la que pide el oyente): «\(RadioSpeech.title(of: next))»\(byArtist(next)).",
                minWords: short ? 45 : 55, maxWords: short ? 120 : 130, minTurns: 6, guest: guest, rules: listenerRules,
                noteWords: short ? 14...60 : 30...100, noteAsk: short ? 20...40 : 40...80, isCall: true, listeners: true
            )
        case .whatsapp:
            guard let next, let card else { return nil }
            let data = "La cancion que suena a continuacion (\(card.format == .messages ? "la que presentan los locutores al final" : "la de la nota de voz")): «\(RadioSpeech.title(of: next))»\(byArtist(next))."
            switch card.format {
            case .messages:
                return Spec(
                    instruction: card.instruction(guest: nil), data: data,
                    minWords: 70, maxWords: 135, minTurns: 6, guest: nil, rules: listenerRules, listeners: true
                )
            case .reacted:
                guard let guest else { return nil }
                return Spec(
                    instruction: card.instruction(guest: guest), data: data,
                    minWords: 45, maxWords: 105, minTurns: 4, guest: guest, rules: listenerRules, noteWords: 12...60, noteAsk: 15...45, isCall: true, listeners: true
                )
            default:
                guard let guest else { return nil }
                return Spec(
                    instruction: card.instruction(guest: guest), data: data,
                    minWords: 45, maxWords: 95, minTurns: 3, guest: guest, rules: listenerRules, listeners: true
                )
            }
        }
    }

    /// Las formas de conversacion que van con cada seccion (un anuncio puede ser un solo locutor; un noticiero, no).
    private static func allowedShapes(for kind: RadioSectionKind) -> [RadioShape] {
        switch kind {
        case .noticiero: return [.duo, .listens, .interrupt, .agree]
        case .tiempo: return [.solo, .listens, .duo, .agree]
        case .anuncios: return [.solo, .duo, .interrupt]
        case .top5: return [.solo, .duo, .listens]
        case .hoy: return [.solo, .listens, .agree, .duo]
        case .whatsapp: return [.duo, .agree, .interrupt]
        case .deportes: return [.duo, .listens, .interrupt, .agree]
        case .tecnologia: return [.duo, .listens, .interrupt, .agree]
        case .medianoche: return [.duo, .agree]
        case .llamada: return [.duo, .agree, .interrupt]
        }
    }

    /// Prepara todo lo de una seccion: el texto, la voz (varios segundos de audio), el grito de entrada, la musiquita y la cuña de salida. `nil` si falta
    /// lo imprescindible (datos, texto o voz); sin musiquita o cuña, la seccion sale igual. `next` es la cancion que viene (para los mensajes de oyentes).
    /// `humor`: solo para reescribir en suave una seccion que Google ha bloqueado; normalmente es el nivel elegido en Ajustes.
    static func make(kind: RadioSectionKind, next: SongItem? = nil, playing: String? = nil, humor: RadioHumorLevel? = nil) async -> RadioSectionAssets? {
        let level = humor ?? RadioHumor.current
        let world = await RadioWorld.snapshot()
        var top: [String]?
        // Tu top 5 sale de tu historial: va con "La radio recuerda" (con la memoria apagada, esta seccion se salta).
        if kind == .top5, RadioSettings.memoryEnabled { top = await RadioSongFacts.weeklyTop() }
        // Mensajes de oyentes y llamada: la app sortea la TARJETA (formato, motivo, destinatario, como empieza y como acaba, registro, gancho...) antes de escribir nada,
        // evitando lo de las secciones anteriores; el modelo solo la escribe (ver `RadioListenerCards`).
        var guest: RadioGuest?
        var card: RadioListenerCard?
        if kind == .whatsapp || kind == .llamada {
            let format = RadioListenerCards.format(for: kind)
            if RadioListenerCards.needsGuest(format) { guest = RadioGuestPool.pick() }
            let drawn = RadioListenerCards.draw(kind: kind, format: format, guest: guest, playing: playing)
            card = drawn
            PlaybackReport.record("radio: tarjeta de oyentes: " + drawn.summary)
        }
        guard let spec = spec(for: kind, world: world, top: top, next: next, guest: guest, card: card) else { return nil }
        let songWords = Set(RadioListenerCards.words((next?.title ?? "") + " " + (next.map { byArtist($0) } ?? "")))
        var notice = ""
        var hostTurns: [RadioTurn] = []
        var noteTurns: [RadioTurn] = []
        var fallbackHosts: [RadioTurn] = []
        var fallbackNote: [RadioTurn] = []
        var reactionTurns: [RadioTurn] = []
        var fallbackReaction: [RadioTurn] = []
        // Lo que dice el propio modelo de la seccion: de que ha ido (para retomarlo) y que datos ha usado (para no volver a contarlos).
        var topic: String?
        var usedNews: [Int] = []
        let starter = Bool.random() ? "Pitirre" : "Chuleta"
        // Un dia señalado se cuenta solo en una de cada tres (si no, lo comentan en todo).
        let specialDay = Int.random(in: 0..<3) == 0 ? RadioSpeech.specialDay(Date()) : nil
        // Con "nota" (la del oyente o el relato del Narrador), las lineas de los locutores son una menos.
        let expectsNote = spec.guest != nil || spec.story
        // Tres bloques seguidos: locutores, nota (oyente o Narrador) y locutores.
        let threeBlocks = spec.isCall || spec.story
        let noteName = spec.guest?.name ?? "el Narrador"
        // Quien puede hablar ademas de los dos locutores: el oyente de la seccion o el Narrador.
        var extraSpeakers: [String] = []
        if let guest = spec.guest {
            extraSpeakers = [guest.name]
        } else if spec.story {
            extraSpeakers = ["Narrador"]
        } else if spec.finePrint {
            extraSpeakers = ["Aviso"]
        }
        // Con picante o negro, las secciones las escribe el modelo del humor (con un reintento y, si no responde, el de siempre: ver `RadioContent.humorText`).
        let strong = level != .mild
        // Los datos reales son la unica fuente de hechos; en la Historia de medianoche solo hay un punto de partida inventado.
        let dataHeader: String
        if spec.story {
            dataHeader = "\n\nPUNTO DE PARTIDA:\n"
        } else if spec.guest == nil && !spec.listeners {
            dataHeader = "\n\nDATOS REALES DE HOY (unica fuente de hechos):\n"
        } else {
            dataHeader = "\n\nDATOS DE HOY (unica fuente de hechos):\n"
        }
        for attempt in 0..<2 {
            var prompt = unlimited(spec.instruction) + RadioHumor.sectionTone(kind, level: level)
            prompt += dataHeader + spec.data
            if !spec.story {
                prompt += "\nEMPIEZA: \(starter)."
                if let specialDay { prompt += "\n\(specialDay) (pueden comentarlo si viene a cuento)." }
            }
            prompt += RadioNotebook.promptBlock() + notice
            let json: String
            do {
                json = try await RadioContent.humorText(
                    system: RadioContent.fichaWith(humor: level) + "\n\n" + adapted(spec.rules, guest: spec.listeners, story: spec.story, level: level), prompt: prompt,
                    temperature: level == .mild ? 1.1 : 1.0, strong: strong, strongTimeout: 35, timeout: 20, label: "seccion \(kind.name)"
                )
            } catch let failure as Gemini.Failure where failure.isBlocked && level != .mild {
                PlaybackReport.record("radio: seccion \(kind.name) bloqueada por Google con humor \(RadioHumor.name(level)); se reescribe en suave")
                return await make(kind: kind, next: next, playing: playing, humor: .mild)
            } catch {
                break
            }
            let turns = RadioContent.parseTurns(json, allowing: extraSpeakers)
            let hosts = turns.filter { $0.speaker == "Pitirre" || $0.speaker == "Chuleta" }
            let note = turns.filter { $0.speaker != "Pitirre" && $0.speaker != "Chuleta" }
            let words = hosts.reduce(0) { $0 + $1.text.split(separator: " ").count }
            let noteWords = note.reduce(0) { $0 + $1.text.split(separator: " ").count }
            // SIN LIMITES (2026-12-15): ni palabras, ni comida, ni muletillas, ni insultos, ni forma, ni tarjeta. Solo la estructura que necesita la voz: locutores, la nota del
            // oyente o del Narrador cuando toca (la letra pequeña de los anuncios es opcional) y, en la llamada y la historia, los tres bloques seguidos.
            let noteOK: Bool
            if expectsNote {
                noteOK = !note.isEmpty
            } else if spec.finePrint {
                noteOK = true
            } else {
                noteOK = note.isEmpty
            }
            let call = threeBlocks ? splitCall(turns) : nil
            let structureOK = !hosts.isEmpty && noteOK && (!threeBlocks || call != nil)
            if structureOK {
                hostTurns = call?.intro ?? hosts
                noteTurns = note
                reactionTurns = call?.reaction ?? []
                topic = RadioContent.parseTopic(json)
                usedNews = RadioContent.parseUsed(json)
                break
            }
            PlaybackReport.record("radio: seccion \(kind.name) se reescribe (intento \(attempt + 1)): estructura (\(words) palabras en \(hosts.count) lineas; nota \(noteWords))")
            var text = "\n\nTU INTENTO ANTERIOR NO SIRVE (\(hosts.count) lineas de los locutores"
            if expectsNote { text += ", \(note.count) lineas de \(noteName)" }
            text += ")."
            if threeBlocks && call == nil {
                if spec.story {
                    text += " LA HISTORIA TIENE QUE IR EN TRES BLOQUES SEGUIDOS: primero los locutores presentandola, luego el Narrador con TODAS sus lineas seguidas (sin que nadie lo interrumpa) y por ultimo los locutores reaccionando (al menos 2 lineas)."
                } else {
                    text += " ESTA SECCION TIENE QUE IR EN TRES BLOQUES SEGUIDOS: primero los locutores, luego el oyente con TODAS sus lineas seguidas (sin que nadie lo interrumpa) y por ultimo los locutores reaccionando (al menos 2 lineas)."
                }
            }
            notice = text
        }
        if hostTurns.isEmpty, !fallbackHosts.isEmpty {
            hostTurns = fallbackHosts
            noteTurns = fallbackNote
            reactionTurns = fallbackReaction
        }
        guard !hostTurns.isEmpty else { return nil }
        // El grito de entrada se escribe y se dice NUEVO cada vez, a la vez que el resto (si no sale, la seccion entra solo con su musiquita).
        // Cada seccion entra con su CARETA fija (cortinilla de emisora: la misma frase cada vez, solo voz, dos variantes); si falta el archivo, con un grito nuevo como antes.
        let careta = RadioSounds.careta(for: kind)
        let shoutTask = Task { () -> RadioClip? in
            if let careta { return careta }
            return await RadioIdent.make(.section(kind))
        }
        var note: RadioClip?
        if expectsNote || (spec.finePrint && !noteTurns.isEmpty) {
            // La nota de voz va PRIMERO: es lo mas arriesgado (otra voz) y sin ella la seccion no tiene sentido (los locutores ya la habrian anunciado); asi,
            // si falla, no se gasta la peticion de voz de los locutores.
            guard !noteTurns.isEmpty else { return nil }
            let noteStyle = kind == .llamada ? spec.guest.map { RadioGuestPool.liveStyle(for: $0) } : nil
            let madeNote = await RadioVoice.attempt(noteTurns, style: noteStyle, timeout: 25)
            if madeNote.blocked, level != .mild {
                PlaybackReport.record("radio: la voz de Google ha bloqueado la seccion \(kind.name) con humor \(RadioHumor.name(level)); se reescribe en suave")
                return await make(kind: kind, next: next, playing: playing, humor: .mild)
            }
            if let made = madeNote.clip {
                // La nota de un oyente suena a audio de WhatsApp (sin graves ni agudos, comprimida), no a estudio; el Narrador y la letra pequeña suenan limpios.
                note = spec.guest != nil ? RadioPhoneFilter.apply(made) : made
            } else if spec.finePrint && !expectsNote {
                // La letra pequeña es un extra: sin su voz el anuncio sale igual, sin ella.
                noteTurns = []
            } else {
                return nil
            }
        }
        // La reaccion de la llamada se genera a la vez que la introduccion (si su voz falla, la seccion sale sin ella).
        let reactionCopy = reactionTurns
        let reactionTask: Task<(clip: RadioClip?, blocked: Bool), Never>? = reactionCopy.isEmpty ? nil : Task { await RadioVoice.attempt(reactionCopy, timeout: 45) }
        let madeVoice = await RadioVoice.attempt(hostTurns, timeout: 45)
        let madeReaction = await reactionTask?.value
        if madeVoice.blocked || madeReaction?.blocked == true, level != .mild {
            PlaybackReport.record("radio: la voz de Google ha bloqueado la seccion \(kind.name) con humor \(RadioHumor.name(level)); se reescribe en suave")
            return await make(kind: kind, next: next, playing: playing, humor: .mild)
        }
        guard let voice = madeVoice.clip else { return nil }
        RadioHistory.add(hostTurns + noteTurns + reactionTurns)
        if let card { RadioListenerCards.record(kind: kind, card: card, note: noteTurns) }
        // Con la seccion ya lista, se crea (en segundo plano) una voz nueva para el banco de oyentes.
        Task { await RadioGuestPool.replenish() }
        RadioNotebook.add("la seccion de \(kind.name)" + (topic.map { ": " + $0 } ?? ""))
        if !spec.news.isEmpty { RadioToldNews.mark(spec.news, used: usedNews, script: hostTurns.map(\.text).joined(separator: " ")) }
        var assets = RadioSectionAssets(
            kind: kind, turns: hostTurns, voice: voice, shout: await shoutTask.value, bed: RadioSounds.bed(for: kind), outro: nil
        )
        assets.note = note
        assets.noteTurns = noteTurns
        if let reactionClip = madeReaction?.clip {
            assets.reaction = reactionClip
            assets.reactionTurns = reactionTurns
        }
        return assets
    }
}

/// Los titulares que las secciones ya contaron en los ultimos dias, para que no vuelvan: ni el mismo ni la misma noticia contada por otro medio (el fichaje de
/// Nike salio tres veces en tres horas). Todo local en el movil.
enum RadioToldNews {
    private struct Told: Codable {
        let line: String
        let date: Date
    }

    private static let key = "radio.toldNews.v1"
    private static let keepSeconds: TimeInterval = 4 * 86_400
    private static let common: Set<String> = [
        "para", "como", "pero", "este", "esta", "estos", "estas", "tras", "sobre", "desde", "hasta", "entre", "contra", "despues", "antes", "cuando", "donde",
        "porque", "nuevo", "nueva", "anos", "tiene", "sera", "segun", "todo", "toda", "todos", "todas", "tema", "local", "dato"
    ]

    private static func load() -> [Told] {
        guard let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode([Told].self, from: data) else { return [] }
        let limit = Date().addingTimeInterval(-keepSeconds)
        return saved.filter { $0.date > limit }
    }

    /// Las palabras con peso de un titular (sin la etiqueta "[Xataka]" del principio).
    private static func words(_ line: String) -> Set<String> {
        let body = line.replacingOccurrences(of: "^\\[[^\\]]*\\]\\s*", with: "", options: .regularExpression)
        let folded = body.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_ES"))
        return Set(folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 4 && !common.contains($0) })
    }

    private static func sameStory(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        // Los datos de LaLiga se parecen mucho de una jornada a otra: solo cuentan como contados si son identicos.
        if a.hasPrefix("[Dato") || b.hasPrefix("[Dato") { return false }
        let first = words(a)
        let second = words(b)
        let shared = first.intersection(second).count
        return shared >= 3 && shared * 2 >= min(first.count, second.count)
    }

    /// Los de `pool` sin contar; si quedan menos de `minimum`, se completa con los contados hace mas tiempo (una seccion no se queda sin datos).
    static func fresh(_ pool: [String], minimum: Int) -> (lines: [String], dropped: Int) {
        let told = load()
        var lines: [String] = []
        var old: [(line: String, date: Date)] = []
        for line in pool {
            if let found = told.last(where: { sameStory($0.line, line) }) {
                old.append((line: line, date: found.date))
            } else {
                lines.append(line)
            }
        }
        let missing = minimum - lines.count
        if missing > 0 { lines += old.sorted { $0.date < $1.date }.prefix(missing).map { $0.line } }
        return (lines: lines, dropped: pool.count - lines.count)
    }

    /// Apunta lo contado: los numeros que da el modelo en "usados" y, si no los da, los titulares cuyas palabras salen en el guion.
    static func mark(_ shown: [String], used: [Int], script: String) {
        var lines = used.compactMap { shown.indices.contains($0 - 1) ? shown[$0 - 1] : nil }
        if lines.isEmpty {
            let spoken = words(script)
            lines = shown.filter { words($0).intersection(spoken).count >= 2 }
        }
        guard !lines.isEmpty else { return }
        let now = Date()
        let saved = load() + lines.map { Told(line: $0, date: now) }
        if let data = try? JSONEncoder().encode(Array(saved.suffix(200))) { UserDefaults.standard.set(data, forKey: key) }
        PlaybackReport.record("radio: apuntados como contados \(lines.count) titulares")
    }
}
