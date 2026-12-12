//
//  RadioListenerCards.swift
//  Trop
//
//  La "tarjeta" de cada seccion de oyentes (mensajes de WhatsApp y llamada en directo). Informe del 2026-12-10: las 8 secciones de 4 dias sonaban igual (todas las notas
//  empezaban con "Eh, hola, que soy..." y acababan con "un beso, chao", "Marc" salia en casi todas, y 3 de 3 llamadas eran un aparato que se descontrola). La causa era el
//  prompt: llevaba frases ejemplo literales y pedia siempre lo mismo ("dedica la cancion a alguien de su vida"), y nada recordaba lo de las secciones anteriores.
//  Ahora la APP sortea lo que hace distinta cada seccion (formato, motivo, destinatario, lugar, animo, como empieza y como acaba, registro segun la edad, algo de catalan,
//  un gancho real) evitando lo reciente, el modelo solo lo escribe, y despues se comprueba que no repita aperturas, despedidas ni nombres.
//

import Foundation

struct RadioListenerCard {
    enum Format: String, Codable {
        /// WhatsApp: los locutores leen mensajes de texto y anuncian una nota de voz (despues no hablan).
        case classic
        /// WhatsApp: los locutores anuncian la nota de voz y REACCIONAN despues.
        case reacted
        /// WhatsApp: solo mensajes de texto leidos por los locutores, sin nota de voz.
        case messages
        /// Llamada: el oyente cuenta una historia (40-80 palabras) y los locutores reaccionan.
        case story
        /// Llamada corta: el oyente plantea algo en 20-40 palabras y los locutores le responden.
        case short
    }

    struct Sender {
        let name: String
        let town: String
        let topic: String
        let intro: String
    }

    let format: Format
    let dest: String
    let relation: String
    let purpose: String
    /// El motivo sin el nombre del destinatario, tal como sale de los mazos (para compararlo con los recientes).
    let purposeKey: String
    let setting: String
    let mood: String
    let opening: String
    let closing: String
    let presentation: String
    let register: String
    let catalan: Bool
    let hook: String?
    let senders: [Sender]
    /// Nombres que no pueden salir en esta seccion (los de los oyentes habituales y los recientes), ya normalizados.
    let bannedNames: Set<String>
    /// Los que se le dicen al modelo (los mas repetidos y los recientes).
    let bannedShown: [String]

    /// `true` si la seccion lleva nota de voz o llamada (un oyente con voz).
    var hasGuest: Bool { format != .messages }

    /// Una linea para el informe de la sesion.
    var summary: String {
        var parts = ["formato \(format.rawValue)"]
        if hasGuest { parts.append("para \(dest) (\(relation))") }
        if hasGuest { parts.append("apertura: \(opening)"); parts.append("cierre: \(closing)") }
        parts.append(catalan ? "con catalan" : "sin catalan")
        if !senders.isEmpty { parts.append("mensajes de " + senders.map { "\($0.name) (\($0.town))" }.joined(separator: ", ")) }
        if let hook { parts.append("gancho: \(hook.prefix(70))") }
        return parts.joined(separator: "; ")
    }

    // MARK: - El texto para el modelo

