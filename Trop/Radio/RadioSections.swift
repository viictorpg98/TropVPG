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
    REGLAS CON DATOS REALES (muy importantes):
    - Los DATOS de abajo son la UNICA fuente de hechos reales. No añadas hechos, cifras, citas, lugares ni nombres que no esten en ellos.
    - No atribuyas frases ni acciones inventadas a personas con nombre. El humor va sobre la situacion, lo absurdo o la reaccion de los locutores; no inventa que alguien haya dicho o hecho algo.
    - Sin insultos a personas. Si toca politica, trato equilibrado: se pica a todos por igual o al circo de la campaña, sin favorecer ni atacar a un partido.
    - Nada de bromas con muertes, accidentes, violencia ni victimas: si un dato es asi, usa otro.
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme" (no hace falta nombrarla en cada frase). Si no estas seguro de algo, no lo digas.
    - Suena a gente real hablando: frases cortas (maximo 18 palabras), alguna duda o muletilla leve. Sin descripciones entre parentesis; para una risa usa la etiqueta <laugh> (maximo dos).
    - Lo que dicen suena natural, como en una conversacion de verdad (reaccionan a lo que dice el otro, no recitan), con el tono de dos locutores de radio, el mas natural en cada momento. La jerga puertorriqueña es un condimento escaso: como mucho una expresion en toda la seccion, nunca la misma que en piezas anteriores y nunca para cerrar. Prohibido decir "wepa".
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Pon el tono con el que la diria un locutor de radio en ese momento, el mas natural (si el de siempre del personaje encaja, omite el campo); susurro, grito e incredulo solo cuando el contenido lo pida de verdad.
    - Responde SOLO con un JSON, sin texto antes ni despues: una lista de objetos {"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}.
    """

    /// Reglas de los mensajes de oyentes: aqui TODO es ficcion evidente, asi que no rige "solo datos reales", pero si no inventar nada de la cancion.
    private static var listenerRules: String { listenerBase.replacingOccurrences(of: "{PUEBLOS}", with: RadioLocal.townsText) }

    private static let listenerBase = """
    REGLAS (MENSAJES DE OYENTES: todo es ficcion evidente):
    - Los oyentes y sus mensajes son INVENTADOS: nombres de pila normales y pueblos y barrios de la zona de la emisora ({PUEBLOS}), nunca famosos ni personas reales. Peticiones y saludos cotidianos, cariñosos y creibles (un cumpleaños, un dia duro, una apuesta entre amigos...).
    - De la cancion SOLO conoces el titulo y el artista que se te dan: no inventes nada mas sobre ellos.
    - Nada de comida, bebida ni cocina. Sin insultos, politica ni marcas comerciales. Sin descripciones entre parentesis; para una risa usa <laugh> (maximo dos).
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Frases cortas (maximo 18 palabras).
    - Lo que dicen suena natural, como en una conversacion de verdad, con el tono de dos locutores de radio. La jerga puertorriqueña casi nunca, y nunca para cerrar. Prohibido decir "wepa".
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Pon el tono mas natural para ese momento (el oyente de la nota de voz, sin tono: habla como un oyente normal); si el de siempre encaja, omite el campo; susurro, grito e incredulo solo cuando el contenido lo pida de verdad.
    - Responde SOLO con un JSON, sin texto antes ni despues: una lista de objetos {"speaker": "Pitirre" o "Chuleta" o el nombre del oyente, "text": "...", "tono": "..." (opcional)}.
    """

    /// Reglas del horoscopo absurdo (todo es parodia evidente, sin datos reales).
    private static let fictionRules = """
    REGLAS (HOROSCOPO ABSURDO: todo es parodia evidente):
    - Las predicciones son INVENTADAS, absurdas, cotidianas y muy concretas (una cifra, un objeto, una situacion ridicula) y se complican frase a frase. Ningun dato real, ninguna persona real ni famosos.
    - Nada de salud, enfermedades, muerte, dinero serio ni consejos serios. Nada de comida, bebida ni cocina. Sin politica ni marcas comerciales reales.
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Frases cortas (maximo 18 palabras). Sin descripciones entre parentesis; para una risa usa <laugh> (maximo dos).
    - Lo que dicen suena natural, como dos locutores de radio leyendo un horoscopo con mucha seriedad; los locutores son boricuas y hablan de ustedes. La jerga puertorriqueña casi nunca, y nunca para cerrar. Prohibido decir "wepa".
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Si el de siempre encaja, omite el campo; susurro, grito e incredulo solo cuando el contenido lo pida de verdad.
    - Responde SOLO con un JSON, sin texto antes ni despues: una lista de objetos {"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}.
    """

    /// Con humor picante o negro las secciones usan las reglas propias de `RadioHumor` (datos tal cual, pensar el chiste antes, humor juvenil, remate al final); en suave,
    /// las de siempre.
    private static func adapted(_ rules: String, guest: Bool, fiction: Bool = false, level: RadioHumorLevel) -> String {
        if fiction { return level == .mild ? rules : RadioHumor.fictionText(for: level) + RadioHumor.rulesNote(level) }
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
        /// Parodia sin datos reales (el horoscopo absurdo): rigen las reglas de ficcion.
        var fiction = false
    }

    private static let horoscopeKey = "radio.horoscopeSigns"

    /// Tres signos al azar para el horoscopo, distintos de los de la ultima vez.
    private static func horoscopeSigns() -> [String] {
        let all = ["Aries", "Tauro", "Géminis", "Cáncer", "Leo", "Virgo", "Libra", "Escorpio", "Sagitario", "Capricornio", "Acuario", "Piscis"]
        let last = UserDefaults.standard.stringArray(forKey: horoscopeKey) ?? []
        let picked = Array(all.filter { !last.contains($0) }.shuffled().prefix(3))
        UserDefaults.standard.set(picked, forKey: horoscopeKey)
        return picked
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
        song.artistNamesDisplay.isEmpty ? "" : " de \(song.artistNamesDisplay)"
    }

    /// Lo que pide cada seccion y con que datos; `nil` si no hay datos suficientes para esa seccion.
    private static func spec(for kind: RadioSectionKind, world: RadioWorldData?, top: [String]?, next: SongItem?, guest: RadioGuest?) -> Spec? {
        switch kind {
        case .noticiero:
            guard let world, world.headlines.count >= 6 else { return nil }
            // Los titulares locales (marcados "[Local: ciudad]") siempre entran: la emisora es de alli.
            let local = world.headlines.filter { $0.hasPrefix("[Local") }
            // Con la seccion de tecnologia activa, los titulares de Xataka se dejan para ella (para que la misma noticia no salga dos veces).
            let allNational = world.headlines.filter { !$0.hasPrefix("[Local") }
            let nonTech = allNational.filter { !$0.hasPrefix("[Xataka]") }
            let national = RadioSettings.enabledSections.contains(.tecnologia) && nonTech.count >= 8 ? nonTech : allNational
            let pool = Array(local.shuffled().prefix(3)) + Array(national.shuffled().prefix(14))
            return Spec(
                instruction: "Haz un NOTICIERO LOCO de unos 55 a 70 segundos: los dos locutores comentan 5 de estos titulares (los mas graciosos o absurdos), dando a cada uno su momento y su reaccion, con humor y picandose entre si. Si hay titulares marcados [Local: ciudad], comenta al menos uno como vecinos de esa ciudad (pueden venir en catalan: cuentalos en español con naturalidad, sin inventar nada). Cita cada titular de forma natural, sin leerlo entero. Cierra devolviendo a la musica.",
                data: numbered(pool.shuffled()), minWords: 120, maxWords: 190, minTurns: 9
            )
        case .tiempo:
            guard let weather = world?.weather else { return nil }
            let text = "\(weather.city) ahora: \(Int(weather.now.rounded())) grados, \(weather.text). Hoy: maxima \(Int(weather.max.rounded())), minima \(Int(weather.min.rounded())), probabilidad de lluvia \(weather.rain)%."
            return Spec(
                instruction: "Haz la seccion del TIEMPO de unos 15 a 20 segundos con el tiempo de hoy en \(weather.city), con humor y mirando el clima con ojos de puertorriqueño. Cierra devolviendo a la musica.",
                data: text, minWords: 35, maxWords: 65, minTurns: 3
            )
        case .anuncios:
            guard let world else { return nil }
            let base = Array(world.headlines.shuffled().prefix(6)) + world.trends.shuffled().prefix(6).map { "[Tendencia] \($0)" }
            guard base.count >= 4 else { return nil }
            return Spec(
                instruction: "Haz un ANUNCIO PARODIA de radio de unos 25 a 30 segundos: una marca o cadena REAL muy conocida en España pero con el NOMBRE ALTERADO (cambia letras o juega con el nombre) de modo que se reconozca claramente a quien parodia; un producto o servicio absurdo ligado a una de estas noticias o tendencias de hoy. No afirmes nada real malo de la empresa (nada de fraudes, defectos ni escandalos): es absurdo evidente. Acaba con un eslogan y devuelve a la musica.",
                data: numbered(base), minWords: 55, maxWords: 100, minTurns: 4
            )
        case .top5:
            guard let top, top.count >= 3 else { return nil }
            return Spec(
                instruction: "Haz MIS 5 DE LA SEMANA de unos 25 a 35 segundos: una cuenta atras de lo que esta persona MAS ha escuchado esta semana en su movil (los DATOS de abajo, ya ordenados del puesto 1 al \(top.count): empieza por el ultimo y acaba en el puesto 1). Comenta cada puesto en una frase, diciendo titulo y artista, y vacilala con cariño por las veces que la ha puesto. No inventes nada mas sobre las canciones ni sobre la persona. Cierra devolviendo a la musica.",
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
            return Spec(
                instruction: "Haz EL RINCON DEPORTIVO de unos 55 a 70 segundos: los locutores comentan 5 de estos titulares de deporte de hoy (los mas importantes o graciosos), con humor de vestuario y picandose entre si. Mezcla deporte y LaLiga en general con, como mucho, DOS titulares de los temas favoritos del oyente (los marcados 'Tu tema'; sus temas son: \(favorites)) y solo si de verdad son destacados (un resultado, un partido importante, una polemica); si no lo son, no los metas. La Chuleta comparte los gustos del oyente (si entre sus temas hay un equipo, es de ese equipo) y El Pitirre la pica con cariño siendo de un equipo rival cualquiera. Las lineas marcadas 'Dato LaLiga' son datos exactos (clasificacion y, del equipo del oyente, su posicion, su ultimo partido y el proximo): usalos con naturalidad si encajan (por ejemplo, su posicion o con quien juega a continuacion), tal cual. Cita marcadores y datos solo tal cual vienen; un resultado se cuenta con el GANADOR primero (\"el Barça ganó 4-0 al Betis\", \"empataron 1-1\"), nunca al reves, y sin decidir tu quien gano si el dato no lo dice. Nada de burlas personales a jugadores ni arbitros con nombre, nada de lesiones (ni reales ni hipoteticas, y menos de alguien con nombre), desgracias ni apuestas. Cierra devolviendo a la musica.",
                data: numbered(sports.shuffled()), minWords: 120, maxWords: 190, minTurns: 8
            )
        case .tecnologia:
            guard let tech = world?.tech, tech.count >= 5 else { return nil }
            return Spec(
                instruction: "Haz la seccion de TECNOLOGIA Y VIDEOJUEGOS de unos 40 a 50 segundos: los locutores comentan 4 de estos titulares (los mas llamativos o absurdos; mezcla tecnologia y videojuegos), como dos frikis en el estudio picandose entre si. Cuenta cada titular de forma clara, sin leerlo entero, y no inventes nada mas sobre productos, empresas, juegos ni precios. Cierra devolviendo a la musica.",
                data: numbered(Array(tech.shuffled().prefix(10))), minWords: 90, maxWords: 150, minTurns: 7
            )
        case .horoscopo:
            let signs = horoscopeSigns().joined(separator: ", ")
            return Spec(
                instruction: "Haz el HOROSCOPO ABSURDO de unos 35 a 45 segundos: los dos locutores leen, con la seriedad de un horoscopo de radio de toda la vida, la prediccion de HOY de estos 3 signos. Es una PARODIA evidente: cada prediccion es absurda, cotidiana y muy concreta (una cifra, un objeto, una situacion ridicula) y se complica frase a frase; el otro locutor reacciona o la completa con una pulla. Todo inventado: ningun dato real, ninguna persona real ni famosos, nada de salud, enfermedades, muerte ni dinero serio, y ningun consejo serio. Cierra con un consejo inutil del dia y devuelve a la musica.",
                data: "Signos de hoy: \(signs).", minWords: 70, maxWords: 130, minTurns: 6, rules: fictionRules, fiction: true
            )
        case .llamada:
            guard let guest, let next else { return nil }
            return Spec(
                instruction: "Haz una LLAMADA EN DIRECTO de unos 60 a 75 segundos. NO es un audio de WhatsApp: es una llamada de telefono en vivo al estudio. Va en TRES BLOQUES, EN ESTE ORDEN: (1) Los dos locutores presentan la llamada en 2 o 3 lineas cortas (hay un oyente en linea: \(guest.profile)) y le dan paso. (2) El OYENTE (speaker \"\(guest.name)\") dice TODAS sus lineas SEGUIDAS, sin que nadie le interrumpa, de 40 a 80 palabras en total: arranca con un \"¿hola? ¿me oyen?\" o parecido, se presenta de pasada (nombre y pueblo), cuenta UNA historia o queja absurda, concreta y creible (inventada) que se complica frase a frase y acaba pidiendo o dedicando la cancion de abajo a alguien de su vida (un nombre de pila inventado); habla con nervios, muletillas, frases a medias, español de Catalunya (\"poned\", \"porfa\", \"tio\" o \"tia\"). (3) Los locutores REACCIONAN a lo que ha dicho, en 3 o 4 lineas, citando algo concreto de su historia, con humor y picandose entre si, se despiden de el y devuelven a la musica. El oyente NO vuelve a hablar despues de los locutores.",
                data: "La cancion que suena a continuacion (la que pide el oyente): «\(next.title)»\(byArtist(next)).",
                minWords: 55, maxWords: 130, minTurns: 6, guest: guest, rules: listenerRules, noteWords: 30...100, noteAsk: 40...80, isCall: true
            )
        case .whatsapp:
            guard let guest, let next else { return nil }
            return Spec(
                instruction: "Haz los MENSAJES DE OYENTES de unos 30 a 40 segundos (el WhatsApp de la emisora). Primero, los dos locutores leen 1 o 2 mensajes de texto de oyentes inventados (nombre de pila y pueblo; piden una cancion o mandan un saludo) y comentan con naturalidad; despues anuncian una NOTA DE VOZ de \(guest.profile) y ahi acaban sus lineas (no hablan despues de anunciarla). Despues escribe la NOTA DE VOZ como lineas con speaker \"\(guest.name)\": de 15 a 45 palabras en total, se presenta de pasada con su nombre y su pueblo y pide o dedica la cancion de abajo a alguien de su vida (un nombre de pila inventado). Tiene que sonar a un AUDIO DE WHATSAPP de verdad, no a un guion: arranca sin ceremonia (\"eh, hola, que soy...\"), con muletillas (eh, bueno, o sea, vale, tio o tia), alguna frase a medias o repetida, quiza una risa <laugh>, español de Catalunya (\"poned\", \"ponedme\", \"porfa\"; NUNCA \"pongan\") y se despide de forma informal (\"vale, un beso, chao\").",
                data: "La cancion que suena a continuacion (la de la nota de voz): «\(next.title)»\(byArtist(next)).",
                minWords: 45, maxWords: 95, minTurns: 3, guest: guest, rules: listenerRules
            )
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
        case .horoscopo: return [.duo, .listens, .agree]
        case .llamada: return [.duo, .agree, .interrupt]
        }
    }

    /// Prepara todo lo de una seccion: el texto, la voz (varios segundos de audio), el grito de entrada, la musiquita y la cuña de salida. `nil` si falta
    /// lo imprescindible (datos, texto o voz); sin musiquita o cuña, la seccion sale igual. `next` es la cancion que viene (para los mensajes de oyentes).
    /// `humor`: solo para reescribir en suave una seccion que Google ha bloqueado; normalmente es el nivel elegido en Ajustes.
    static func make(kind: RadioSectionKind, next: SongItem? = nil, humor: RadioHumorLevel? = nil) async -> RadioSectionAssets? {
        let level = humor ?? RadioHumor.current
        let world = await RadioWorld.snapshot()
        var top: [String]?
        // Tu top 5 sale de tu historial: va con "La radio recuerda" (con la memoria apagada, esta seccion se salta).
        if kind == .top5, RadioSettings.memoryEnabled { top = await RadioSongFacts.weeklyTop() }
        let guest = kind == .whatsapp || kind == .llamada ? RadioGuestPool.pick() : nil
        guard let spec = spec(for: kind, world: world, top: top, next: next, guest: guest) else { return nil }
        var notice = ""
        var hostTurns: [RadioTurn] = []
        var noteTurns: [RadioTurn] = []
        var fallbackHosts: [RadioTurn] = []
        var fallbackNote: [RadioTurn] = []
        var reactionTurns: [RadioTurn] = []
        var fallbackReaction: [RadioTurn] = []
        // La forma de la conversacion (como en las piezas entre canciones): no siempre "habla uno, habla el otro".
        let shape = RadioBlueprint.drawShape(from: allowedShapes(for: kind))
        let minLines = (shape == .solo ? min(spec.minTurns, 2) : spec.minTurns) - (spec.guest == nil ? 0 : 1)
        // Con picante o negro, las secciones las escribe el modelo del humor (con un reintento y, si no responde, el de siempre: ver `RadioContent.humorText`).
        let strong = level != .mild
        for attempt in 0..<2 {
            let prompt = spec.instruction + RadioHumor.sectionTone(kind, level: level) + "\n\nFORMA DE LA CONVERSACION (respetala): \(shape.instruction)" + "\n\nDATOS \(spec.guest == nil ? "REALES " : "")DE HOY (unica fuente de hechos):\n" + spec.data
                + RadioHistory.promptBlock(count: 3) + notice
            let json: String
            do {
                json = try await RadioContent.humorText(
                    system: RadioContent.fichaWith(humor: level) + "\n\n" + adapted(spec.rules, guest: spec.guest != nil, fiction: spec.fiction, level: level), prompt: prompt,
                    temperature: level == .mild ? 1.1 : 1.0, strong: strong, strongTimeout: 35, timeout: 20, label: "seccion \(kind.name)"
                )
            } catch let failure as Gemini.Failure where failure.isBlocked && level != .mild {
                PlaybackReport.record("radio: seccion \(kind.name) bloqueada por Google con humor \(RadioHumor.name(level)); se reescribe en suave")
                return await make(kind: kind, next: next, humor: .mild)
            } catch {
                break
            }
            let turns = RadioContent.parseTurns(json, allowing: spec.guest.map { [$0.name] } ?? [])
            let hosts = turns.filter { $0.speaker == "Pitirre" || $0.speaker == "Chuleta" }
            let note = turns.filter { $0.speaker != "Pitirre" && $0.speaker != "Chuleta" }
            let words = hosts.reduce(0) { $0 + $1.text.split(separator: " ").count }
            let noteWords = note.reduce(0) { $0 + $1.text.split(separator: " ").count }
            let noteOK = spec.guest == nil ? note.isEmpty : spec.noteWords.contains(noteWords)
            let allText = turns.map(\.text).joined(separator: " ")
            let foodHit = RadioContent.mentionsFood(allText)
            let slangHit = RadioSlang.violations(in: allText)
            // Insultos sueltos al final de la linea y frases hechas prohibidas (solo con humor): suave, como la comida y las muletillas.
            let styleHit = level != .mild && (RadioContent.hasTagInsults(in: turns) || RadioContent.hasBannedJoke(allText))
            // En WhatsApp los locutores leen mensajes de oyentes de Catalunya que pueden decir "poned": no se comprueba ahi.
            let vosotrosHit = kind != .whatsapp && RadioContent.hasVosotros(in: hosts)
            // En el ultimo intento se aceptan hasta un 15 % fuera de la ventana de palabras (una seccion larga falla mas a menudo y cada fallo cuesta otro intento).
            let slack = attempt == 1 ? 0.15 : 0.0
            let lowWords = Int(Double(spec.minWords) * (1 - slack)) - (spec.guest == nil ? 0 : 20)
            let highWords = Int(Double(spec.maxWords) * (1 + slack))
            let call = spec.isCall ? splitCall(turns) : nil
            let structureOK = hosts.count >= minLines && words >= lowWords && words <= highWords && noteOK && (!spec.isCall || call != nil)
            // Comida y muletillas repetidas: suave (un reintento y, si sigue, sale igual, para no quedarse sin seccion).
            let shapeProblem = shape.problem(in: hosts)
            if structureOK, (!foodHit && slangHit.isEmpty && !styleHit && !vosotrosHit && shapeProblem == nil) || attempt == 1 {
                hostTurns = call?.intro ?? hosts
                noteTurns = note
                reactionTurns = call?.reaction ?? []
                break
            }
            if structureOK {
                fallbackHosts = call?.intro ?? hosts
                fallbackNote = note
                fallbackReaction = call?.reaction ?? []
                if foodHit {
                    notice = "\n\nTU INTENTO ANTERIOR HABLABA DE COMIDA. Reescribelo desde cero sin mencionar nada de comer, beber ni cocina."
                } else if !slangHit.isEmpty {
                    notice = "\n\nTU INTENTO ANTERIOR USABA MULETILLAS QUE SE HAN REPETIDO DEMASIADO (\(slangHit.joined(separator: ", "))). Reescribelo sin ellas."
                } else if styleHit {
                    notice = "\n\nTU INTENTO ANTERIOR CERRABA VARIAS LINEAS CON UN INSULTO SUELTO (\", pendejo\") O USABA FRASES PROHIBIDAS (\"a ver si aprendes\", \"pocilga\"). Reescribelo con insultos ingeniosos y concretos DENTRO de la frase."
                } else if vosotrosHit {
                    notice = "\n\nTU INTENTO ANTERIOR USABA FORMAS DE VOSOTROS (soltad, poned, sois...). Los locutores son boricuas: hablan de ustedes (suelten, pongan). Reescribelo."
                } else {
                    notice = "\n\nLA FORMA NO SE CUMPLE: " + (shapeProblem ?? "") + ". Reescribelo respetandola."
                }
            } else {
                notice = "\n\nTU INTENTO ANTERIOR NO SIRVE (\(words) palabras de los locutores en \(hosts.count) lineas\(spec.guest == nil ? "" : ", \(noteWords) palabras en la nota de voz")). Los locutores: entre \(spec.minWords) y \(spec.maxWords) palabras" + (spec.guest == nil ? " en al menos \(spec.minTurns) lineas." : "; la nota de voz de \(spec.guest?.name ?? ""): entre \(spec.noteAsk.lowerBound) y \(spec.noteAsk.upperBound) palabras.") + (spec.isCall && call == nil ? " LA LLAMADA TIENE QUE IR EN TRES BLOQUES SEGUIDOS: primero los locutores, luego el oyente con TODAS sus lineas seguidas (sin que nadie lo interrumpa) y por ultimo los locutores reaccionando (al menos 2 lineas)." : "")
            }
        }
        if hostTurns.isEmpty, !fallbackHosts.isEmpty {
            hostTurns = fallbackHosts
            noteTurns = fallbackNote
            reactionTurns = fallbackReaction
        }
        guard !hostTurns.isEmpty else { return nil }
        // El grito de entrada se escribe y se dice NUEVO cada vez, a la vez que el resto (si no sale, la seccion entra solo con su musiquita).
        let shoutTask = Task { await RadioIdent.make(.section(kind)) }
        var note: RadioClip?
        if spec.guest != nil {
            // La nota de voz va PRIMERO: es lo mas arriesgado (otra voz) y sin ella la seccion no tiene sentido (los locutores ya la habrian anunciado); asi,
            // si falla, no se gasta la peticion de voz de los locutores.
            guard !noteTurns.isEmpty else { return nil }
            let madeNote = await RadioVoice.attempt(noteTurns, timeout: 25)
            if madeNote.blocked, level != .mild {
                PlaybackReport.record("radio: la voz de Google ha bloqueado la seccion \(kind.name) con humor \(RadioHumor.name(level)); se reescribe en suave")
                return await make(kind: kind, next: next, humor: .mild)
            }
            guard let made = madeNote.clip else { return nil }
            // La nota de voz suena a audio de WhatsApp (sin graves ni agudos, comprimida), no a estudio.
            note = RadioPhoneFilter.apply(made)
        }
        // La reaccion de la llamada se genera a la vez que la introduccion (si su voz falla, la seccion sale sin ella).
        let reactionCopy = reactionTurns
        let reactionTask: Task<(clip: RadioClip?, blocked: Bool), Never>? = reactionCopy.isEmpty ? nil : Task { await RadioVoice.attempt(reactionCopy, timeout: 45) }
        let madeVoice = await RadioVoice.attempt(hostTurns, timeout: 45)
        let madeReaction = await reactionTask?.value
        if madeVoice.blocked || madeReaction?.blocked == true, level != .mild {
            PlaybackReport.record("radio: la voz de Google ha bloqueado la seccion \(kind.name) con humor \(RadioHumor.name(level)); se reescribe en suave")
            return await make(kind: kind, next: next, humor: .mild)
        }
        guard let voice = madeVoice.clip else { return nil }
        RadioHistory.add(hostTurns + noteTurns + reactionTurns)
        // Con la seccion ya lista, se crea (en segundo plano) una voz nueva para el banco de oyentes.
        Task { await RadioGuestPool.replenish() }
        RadioNotebook.add("la seccion de \(kind.name)")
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