    /// La instruccion completa de la seccion segun su formato (lo que antes era fijo en `RadioSections`).
    func instruction(guest: RadioGuest?) -> String {
        let profile = guest?.profile ?? ""
        let name = guest?.name ?? ""
        switch format {
        case .classic:
            return "Haz los MENSAJES DE OYENTES de unos 30 a 40 segundos (el WhatsApp de la emisora). Primero, los dos locutores leen los MENSAJES DE TEXTO de la tarjeta (de oyentes inventados, cada uno de una persona distinta) y comentan cada uno con naturalidad; después anuncian, con una frase corta y distinta cada vez, una NOTA DE VOZ de \(profile) y ahí acaban sus líneas (no hablan después de anunciarla). Después escribe la NOTA DE VOZ como líneas con speaker \"\(name)\": de 15 a 45 palabras en total, siguiendo la tarjeta. Tiene que sonar a un AUDIO DE WHATSAPP de verdad, no a un guion: sin ceremonia, con alguna muletilla o frase a medias según su forma de hablar.\n\n" + block
        case .reacted:
            return "Haz los MENSAJES DE OYENTES de unos 40 a 50 segundos (el WhatsApp de la emisora), en TRES BLOQUES SEGUIDOS Y EN ESTE ORDEN: (1) los dos locutores anuncian en 1 o 2 líneas cortas una NOTA DE VOZ de \(profile) (sin contar lo que dice) y le dan paso; (2) la NOTA DE VOZ, con speaker \"\(name)\": todas sus líneas SEGUIDAS, sin que nadie le interrumpa, de 15 a 45 palabras en total, siguiendo la tarjeta; tiene que sonar a un AUDIO DE WHATSAPP de verdad, no a un guion; (3) los locutores REACCIONAN en 2 o 3 líneas citando algo concreto de lo que ha dicho, picándose entre sí, y devuelven a la música. El oyente NO vuelve a hablar después de los locutores.\n\n" + block
        case .messages:
            return "Haz los MENSAJES DE OYENTES de unos 30 a 40 segundos (el WhatsApp de la emisora), SOLO con mensajes de texto y sin nota de voz: los dos locutores leen los mensajes de la tarjeta (de oyentes inventados, cada uno de una persona distinta), reaccionan a algo concreto de cada uno y se pican entre sí; al final presentan la canción de abajo (por su título y su artista; puede ser la que pide el último mensaje).\n\n" + block
        case .story:
            return "Haz una LLAMADA EN DIRECTO de unos 60 a 75 segundos. NO es un audio de WhatsApp: es una llamada de teléfono en vivo al estudio. Va en TRES BLOQUES, EN ESTE ORDEN: (1) Los dos locutores presentan la llamada en 2 o 3 líneas cortas (hay un oyente en línea: \(profile)) y le dan paso. (2) El OYENTE (speaker \"\(name)\") dice TODAS sus líneas SEGUIDAS, sin que nadie le interrumpa, de 40 a 80 palabras en total, siguiendo la tarjeta: cuenta UNA historia concreta y creíble (inventada) que se complica frase a frase y acaba pidiendo o dedicando la canción de abajo; NO puede ser un aparato, un vehículo o una avería que se descontrola. Habla con la naturalidad de una llamada de verdad. (3) Los locutores REACCIONAN a lo que ha dicho, en 3 o 4 líneas, citando algo concreto de su historia, con humor y picándose entre sí, se despiden de él y devuelven a la música. El oyente NO vuelve a hablar después de los locutores.\n\n" + block
        case .short:
            return "Haz una LLAMADA EN DIRECTO CORTA de unos 40 a 50 segundos. NO es un audio de WhatsApp: es una llamada de teléfono en vivo al estudio. Va en TRES BLOQUES, EN ESTE ORDEN: (1) Los dos locutores presentan la llamada en 1 o 2 líneas cortas (hay un oyente en línea: \(profile)) y le dan paso. (2) El OYENTE (speaker \"\(name)\") dice TODAS sus líneas SEGUIDAS, sin que nadie le interrumpa, de 20 a 40 palabras en total, siguiendo la tarjeta: va al grano, sin historias largas. (3) Los locutores le RESPONDEN en 3 o 4 líneas: contestan a lo que ha planteado, cada uno con su opinión y picándose entre sí, se despiden de él y devuelven a la música. El oyente NO vuelve a hablar después de los locutores.\n\n" + block
        }
    }

    /// La tarjeta tal cual se le da al modelo.
    private var block: String {
        var lines = ["TARJETA DE ESTA SECCIÓN (obligatoria: es lo que la hace distinta de las anteriores; respétala y no la cambies):"]
        if !senders.isEmpty {
            for (index, sender) in senders.enumerated() {
                lines.append("- Mensaje de texto \(index + 1): de \(sender.name), de \(sender.town); trata de \(sender.topic). Los locutores lo presentan así: \(sender.intro). Es un mensaje breve, con una frase concreta (un dato, un detalle), no un resumen.")
            }
        }
        if hasGuest {
            lines.append("- Qué hace el oyente: \(purpose). La persona de la que habla es \(dest) (\(relation)) y la nombra EXACTAMENTE así, por su nombre de pila.")
            lines.append("- Dónde está y cómo está: \(setting); \(mood).")
            lines.append("- Se presenta: \(presentation).")
            lines.append("- Cómo empieza: \(opening). Cómo acaba: \(closing).")
            lines.append("- Su manera de hablar: \(register). \(catalan ? "Mete UNA o DOS palabras o interjecciones sueltas en catalán, como las diría de verdad alguien de la zona (ostres, vinga, collons, au, escolta, apa), sin frases enteras en catalán y sin traducirlas; el resto, en castellano." : "Todo en castellano, sin catalán.")")
        }
        if let hook {
            lines.append("- Gancho real (OPCIONAL: úsalo solo si encaja de forma natural en UNA frase, no lo fuerces): \(hook)")
        }
        var forbidden = "- PROHIBIDO en esta sección: las despedidas «un beso, chao» y «vale, un beso»; empezar con «eh, hola, que soy»; que los locutores presenten con «Escribe X desde Y», «entra una nota de voz» o «tengo mensaje de X, desde Y» (inventa otra forma, y no repitas la misma para todos los mensajes)."
        if !bannedShown.isEmpty { forbidden += " Estos nombres de pila ya han salido demasiado, no los uses: \(bannedShown.joined(separator: ", "))." }
        lines.append(forbidden)
        return lines.joined(separator: "\n")
    }
}

enum RadioListenerCards {
    private static let key = "radio.listenerCards.v1"
    private static let limit = 12

    private struct Entry: Codable {
        var kind: String
        var format: String
        var dest: String
        var names: [String]
        var towns: [String]
        var topics: [String]
        var purpose: String
        var setting: String
        var opening: String
        var closing: String
        var noteOpen: String
        var noteClose: String
    }

    private static func entries() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key), let list = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return list
    }

    private static func save(_ list: [Entry]) {
        let kept = Array(list.suffix(limit))
        if let data = try? JSONEncoder().encode(kept) { UserDefaults.standard.set(data, forKey: key) }
    }

    // MARK: - Los mazos

    private struct Person: Hashable {
        let name: String
        let female: Bool
    }

    /// Nombres de pila que NO estan entre los de los oyentes con voz (asi el "Marc" de una nota no es tambien el destinatario de otra).
    private static let people: [Person] = [
        Person(name: "Eloi", female: false), Person(name: "Gerard", female: false), Person(name: "Bernat", female: false), Person(name: "Quim", female: false),
        Person(name: "Ignasi", female: false), Person(name: "Guillem", female: false), Person(name: "Adrià", female: false), Person(name: "Jaume", female: false),
        Person(name: "Lluc", female: false), Person(name: "Rubén", female: false), Person(name: "Aitor", female: false), Person(name: "Hugo", female: false),
        Person(name: "Carlos", female: false), Person(name: "David", female: false), Person(name: "Fernando", female: false), Person(name: "Gabri", female: false),
        Person(name: "Óscar", female: false), Person(name: "Rafa", female: false), Person(name: "Tomás", female: false), Person(name: "Unai", female: false),
        Person(name: "Kevin", female: false), Person(name: "Samuel", female: false), Person(name: "Josep", female: false), Person(name: "Miquel", female: false),
        Person(name: "Borja", female: false), Person(name: "Cesc", female: false), Person(name: "Eric", female: false), Person(name: "Isaac", female: false),
        Person(name: "Juanjo", female: false), Person(name: "Mario", female: false), Person(name: "Nico", female: false), Person(name: "Ramón", female: false),
        Person(name: "Mireia", female: true), Person(name: "Queralt", female: true), Person(name: "Noelia", female: true), Person(name: "Paula", female: true),
        Person(name: "Sara", female: true), Person(name: "Vanesa", female: true), Person(name: "Yolanda", female: true), Person(name: "Eva", female: true),
        Person(name: "Mònica", female: true), Person(name: "Neus", female: true), Person(name: "Pilar", female: true), Person(name: "Rebeca", female: true),
        Person(name: "Sandra", female: true), Person(name: "Tamara", female: true), Person(name: "Laura", female: true), Person(name: "Ariadna", female: true),
        Person(name: "Lídia", female: true), Person(name: "Mercè", female: true), Person(name: "Roser", female: true), Person(name: "Esther", female: true),
        Person(name: "Inés", female: true), Person(name: "Carmen", female: true), Person(name: "Beatriz", female: true), Person(name: "Raquel", female: true),
        Person(name: "Patricia", female: true), Person(name: "Miriam", female: true), Person(name: "Lorena", female: true), Person(name: "Clàudia", female: true)
    ]

    private static let relationsFemale = [
        "su madre", "su hermana", "su abuela", "su prima", "su tía", "su compañera de piso", "su mejor amiga", "su novia", "su ex", "su vecina",
        "su profesora", "su entrenadora", "su cuñada", "su compañera de clase"
    ]
    private static let relationsMale = [
        "su padre", "su hermano pequeño", "su abuelo", "su primo", "su tío", "su compañero de piso", "su mejor amigo", "su novio", "su ex", "su vecino",
        "su profesor", "su entrenador", "su cuñado", "su compañero de clase"
    ]

    private static let notePurposes = [
        "felicita el cumpleaños de %D% y le dedica la canción",
        "pide perdón a %D% por una tontería y usa la canción para hacer las paces",
        "reta a %D% a que aguante la canción entera sin cambiarla",
        "dice que esa canción es la que sonaba cuando conoció a %D%",
        "anima a %D%, que hoy tiene un examen, una entrevista o una cita importante, y le dedica la canción",
        "le manda una indirecta cariñosa a %D% por algo que hace siempre y que le saca de quicio",
        "da las gracias a la radio por algo concreto de hoy y dedica la canción a %D%",
        "se queja con cariño de que la radio nunca pone su canción favorita y la pide para %D% de paso",
        "cuenta que %D% se ha ido de viaje o se ha mudado y le echa de menos; la canción es para esa persona",
        "dice que va a poner la canción a todo volumen para chinchar un poco a %D%",
        "avisa de que ha hecho una apuesta con %D% sobre esta canción (si suena, gana él o ella)",
        "cuenta una pequeña victoria de hoy (un aprobado, una plaza de aparcamiento, un arreglo en casa) y la celebra con %D%",
        "pregunta a los locutores si conocen la canción, porque %D% no se la quita de la cabeza",
        "dice que no sabe por qué pide esa canción, solo que %D% se la ha puesto tres veces hoy"
    ]
    private static let callbackPurpose = "responde a algo que dijeron los locutores hace un rato (está en el gancho) y de paso pide la canción para %D%"

    private static let callPurposes = [
        "pide consejo a los locutores sobre un dilema pequeño con %D% (qué regalarle, si perdonarle algo, si decirle algo) y pide la canción",
        "llama para discutir en broma con los locutores por algo que han dicho antes y dedica la canción a %D%",
        "llama emocionado a dedicar la canción a %D% en directo, sin saber muy bien qué decir",
        "llama a presumir de algo pequeño que ha conseguido hoy y a pedir la canción para celebrarlo con %D%",
        "llama a preguntar cuál es la mejor canción para una situación concreta (un viaje largo, una mudanza, una cita) y pide esta",
        "llama para desmentir un rumor tonto sobre %D% y de paso pide la canción"
    ]

    private static let storyThemes = [
        "un malentendido en un grupo de WhatsApp de la familia o del barrio", "una cita o un reencuentro que salió rarísimo", "un viaje en tren, autobús o avión que se complicó",
        "una apuesta entre amigos que se les fue de las manos", "una mudanza o una obra en casa que salió al revés", "una sorpresa de cumpleaños que salió fatal",
        "algo que perdió y encontró en un sitio absurdo", "una reunión de vecinos que acabó fatal", "una entrevista o un examen en el que pasó algo ridículo",
        "una mascota que hizo algo inesperado", "un partido de fútbol de pachanga con un final absurdo", "un encuentro casual con un ex en el peor momento",
        "una confusión con un repartidor o con un taxi", "una cena familiar en la que se coló un malentendido"
    ]

    private static let settings = [
        "va conduciendo", "está en la obra", "va en el autobús", "espera en la sala de un médico", "está en la terraza de su casa", "acaba de salir del gimnasio",
        "está tirado en el sofá", "pasea al perro", "va de camino a clase", "está estudiando", "está limpiando la casa", "va a recoger a los niños",
        "está en un atasco", "está en la playa", "está en el balcón", "espera el tren en el andén"
    ]
    private static let moods = [
        "con prisa", "emocionado", "medio dormido", "muerto de risa", "cabreado pero con cariño", "nervioso", "tranquilo", "cansado",
        "hablando bajito para no molestar", "agobiado", "ilusionado", "con ganas de guerra"
    ]
    private static let openings = [
        "empieza directamente por lo que pasa, sin saludar",
        "saluda a los locutores por su nombre (Pitirre o Chuleta)",
        "empieza con un «oye» o un «escucha»",
        "empieza pidiendo perdón por el ruido de fondo o por la cobertura",
        "empieza respondiendo a algo que ha dicho uno de los locutores",
        "empieza haciendo él o ella una pregunta directa a los locutores (no respondiendo a ninguna)",
        "empieza riéndose o suspirando",
        "empieza con un «buenas» o un saludo según la hora que es"
    ]
    private static let closings = [
        "acaba de golpe, sin despedirse, con la petición",
        "acaba con un «gracias, chicos» o parecido",
        "se despide de la persona a la que dedica la canción, no de la radio",
        "acaba con una amenaza cariñosa a esa persona",
        "acaba con la frase cortada a medias porque tiene que irse",
        "acaba con una pregunta a los locutores",
        "acaba diciendo que no cuelga hasta oír la canción",
        "acaba con un «bueno, ya está» o un «pues eso»"
    ]
    private static let presentations = [
        "se presenta de pasada con su nombre (y su pueblo si le encaja)",
        "solo dice su nombre",
        "no se presenta: los locutores ya han dicho quién es",
        "dice de dónde es pero no su nombre"
    ]

    private static let topics = [
        "un cumpleaños", "un examen", "una mudanza", "un partido de fútbol del barrio", "un atasco", "una discusión de pareja por una tontería", "una mascota",
        "el gimnasio", "una app del móvil", "los vecinos", "un viaje", "un concierto al que va", "una cita", "el móvil roto", "el frío o la lluvia", "una serie de la tele",
        "una apuesta entre amigos", "un regalo", "la peluquería", "el carné de conducir", "una boda", "las vacaciones", "el cole de los niños", "la bici", "una canción que no se quita de la cabeza"
    ]

    private static let readIntros = [
        "empiezan por el pueblo y dejan el nombre para después",
        "dicen el mensaje primero y el nombre al final",
        "uno lo lee y el otro lo interrumpe antes de que acabe",
        "lo leen con un comentario previo (este viene calentito, este es de los buenos…)",
        "lo presentan como el más raro del día",
        "lo leen a medias porque se ríen",
        "dicen solo el nombre de pila, sin pueblo",
        "preguntan en voz alta si alguien conoce a esa persona"
    ]

    // MARK: - Sorteo

    private static func pick<T: Hashable>(_ options: [T], avoiding recent: [T]) -> T? {
        let fresh = options.filter { !recent.contains($0) }
        return (fresh.isEmpty ? options : fresh).randomElement()
    }

    /// El formato de esta seccion: no se repite el de la anterior de su tipo.
    static func format(for kind: RadioSectionKind) -> RadioListenerCard.Format {
        let previous = entries().last(where: { $0.kind == kind.name })?.format
        let options: [(RadioListenerCard.Format, Int)] = kind == .llamada ? [(.story, 3), (.short, 2)] : [(.classic, 4), (.reacted, 4), (.messages, 2)]
        var bag: [RadioListenerCard.Format] = []
        for (format, weight) in options where format.rawValue != previous || options.count == 1 {
            bag += Array(repeating: format, count: weight)
        }
        return bag.randomElement() ?? options[0].0
    }

    /// `true` si esta seccion necesita un oyente con voz (todas menos los mensajes de texto).
    static func needsGuest(_ format: RadioListenerCard.Format) -> Bool { format != .messages }

    /// La edad que dice el perfil del oyente ("Marta, 24 años, de Terrassa"), si se sabe.
    private static func age(of guest: RadioGuest?) -> Int? {
        guard let profile = guest?.profile, let range = profile.range(of: #"\d{2}(?= años)"#, options: .regularExpression) else { return nil }
        return Int(profile[range])
    }

    private static func register(for guest: RadioGuest?) -> String {
        guard let age = age(of: guest) else { return "informal y natural, sin exagerar la jerga" }
        if age < 26 { return "joven: frases rápidas, jerga de su edad (tío, tía, o sea, literal, porfa, ponedme)" }
        if age < 45 { return "informal normal, sin exagerar la jerga joven (puede decir «poned» o «porfa» alguna vez)" }
        return "de más edad: más pausado y educado, sin jerga joven (nada de «literal», «o sea» ni «porfa tío»); puede decir «buenas», «oye», «mira»"
    }

    private static func timeHook() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "EEEE"
        let weekday = formatter.string(from: Date())
        let hour = Calendar.current.component(.hour, from: Date())
        let part: String
        switch hour {
        case 0..<6: part = "de madrugada"
        case 6..<12: part = "por la mañana"
        case 12..<15: part = "a mediodía"
        case 15..<20: part = "por la tarde"
        default: part = "por la noche"
        }
        return "Es \(weekday), \(part)."
    }

    /// Lo ultimo que dijeron los locutores (para que un oyente reaccione a ello).
    private static func recentTalk() -> String? {
        guard let last = RadioHistory.all().last else { return nil }
        let text = last.prefix(2).map(\.text).joined(separator: " ")
        guard text.count > 20 else { return nil }
        return "Hace un rato, en la radio, se dijo: «\(text.prefix(180))»"
    }

    /// El gancho real de la seccion: la hora, el tiempo, lo que acaba de sonar o lo ultimo que se dijo.
    private static func hook(playing: String?, preferTalk: Bool) -> String? {
        if preferTalk, let talk = recentTalk() { return talk }
        var options = [timeHook()]
        if let weather = RadioWorld.weatherLine() { options.append(weather) }
        if let playing { options.append("Acaba de sonar \(playing).") }
        if let talk = recentTalk() { options.append(talk) }
        return options.randomElement()
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_ES"))
    }

    /// Las palabras de un texto, sin tildes ni mayusculas ni signos.
    static func words(_ text: String) -> [String] {
        normalized(text).components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    /// Todo lo que se sorteo para esta seccion.
    static func draw(kind: RadioSectionKind, format: RadioListenerCard.Format, guest: RadioGuest?, playing: String?) -> RadioListenerCard {
        let history = entries()
        let recentNames = history.flatMap { [$0.dest] + $0.names }.filter { !$0.isEmpty }
        let recentPurposes = history.map(\.purpose)
        let recentSettings = history.suffix(6).map(\.setting)
        let recentOpenings = history.suffix(4).map(\.opening)
        let recentClosings = history.suffix(4).map(\.closing)
        let recentTopics = history.suffix(6).flatMap(\.topics)
        let recentTowns = history.suffix(6).flatMap(\.towns)

        // El destinatario y los remitentes: nombres distintos entre si y de los recientes, y nunca los de los oyentes con voz.
        let recentSet = Set(recentNames.map(normalized))
        let available = people.filter { !recentSet.contains(normalized($0.name)) }
        let pool = available.count >= 6 ? available : people
        let destPerson = pool.randomElement() ?? people[0]
        let relation = (destPerson.female ? relationsFemale : relationsMale).randomElement() ?? "su amigo"
        let senderCount = format == .classic ? 2 : (format == .messages ? 3 : 0)
        var senders: [RadioListenerCard.Sender] = []
        var usedTopics: [String] = []
        var usedTowns: [String] = []
        var usedNames = [destPerson.name]
        let towns = RadioLocal.townList.isEmpty ? ["la zona"] : RadioLocal.townList
        for _ in 0..<senderCount {
            let who = pool.filter { !usedNames.contains($0.name) }.randomElement() ?? people.randomElement() ?? destPerson
            usedNames.append(who.name)
            let topic = pick(topics, avoiding: recentTopics + usedTopics) ?? "un cumpleaños"
            usedTopics.append(topic)
            let town = pick(towns, avoiding: recentTowns + usedTowns) ?? towns[0]
            usedTowns.append(town)
            senders.append(RadioListenerCard.Sender(name: who.name, town: town, topic: topic, intro: readIntros.randomElement() ?? readIntros[0]))
        }

        // El motivo: segun el formato; la reaccion a lo que se dijo solo si hay algo que recordar.
        let talk = recentTalk()
        let purposes: [String]
        switch format {
        case .story: purposes = storyThemes
        case .short: purposes = callPurposes
        default: purposes = notePurposes + (talk != nil ? [callbackPurpose] : [])
        }
        let rawPurpose = pick(purposes, avoiding: recentPurposes) ?? purposes[0]
        var purpose = rawPurpose
        if format == .story {
            purpose = "cuenta, con una historia suya, " + purpose + "; y acaba pidiendo o dedicando la canción a \(destPerson.name) (\(relation))"
        } else {
            purpose = rawPurpose.replacingOccurrences(of: "%D%", with: destPerson.name)
        }
        let useTalk = purpose.contains("hace un rato") || purpose.contains("han dicho antes")

        // Los nombres que no se pueden usar: los de los oyentes con voz (menos el de esta seccion) y los recientes (menos los de esta tarjeta).
        let own = Set(([guest?.name].compactMap { $0 } + usedNames).map(normalized))
        var banned = Set(RadioGuestPool.knownNames.map(normalized)).union(RadioGuests.all.map { normalized($0.name) }).union(recentSet)
        banned.subtract(own)
        // Nombres que tambien son palabras corrientes (rosa, alba, marina, pilar, pau): no se vigilan.
        banned.subtract(["rosa", "alba", "marina", "pilar", "pau"])
        var shown: [String] = []
        for name in ["Marc", "Pol", "Jordi", "Núria"] + recentNames where !own.contains(normalized(name)) && !shown.contains(name) {
            shown.append(name)
        }

        return RadioListenerCard(
            format: format, dest: destPerson.name, relation: relation, purpose: purpose, purposeKey: rawPurpose,
            setting: pick(settings, avoiding: recentSettings) ?? settings[0], mood: moods.randomElement() ?? moods[0],
            opening: pick(openings, avoiding: recentOpenings) ?? openings[0], closing: pick(closings, avoiding: recentClosings) ?? closings[0],
            presentation: presentations.randomElement() ?? presentations[0], register: register(for: guest), catalan: format != .messages && Int.random(in: 0..<5) < 2,
            hook: hook(playing: playing, preferTalk: useTalk), senders: senders, bannedNames: banned, bannedShown: Array(shown.prefix(14))
        )
    }

    // MARK: - Comprobacion y memoria

    /// `nil` si el texto cumple la tarjeta; si no, lo que hay que corregir (el reintento se lo dice al modelo).
    static func problem(for card: RadioListenerCard, note: [RadioTurn], all: [RadioTurn], songWords: Set<String>) -> String? {
        var problems: [String] = []
        let allWords = words(all.map(\.text).joined(separator: " "))
        let hits = Set(allWords).intersection(card.bannedNames).subtracting(songWords)
        if !hits.isEmpty { problems.append("usa nombres que ya han salido demasiado (\(hits.sorted().joined(separator: ", ")))") }
        if words(all.map(\.text).joined(separator: " ")).joined(separator: " ").range(of: #"\bescribe \w+ desde\b"#, options: .regularExpression) != nil {
            problems.append("presenta un mensaje con «Escribe X desde Y» (usa otra forma de presentarlo)")
        }
        guard card.hasGuest, !note.isEmpty else { return problems.isEmpty ? nil : problems.joined(separator: "; ") }
        let noteWords = words(note.map(\.text).joined(separator: " "))
        let joined = noteWords.joined(separator: " ")
        let history = entries().filter { !$0.noteOpen.isEmpty }
        if joined.contains("beso chao") || joined.contains("vale un beso") || joined.hasPrefix("eh hola que soy") || joined.hasPrefix("eh hola") {
            problems.append("la nota usa una apertura o una despedida prohibida (eh, hola / un beso, chao)")
        }
        if noteWords.count >= 3 {
            let open = noteWords.prefix(3).joined(separator: " ")
            let close = noteWords.suffix(3).joined(separator: " ")
            if history.contains(where: { $0.noteOpen == open }) { problems.append("la nota empieza igual que una reciente") }
            if history.contains(where: { $0.noteClose == close }) { problems.append("la nota acaba igual que una reciente") }
        }
        if !noteWords.contains(normalized(card.dest)) { problems.append("la nota no nombra a \(card.dest)") }
        return problems.isEmpty ? nil : problems.joined(separator: "; ")
    }

    /// Apunta lo que salio en esta seccion para no repetirlo en las siguientes.
    static func record(kind: RadioSectionKind, card: RadioListenerCard, note: [RadioTurn]) {
        let noteWords = words(note.map(\.text).joined(separator: " "))
        var list = entries()
        list.append(Entry(
            kind: kind.name, format: card.format.rawValue, dest: card.hasGuest ? card.dest : "", names: card.senders.map(\.name), towns: card.senders.map(\.town),
            topics: card.senders.map(\.topic), purpose: card.purposeKey, setting: card.setting, opening: card.opening, closing: card.closing,
            noteOpen: noteWords.prefix(3).joined(separator: " "), noteClose: noteWords.suffix(3).joined(separator: " ")
        ))
        save(list)
    }
}
