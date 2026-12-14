//
//  RadioContent.swift
//  Trop
//
//  Lo que dicen los locutores de Sónar efe eme: la ficha de la emisora, los guiones de los comentarios entre canciones (portados de las pruebas del
//  PC, speechify-prueba\gemini-guion.py), las frases fijas (preguntas, rellenos, cuñas) y la memoria de lo ya dicho para no repetirse.
//  Los locutores son personajes inventados: Pitirre y Chuleta (los dos puertorriqueños), afincados en España. NUNCA se inventa nada de las canciones ni de los artistas.
//

import Foundation

enum RadioPieceKind {
    case mini, charla, section
}

/// Lo ultimo que dijeron, para que no se repitan ideas ni palabras.
enum RadioHistory {
    private static let key = "radio.history.v1"
    /// Las ultimas 30 piezas (antes 12): con pocas, las muletillas de un tema (el patinete, el Bizum, el jefe) volvian de una sesion a otra.
    private static let limit = 30
    /// Palabras cortas que se cuentan igual que las largas (los temas fijos de las bromas).
    private static let watched: Set<String> = ["jefe", "jefa"]

    private static let stopWords: Set<String> = Set("""
    para pero como esta este esto esas esos estoy estas pues porque cuando donde tambien entonces ahora siempre nunca todo toda todos todas aqui alli algo alguien
    nadie mucho mucha muchos muchas tiene tienes tengo hacer haces hace voy vamos dice dices digo eso esa ese bien mismo misma solo sola cosa cosas vez veces dale mira
    nene wepa suena sonar quiero quiere puedo puede quien quienes sobre entre desde hasta cada otro otra otros otras
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    static func all() -> [[RadioTurn]] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode([[RadioTurn]].self, from: data) else { return [] }
        return saved
    }

    static func add(_ turns: [RadioTurn]) {
        var saved = all()
        saved.append(turns)
        if saved.count > limit { saved.removeFirst(saved.count - limit) }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Palabras de 5 letras o mas que ya salieron 3 veces o mas.
    static func usedWords(minimum: Int = 3, top: Int = 18) -> [String] {
        var counts: [String: Int] = [:]
        for turns in all() {
            for turn in turns {
                for word in words(in: turn.text) where !stopWords.contains(word) { counts[word, default: 0] += 1 }
            }
        }
        return counts.filter { $0.value >= minimum }.sorted { $0.value > $1.value }.prefix(top).map { $0.key }
    }

    private static func words(in text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 5 || watched.contains($0) }
    }

    /// El bloque que se añade al prompt.
    static func promptBlock(count: Int) -> String {
        let recent = all().suffix(count)
        guard !recent.isEmpty else { return "" }
        var text = "\n\nYA SE DIJO ANTES (no repitas ideas, chistes, objetos ni giros de esto):\n"
        text += recent.map { "- " + $0.map(\.text).joined(separator: " / ") }.joined(separator: "\n")
        let used = usedWords()
        if !used.isEmpty { text += "\nPALABRAS YA MUY USADAS (evitalas): " + used.joined(separator: ", ") }
        text += RadioSlang.promptLine()
        return text
    }
}

enum RadioContent {
    /// La ficha de la emisora, con la ciudad elegida en Ajustes y el bloque de lo local (ver `RadioLocal`).
    static var ficha: String { fichaWith(humor: RadioHumor.current) }

    /// La ficha con el texto del nivel de humor (ver `RadioHumor`).
    static func fichaWith(humor: RadioHumorLevel) -> String {
        fichaBase.replacingOccurrences(of: "{CIUDAD}", with: RadioLocal.cityName) + "\n" + RadioLocal.block + RadioHumor.block(for: humor)
    }

    private static let fichaBase = """
    EMISORA: Sónar efe eme, una radio con humor gamberro y mucho cachondeo. Si nombras la emisora, escribe su nombre como "Sónar efe eme".
    LOCUTORES (personajes inventados, NO personas reales): dos amigos que viven en {CIUDAD} y hacen radio desde alli: Pitirre y Chuleta son puertorriqueños. Hablan español informal, como en su tierra, como cualquier persona normal: se les nota el acento y algun giro suelto de vez en cuando, casi nunca el mismo (sin exagerar ni caricaturizar). Los dos hablan de ustedes. Han crecido con la musica urbana (reguetón, trap con melodia, R&B) y se les nota el oido, sin presumir. Miran la zona con ojos de fuera, siempre con cariño.
    - El Pitirre (hombre puertorriqueño, 30 y pico): relajado, chulito, arrastra las palabras, se rie facil de sus propios chistes. Su jerga es la puertorriqueña. Presenta. Su speaker es "Pitirre".
    - La Chuleta (mujer puertorriqueña, 30 y pico): rapida, picona, se burla de Pitirre sin piedad, interrumpe, se rie con ganas. Lo desmonta todo. Su jerga es la puertorriqueña. Su speaker es "Chuleta".
    RELACION: se pican todo el rato con cariño y se llaman por el mote.
    PRONUNCIACION: lo que escribes lo lee una voz en voz alta, asi que escribe los nombres de artistas y los titulos como se DICEN, no como se escriben: una "x" que en el titulo significa "por" se escribe "por" ("lo que hay x aqui" → "lo que hay por aqui"), y una letra suelta o unas siglas se escriben con su sonido ("Rels B" → "Rels Bi"). Si el nombre ya se dice tal cual, se deja igual.
    """

    private static let commonRules = """
    - Suena a gente real hablando, no a texto escrito: frases cortas (maximo 18 palabras), alguna duda ("pues", "o sea", "mira"). Nada de discursos.
    - Prefiere una observacion sencilla y concreta sobre algo cotidiano a un chiste: NO todas las intervenciones necesitan gracia, a veces solo presentan la cancion con naturalidad, como una radio normal. Cuando haya humor, que sea pequeño y concreto. Prohibido: chistes de manual con remate y moraleja, listas de tres elementos, eslogan publicitario, frases tipo "porque siempre hay alguien que...", juegos de palabras forzados.
    - Si se te dan DATOS REALES EXTRA (lo que suena, tu historial, el tiempo), puedes usar UNO solo si cabe natural y SOLO tal cual vienen; no inventes ningun otro dato ni año ni cifra.
    - Puedes aludir a la cancion SOLO con lo que se te da: jugar con las palabras del titulo, el contraste entre una cancion y la siguiente. NO inventes NADA sobre la cancion, el artista, su vida, su discografia, premios, listas ni anecdotas. Si no estas seguro, no lo digas.
    - No uses nombres de personas reales ni imites a nadie. No pongas indicaciones escenicas entre parentesis. Para una risa usa exactamente la etiqueta <laugh>.
    - NO hables de comida, bebida, dieta, cocina ni hambre. Regla estricta.
    - Cada intervencion debe ser DISTINTA de las anteriores: otro tema, otros detalles, otras palabras. Si el historial que se te da ya usa una idea, un objeto o un chiste, elige otro.
    - Lo que dicen suena NATURAL, como lo diria una persona de verdad en una conversacion: reaccionan a lo que dice el otro, no recitan, no sueltan eslogan y no explican los chistes. Y lo dicen con el tono de dos locutores de radio, el que sea mas natural en cada momento (animados, tranquilos, complices, serios, burlones...), sin forzar la energia. Prohibido decir "wepa".
    - La jerga de cada uno (puertorriqueña, la de los dos) es un condimento MUY escaso: una expresion suelta de vez en cuando (en menos de la mitad de las piezas), nunca la misma que en las piezas de YA SE DIJO ANTES, y nunca como relleno ni para cerrar. No repitas el arranque ("oye", "mira", "pues") de las piezas anteriores, ni el mismo tono (por ejemplo, que la misma persona siempre sea la sarcastica).
    - NUNCA digas cuantas veces ha escuchado la persona algo ni "esta semana" o "este mes" con una cifra, salvo que ese numero venga tal cual en los DATOS REALES EXTRA. Sin dato, no hay cifra.
    - No cierres siempre presentando la cancion con una orden ("escucha «X»", "pon «X»", "dale a «X»"): alterna con una pregunta, un contraste o solo su nombre.
    - No cierres todas las piezas con una frase hecha ("dale fuego", "suena brutal", "vamos con..."): a veces solo presentas la cancion, o la frase acaba donde acaba la idea. Cada pieza debe sonar distinta de las anteriores, no a plantilla.
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Pon en cada linea el tono con el que la diria un locutor de radio en ese momento, el mas natural (no hace falta variarlo por variarlo: si el de siempre del personaje encaja, omite el campo). Reserva susurro, grito e incredulo para cuando el contenido lo pida de verdad.
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"tema": "de que va la pieza en 3 a 6 palabras", "lineas": [{"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Reglas de las piezas entre canciones; la forma, el proposito y la longitud de cada una vienen en su PLAN (ver `RadioShapes`).
    private static let pieceRules = """
    REGLAS (PIEZA ENTRE CANCIONES):
    - El PLAN del mensaje dice de que va, la FORMA de la conversacion y la LONGITUD: respetalos. Como mucho un <laugh>.
    - Nombra la cancion que viene (titulo y artista) cuando sea natural: al principio o al final; en las piezas muy cortas puede bastar con eso.
    - Si se te dan DATOS REALES o RECUERDOS de la persona, puedes usarlos tal cual (solo esos; no inventes ningun otro dato sobre ella).
    - No todo es chiste: la mayoria de las piezas son radio normal, con calidez. Las pullas entre ellos, como mucho una pequeña, y no en todas las piezas.
    - Las frases pueden quedar a medias, con dudas o con una interrupcion, como en una conversacion real.

    """ + commonRules

    /// Las reglas de las piezas segun el nivel de humor: con picante o negro valen las propias de `RadioHumor` (piden pensar el chiste antes y rematarlo al final);
    /// en suave, las de siempre.
    private static func rules(for level: RadioHumorLevel, mini: Bool) -> String {
        if mini, let own = RadioHumor.miniRules(for: level) { return own }
        return RadioHumor.pieceRules(for: level) ?? pieceRules
    }

    private static let charlaFormats = [
        "una dedicatoria absurda pero creible de un oyente a otro oyente (nombres de pila normales inventados, nada de famosos)",
        "discuten fingiendo enfado por una tonteria cotidiana muy concreta del TEMA",
        "uno cuenta una anecdota corta de lo que le paso hoy y el otro no se la cree",
        "una noticia falsa y absurda de un sitio INVENTADO (negocios, calles y personas con nombres inventados; nada de lugares, clubes ni empresas reales), de tres frases, con un dato ridiculo y muy concreto, como cachondeo de la emisora",
        "un fallo en directo (se les cruza un papel, entra una llamada equivocada, se cuelga el equipo) y lo resuelven mal",
        "una apuesta tonta entre ellos sobre algo de la proxima cancion (el titulo, el nombre del artista) con un premio ridiculo",
        "un consejo gamberro para el oyente que va conduciendo o trabajando",
        "uno presume de algo y el otro lo desmonta con un detalle concreto",
        "la resena falsa de un negocio de barrio inventado (con nombre y un detalle absurdo pero concreto)",
        "una charla tranquila SIN chiste: comentan algo cotidiano muy concreto que les paso esta semana, como dos colegas hablando en el estudio, y presentan la cancion",
        "uno le cuenta al otro algo que noto hoy yendo por la calle (un detalle concreto y real de cualquier ciudad), sin remate, y el otro responde con curiosidad"
    ]

    /// Solo salen cuando se permite hablar de la hora o del momento del dia (de vez en cuando; ver `reserveHourSlot`).
    private static let charlaHourFormats = [
        "comentan que significa ese momento del dia y de la semana, con un recuerdo concreto de cuando eran chicos",
        "una charla tranquila SIN chiste: comentan algo cotidiano muy concreto de esta hora del dia, como dos colegas hablando en el estudio, y presentan la cancion"
    ]

    /// Solo sale cuando hay datos de la persona (1 de cada 3 charlas): los locutores la vacilan con SUS datos, como si la radio fuese ella.
    private static let dataFormat = "los locutores vacilan al oyente con SUS DATOS REALES de la lista de abajo (lo que pide, lo que mas suena, los 'Esto no', los recuerdos de otros dias), como si la radio fuese el oyente; con cariño y sin inventar ningun dato"

    private static let miniFormats = [
        "un comentario sobre el contraste entre las dos canciones (sin inventar ningun dato de ellas)",
        "una pulla de un locutor al otro, y anuncia la siguiente cancion",
        "una reaccion espontanea a lo que acaba de sonar, la que tendria alguien que lo esta oyendo (si no se les ocurre nada, solo anuncian la siguiente)",
        "anunciar la siguiente cancion de forma gamberra, sin inventar ninguna relacion con ella",
        "presentar la siguiente cancion con naturalidad, SIN chiste: una frase de radio normal, calida, y ya",
        "una observacion corta y real sobre algo cotidiano (sin hablar de la hora), sin remate, y presentar la siguiente"
    ]

    /// Solo salen cuando se permite hablar de la hora o del momento del dia.
    private static let miniHourFormats = [
        "un comentario sobre la hora o el dia en que estamos, y presenta la siguiente",
        "presentar la siguiente cancion con naturalidad, SIN chiste: un comentario sencillo sobre el momento del dia y nada mas",
        "una observacion corta y real sobre lo que se suele hacer a esta hora del dia, sin remate, y presentar la siguiente"
    ]

    private static let topics = [
        "el trabajo y los jefes", "el trafico y los atascos", "las mascotas", "los vecinos", "el movil y las redes sociales", "el calor o la lluvia",
        "el gimnasio y el deporte", "la familia y las reuniones", "los viajes y los aeropuertos", "ir de compras y las rebajas", "el coche y el taller",
        "las citas y el ligue", "la escuela y los examenes", "la tecnologia que no funciona", "el banco y los papeles", "la ropa y el pelo",
        "las fiestas y los cumpleaños", "dormir y el insomnio", "el beisbol o el futbol", "las vacaciones", "los apodos y los motes",
        "la musica de cuando eran chicos", "las mudanzas", "las filas y los tramites", "las llamadas equivocadas", "el wifi", "la playa",
        "los horarios de España", "el transporte publico de la ciudad", "el frio de España visto por dos caribeños"
    ]

    private static let manias = [
        "La Chuleta lleva la cuenta de las veces que el Pitirre dice 'mañana'",
        "el Pitirre habla de su primo, que 'sabe de todo' y siempre se equivoca",
        "el Pitirre se queja del calor aunque este lloviendo",
        "La Chuleta cuenta algo que le dijo su comadre, que siempre exagera",
        "al Pitirre se le olvida el nombre de la persona con la que habla",
        "La Chuleta interrumpe al Pitirre para corregirle un dato que luego resulta ser ella la equivocada",
    ] + Array(repeating: "(ninguna manía: esta charla es limpia, sin gags recurrentes)", count: 10)

    nonisolated(unsafe) private static var miniDeck: [String] = []
    nonisolated(unsafe) private static var charlaDeck: [String] = []
    // Cada nivel de humor tiene sus propios mazos (si no, al reescribir en suave una pieza bloqueada saldria un formato picante del mazo del otro nivel).
    nonisolated(unsafe) private static var spicyCharlaDeck: [String] = []
    nonisolated(unsafe) private static var darkCharlaDeck: [String] = []
    nonisolated(unsafe) private static var topicDeck: [String] = []
    nonisolated(unsafe) private static var maniaDeck: [String] = []
    nonisolated(unsafe) private static var miniHourDeck: [String] = []
    nonisolated(unsafe) private static var charlaHourDeck: [String] = []
    nonisolated(unsafe) private static var lastHourMention: Date?

    /// ¿Puede esta pieza hablar de la hora y del momento del dia? Solo de vez en cuando (pasados al menos 25 min desde la ultima vez y, aun asi, la mitad
    /// de las veces no): si no, lo dicen en todos los comentarios.
    static func reserveHourSlot() -> Bool {
        if let last = lastHourMention, Date().timeIntervalSince(last) < 25 * 60 { return false }
        guard Int.random(in: 0..<2) == 0 else { return false }
        lastHourMention = Date()
        return true
    }

    /// Al azar y SIN repetir hasta que se agotan todos.
    private static func draw(_ deck: inout [String], from all: [String]) -> String {
        if deck.isEmpty { deck = all.shuffled() }
        return deck.removeLast()
    }

    private static let foodPattern = try? NSRegularExpression(
        pattern: "\\b(?:comid|dieta|arroz|pollo|nevera|hambre|caf[eé]\\b|t[aá]per|tupper|cocin|comer\\b|comerse|comiend|comi[oó]\\b|comiste|cena\\b|cenar|almuerz|pizza|desayun|merienda|habichuela|platos?\\b|fritur|sandwich|hamburg|paella|tortilla|croqueta|bocata)",
        options: [.caseInsensitive]
    )

    private static let clockPattern = try? NSRegularExpression(
        pattern: "\\b(?:casi|sobre|pasadas?|alrededor de) las\\b|\\bson las\\b|\\bde la (?:tarde|mañana|noche|madrugada)\\b|\\bmediod[ií]a\\b|\\blas \\d{1,2}\\b|\\ba las (?:una|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)\\b",
        options: [.caseInsensitive]
    )

    /// Lo que sobra en una pieza segun lo permitido en esta ocasion (hora, nombre de la emisora); `nil` si esta bien. Solo sirve para reintentar.
    private static func styleProblem(_ text: String, allowHour: Bool, allowStation: Bool, tagInsults: Bool = false, bridge: Bool = false, damage: Bool = false, vosotros: Bool = false, invented: Bool = false, album: Bool = false, selfName: Bool = false, closer: Bool = false) -> String? {
        var problems: [String] = []
        if !allowHour, let clockPattern, clockPattern.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)) != nil {
            problems.append("menciona la hora o el momento del dia (en esta pieza no se habla de eso)")
        }
        if !allowStation, text.range(of: "sonar efe eme", options: [.caseInsensitive, .diacriticInsensitive]) != nil {
            problems.append("nombra la emisora (en esta pieza no se nombra)")
        }
        let slang = RadioSlang.violations(in: text)
        if !slang.isEmpty { problems.append("usa muletillas que se han repetido demasiado (\(slang.joined(separator: ", ")))") }
        if tagInsults { problems.append("cierra varias lineas con un insulto suelto al final (\", pendejo\", \", cabron\"): el insulto va dentro de la frase y tiene que ser ingenioso y concreto") }
        if bridge { problems.append("cierra con la formula \"Para [problema], entra/suena [artista] con «cancion»\", que ya se uso en las piezas anteriores: presenta la cancion de otra manera (una pregunta, un contraste o solo su nombre)") }
        if closer { problems.append("cierra con una orden del tipo \"escucha «cancion»\" o \"pon «cancion»\", que ya se uso en las piezas anteriores: presenta la cancion de otra manera (una pregunta, un contraste o solo su nombre)") }
        if invented { problems.append("dice cuantas veces ha escuchado la persona algo (\"N veces esta semana o este mes\") y ese dato no se le dio: quita la cifra") }
        if selfName { problems.append("hace que un locutor diga su propio nombre (Pitirre dice «Pitirre», Chuleta dice «Chuleta»): cada uno se dirige al OTRO") }
        if album { problems.append("nombra un disco o album que no se le dio (se lo ha inventado): no nombres ningun disco, solo el titulo y el artista que se te dan") }
        if damage { problems.append("repite el chiste de que la cancion anterior les ha dejado los oidos, el cuerpo o el cerebro hechos polvo (ya salio en las piezas anteriores): cambia de tema por completo") }
        if vosotros { problems.append("usa formas de vosotros (soltad, poned, sois...): los locutores (los dos boricuas) hablan de ustedes (suelten, pongan)") }
        if hasBannedJoke(text) { problems.append("usa frases prohibidas (\"a ver si aprendes\", \"pocilga\", \"ojala no sea tan... como tu...\", \"terapia urgente\")") }
        guard !problems.isEmpty else { return nil }
        return "\n\nTU INTENTO ANTERIOR " + problems.joined(separator: " y ") + ". Reescribelo sin eso y manteniendo lo demas."
    }

    private static let slangPattern = try? NSRegularExpression(pattern: "¡?\\b(?:wepa|uepa|guepa|dale fuego|dale candela)\\b[!,.]?\\s*", options: [.caseInsensitive])

    /// Quita "wepa" y parecidos (no se quieren) y deja la frase con mayuscula inicial.
    private static func stripBanned(_ line: String) -> String {
        guard let slangPattern else { return line }
        let range = NSRange(line.startIndex..., in: line)
        guard slangPattern.firstMatch(in: line, options: [], range: range) != nil else { return line }
        let result = slangPattern.stringByReplacingMatches(in: line, options: [], range: range, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = result.first, first.isLowercase else { return result }
        return String(first).uppercased() + String(result.dropFirst())
    }

    private static let tagInsultPattern = try? NSRegularExpression(
        pattern: ",\\s*(?:pendejo|pendeja|cabr[oó]n|cabrona|imb[eé]cil|idiota|gilipollas|bruja|in[uú]til)\\s*[.!?¡…]*\\s*(?:<laugh>)?\\s*[.!?]*\\s*$",
        options: [.caseInsensitive]
    )
    private static let bannedJokePattern = try? NSRegularExpression(pattern: "a ver si aprendes|pocilga|ojal[aá] no sea tan|terapia urgente|necesit\\w* (?:una )?terapia|falta (?:una )?terapia", options: [.caseInsensitive])

    /// Cuantas lineas acaban con un insulto suelto (", pendejo"): la pulla facil que no es un chiste.
    static func tagInsults(in turns: [RadioTurn]) -> Int {
        guard let tagInsultPattern else { return 0 }
        return turns.filter { tagInsultPattern.firstMatch(in: $0.text, options: [], range: NSRange($0.text.startIndex..., in: $0.text)) != nil }.count
    }

    /// ¿Hay insultos sueltos de mas? En una pieza de 3 lineas o menos (las minis) ya basta uno; en las demas, dos.
    static func hasTagInsults(in turns: [RadioTurn]) -> Bool {
        tagInsults(in: turns) >= (turns.count <= 3 ? 1 : 2)
    }

    private static let bridgePattern = try? NSRegularExpression(
        pattern: "\\b(?:para|pa)\\b[^.!?¡¿«»]{3,80}[,:]\\s*[^.!?«»]{0,40}\\b(?:entra|entran|suena|suenan|nos suelta|te suelta|ponemos|pongo|vamos con|viene|sigue)\\b|\\b(?:para|pa)\\b[^.!?¡¿«»]{3,70}[,:]?\\s*[«\"]",
        options: [.caseInsensitive]
    )
    private static let bodyDamagePattern = try? NSRegularExpression(
        pattern: "o[ií]dos|t[ií]mpanos|sordera|subwoofer|columna vertebral|menisc|esqueleto|cerebro|neuronas|taladro|chasque",
        options: [.caseInsensitive]
    )
    private static let vosotrosPattern = try? NSRegularExpression(
        pattern: "\\b(?:vosotros|vosotras|vuestr[oa]s?|soltad|poned|ponedme|escuchad|mirad|dejad|venid|sois|teneis|tenéis|vais|estáis|estais|quedaos|callaos|abrid|dadle|bajad|subid|cerrad|sabéis|sabeis|queréis|quereis|haced|decid|cuidaos|preparaos)\\b",
        options: [.caseInsensitive]
    )

    /// La orden de cierre: "escucha «X»", "pon «X»", "dale a «X»" al final de la ultima linea.
    private static let closerPattern = try? NSRegularExpression(
        pattern: "\\b(?:escucha|escuchen|pon|ponle|pongan|ponemos|oye|oigan|dale|dele|denle)\\b[^.!?«»\"]{0,25}[«\"][^»\"]{1,60}[»\"]\\W*$",
        options: [.caseInsensitive]
    )
    /// "N veces" con una referencia de tiempo cerca ("tres veces esta semana", "la has escuchado 5 veces este mes").
    private static let inventedCountPattern = try? NSRegularExpression(
        pattern: "\\b(\\d+|un par de|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce|quince|veinte|treinta|varias|muchas|tantas)\\s+veces\\b[^.!?]{0,40}\\b(?:semana|mes|d[ií]a|hoy|ayer|[uú]ltim[oa]s?|tarde|noche|ma[ñn]ana|a[ñn]o)",
        options: [.caseInsensitive]
    )

    /// ¿La ultima linea cierra con una orden "escucha «X»" / "pon «X»"?
    static func hasCloser(_ turns: [RadioTurn]) -> Bool {
        guard let last = turns.last else { return false }
        return regexHit(closerPattern, last.text)
    }

    /// La frase habla de poner o escuchar musica (la mentira es "la has escuchado 7 veces esta semana"; "lo intente cinco veces esta mañana" no lo es).
    private static let listeningVerbPattern = try? NSRegularExpression(
        pattern: "escuch|\\bpus(?:iste|o|imos)\\b|\\bpon(?:es|e|emos)\\b|reproduc|\\bson[oó]\\b|\\bsuena|o[ií]ste|\\bo[ií]do\\b",
        options: [.caseInsensitive]
    )
    private static let countWords: [String: String] = [
        "un par de": "2", "dos": "2", "tres": "3", "cuatro": "4", "cinco": "5", "seis": "6", "siete": "7", "ocho": "8", "nueve": "9",
        "diez": "10", "once": "11", "doce": "12", "quince": "15", "veinte": "20", "treinta": "30"
    ]

    /// ¿Cuenta cuantas veces ha escuchado la persona algo sin que ese numero venga en los datos reales (`realText`)? Solo cuentan las frases que hablan de escuchar o
    /// poner musica; con el numero tal cual en los datos (en cifras o en letras), vale.
    static func hasInventedCounts(_ turns: [RadioTurn], realText: String) -> Bool {
        guard let inventedCountPattern else { return false }
        let real = realText.lowercased()
        for turn in turns {
            for sentence in turn.text.components(separatedBy: CharacterSet(charactersIn: ".!?¡¿…")) {
                guard regexHit(listeningVerbPattern, sentence) else { continue }
                let range = NSRange(sentence.startIndex..., in: sentence)
                for match in inventedCountPattern.matches(in: sentence, options: [], range: range) {
                    guard let numberRange = Range(match.range(at: 1), in: sentence) else { continue }
                    let word = sentence[numberRange].lowercased()
                    let digits = countWords[word] ?? word
                    if !real.contains(digits + " veces") { return true }
                }
            }
        }
        return false
    }

    /// ¿Algun locutor dice su propio nombre (Pitirre llamandose "Pitirre")? Se dirigen siempre al otro.
    static func hasSelfAddress(_ turns: [RadioTurn]) -> Bool {
        for turn in turns where turn.speaker == "Pitirre" || turn.speaker == "Chuleta" {
            if turn.text.range(of: "\\b\(turn.speaker)\\b", options: [.regularExpression, .caseInsensitive]) != nil { return true }
        }
        return false
    }

    /// "del disco X", "su álbum X", "el álbum «X»": un disco con nombre detras.
    private static let albumNamePattern = try? NSRegularExpression(
        pattern: "(?:\\b(?:del|de su|su|el|este|ese|aquel|nuevo|[uú]ltimo|primer)\\s+(?:nuevo\\s+|[uú]ltimo\\s+|primer\\s+)?(?:disco|[aá]lbum|album)\\s+(?:llamado\\s+|titulado\\s+)?|\\b(?:disco|[aá]lbum|album)\\s+(?:llamado\\s+|titulado\\s+)?(?=[«\"“]))[«\"“]?([\\p{L}0-9ñÑ'’]+)",
        options: [.caseInsensitive]
    )
    /// Palabras que van detras de "disco" sin ser el nombre de uno ("el disco de oro", "su disco entero").
    private static let albumStopWords: Set<String> = [
        "de", "del", "que", "y", "con", "en", "no", "se", "es", "era", "ha", "hay", "completo", "entero", "entera", "nuevo", "anterior", "favorito", "rayado", "a", "la", "lo", "los", "las",
        "por", "para", "ya", "mas", "si", "pero", "como", "cuando", "donde", "al", "un", "una", "o", "ni", "me", "te", "le", "les", "nos", "tambien", "tampoco", "solo", "ese", "este", "ultimo", "primer"
    ]

    /// ¿Nombra un disco o album que no viene en los datos reales (`realText`)? Los locutores se lo inventan ("de su disco X") cuando no se les da; con el disco en los datos vale.
    static func hasInventedAlbum(_ turns: [RadioTurn], realText: String) -> Bool {
        guard let albumNamePattern else { return false }
        func fold(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_ES")) }
        // Solo cuentan los discos que se le dieron ("disco: X"), no el resto de los datos: el titulo de la cancion tambien sale ahi y el invento suele repetirlo.
        var given = ""
        if let givenPattern = try? NSRegularExpression(pattern: "disco: ([^;)\\n]+)", options: []) {
            for match in givenPattern.matches(in: realText, options: [], range: NSRange(realText.startIndex..., in: realText)) {
                if let albumRange = Range(match.range(at: 1), in: realText) { given += " " + realText[albumRange] }
            }
        }
        // Los locutores escriben los discos en fonetico («Miusic Tu Bi Morderd Bay»): con algun disco en los datos no se puede comparar nombre a nombre y no se marca nada.
        if !given.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        let real = fold(given)
        for turn in turns {
            let text = turn.text
            let range = NSRange(text.startIndex..., in: text)
            for match in albumNamePattern.matches(in: text, options: [], range: range) {
                guard let wordRange = Range(match.range(at: 1), in: text) else { continue }
                let word = fold(String(text[wordRange]))
                if albumStopWords.contains(word) { continue }
                if !real.contains(word) { return true }
            }
        }
        return false
    }

    private static func regexHit(_ regex: NSRegularExpression?, _ text: String) -> Bool {
        regex?.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// ¿Presenta la cancion con la formula "Para [problema], entra [artista] con «cancion»"? Solo mira la ultima linea.
    static func hasBridgeFormula(_ turns: [RadioTurn]) -> Bool {
        guard let last = turns.last else { return false }
        return regexHit(bridgePattern, last.text)
    }

    /// ¿Hay el chiste de "la cancion me ha dejado los oidos / el cuerpo / el cerebro hechos polvo"?
    static func hasBodyDamage(_ turns: [RadioTurn]) -> Bool {
        regexHit(bodyDamagePattern, turns.map(\.text).joined(separator: " "))
    }

    /// ¿Algun LOCUTOR habla de vosotros? (los oyentes de WhatsApp de Catalunya si pueden: "poned").
    static func hasVosotros(in turns: [RadioTurn]) -> Bool {
        turns.contains { ($0.speaker == "Pitirre" || $0.speaker == "Chuleta") && regexHit(vosotrosPattern, $0.text) }
    }

    /// Frases hechas que el modelo repite una y otra vez y que no se quieren.
    static func hasBannedJoke(_ text: String) -> Bool {
        guard let bannedJokePattern else { return false }
        return bannedJokePattern.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Escribe con el modelo del humor si `strong`: si no responde (un 503 de "mucha demanda", el tiempo, un limite), reintenta UNA vez a los 3 s (las piezas se escriben con
    /// minutos de adelanto) y despues usa el de siempre. Un bloqueo de Google se deja pasar: lo trata quien llama (reescribe en suave). El informe dice con que modelo se
    /// escribio (`label`: "charla", "mini", "seccion hoy"...) y cuanto tardo.
    static func humorText(system: String, prompt: String, temperature: Double, strong: Bool, strongTimeout: Double, timeout: Double, label: String) async throws -> String {
        let started = Date()
        func took() -> String { String(format: "%.1f", Date().timeIntervalSince(started)) }
        if strong {
            for round in 0..<2 {
                do {
                    let text = try await Gemini.text(system: system, prompt: prompt, temperature: temperature, timeout: strongTimeout, model: RadioSettings.humorModel, thinking: "low")
                    PlaybackReport.record("radio: \(label) escrito con \(RadioSettings.humorModel) en \(took()) s")
                    return text
                } catch let failure as Gemini.Failure where failure.isBlocked {
                    throw failure
                } catch {
                    PlaybackReport.record("radio: el modelo del humor no respondio para \(label) (\(error.localizedDescription))" + (round == 0 ? "; se reintenta en 3 s" : "; se usa el de siempre"))
                    if round == 0 { try? await Task.sleep(nanoseconds: 3_000_000_000) }
                }
            }
        }
        let text = try await Gemini.text(system: system, prompt: prompt, temperature: temperature, timeout: timeout)
        PlaybackReport.record("radio: \(label) escrito con \(RadioSettings.textModel) en \(took()) s")
        return text
    }

    private static let zoneDayKey = "radio.zoneDay"
    private static let zoneLinesKey = "radio.zoneLines"

    private static func dayStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    /// Los datos de la zona que ya salieron HOY.
    private static func usedZoneLines() -> [String] {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: zoneDayKey) == dayStamp() else { return [] }
        return defaults.stringArray(forKey: zoneLinesKey) ?? []
    }

    private static func markZoneLine(_ line: String) {
        let defaults = UserDefaults.standard
        let used = usedZoneLines() + [line]
        defaults.set(dayStamp(), forKey: zoneDayKey)
        defaults.set(used, forKey: zoneLinesKey)
    }

    static func mentionsFood(_ text: String) -> Bool {
        guard let foodPattern else { return false }
        return foodPattern.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: - Comentarios entre canciones

    /// `spoken`: cuando se va a oir el comentario (no ahora: se escribe mientras suena la cancion anterior, unos minutos antes).
    private static func dataBlock(previous: SongItem?, next: SongItem, spoken: Date, allowHour: Bool) -> String {
        var text = "Estan en el estudio: la musica acaba de bajar y la siguiente cancion ya esta lista. Hablan como hablarian de verdad; si no se les ocurre nada que venga a cuento, les basta con anunciarla.\n"
        if let previous {
            text += "Acaba de sonar: \(titleText(previous))\(byArtist(previous))\(songDetail(previous)).\n"
        }
        text += "A continuacion suena: \(titleText(next))\(byArtist(next))\(songDetail(next)).\n"
        if allowHour {
            let weekday = DateFormatter()
            weekday.locale = Locale(identifier: "es_ES")
            weekday.dateFormat = "EEEE"
            let clock = DateFormatter()
            clock.dateFormat = "HH:mm"
            text += "Es \(weekday.string(from: spoken)) y son, mas o menos, las \(clock.string(from: spoken)) (hora aproximada: si la dices, di \"sobre las...\" o \"casi las...\", nunca minutos exactos).\n"
        } else {
            text += "En esta pieza NO hables de la hora, ni del momento del dia, ni del dia de la semana.\n"
        }
        return text
    }

    /// El titulo entre comillas para el prompt. Algunos titulos vienen con las letras separadas ("Q U E V A S H A C E R H O Y ?"): se pasan juntas y se avisa, para que el
    /// locutor lo diga como palabras normales y no lo deletree (informe 251).
    private static func titleText(_ song: SongItem) -> String {
        let tokens = song.title.split(separator: " ")
        let single = tokens.filter { $0.count == 1 && ($0.first?.isLetter ?? false) }.count
        guard tokens.count >= 5, single * 10 >= tokens.count * 7 else { return "«\(song.title)»" }
        return "«\(tokens.joined())» (el titulo viene con las letras separadas: son palabras normales juntas, dilo como tal)"
    }

    /// El disco y el año de una cancion, si se saben (para repasar lo que sono con datos seguros).
    private static func songDetail(_ song: SongItem) -> String {
        var parts: [String] = []
        // Solo un disco que lo parezca: guardadas de antes hay canciones con la duracion ("6:20") o un artista como disco.
        if let album = SongItem.plausibleAlbum(song.album, artists: song.artists.map(\.name)), album.lowercased() != song.title.lowercased(),
           !album.hasSuffix("- Single"), !album.hasSuffix("- EP") {
            parts.append("disco: \(album)")
        }
        if let year = song.year, year > 1900 { parts.append("año: \(year)") }
        return parts.isEmpty ? "" : " (" + parts.joined(separator: "; ") + ")"
    }

    private static func byArtist(_ song: SongItem) -> String {
        song.artistNamesDisplay.isEmpty ? "" : " de \(song.artistNamesDisplay)"
    }

    /// Los turnos de una respuesta JSON. Solo valen los locutores (Pitirre y Chuleta) y, con `allowing`, esos oyentes por nombre; el tono solo si es de la lista.
    static func parseTurns(_ text: String, allowing guests: [String] = []) -> [RadioTurn] {
        guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var list: [Any] = []
        if let array = object as? [Any] {
            list = array
        } else if let dictionary = object as? [String: Any] {
            // Con "ideas" y "lineas" a la vez valen las lineas (un diccionario no tiene orden: no se puede coger "la primera lista").
            if let lines = dictionary["lineas"] as? [Any] {
                list = lines
            } else if let found = dictionary.values.first(where: { $0 is [Any] }) as? [Any] {
                list = found
            }
        }
        let allowed = Set(["Pitirre", "Chuleta"] + guests)
        var turns: [RadioTurn] = []
        for case let item as [String: Any] in list {
            let speaker = item["speaker"] as? String ?? ""
            let line = stripBanned((item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            if allowed.contains(speaker), !line.isEmpty {
                turns.append(RadioTurn(speaker: speaker, text: line, tone: RadioTone.clean(item["tono"])))
            }
        }
        return turns
    }

    /// El texto de una pieza entre dos canciones (vacio si no sale a la tercera). Cada pieza sale de un PLAN: de que va, forma de la conversacion y longitud (ver `RadioShapes`).
    /// `facts`: lo que la radio sabe de la persona (solo para las charlas; "" si la memoria esta apagada).
    /// `extras`: datos reales opcionales (de lo que suena, de tu historial, el tiempo) de los que puede usar UNO.
    /// `allowHour`: si esta pieza puede hablar de la hora y del momento del dia (ver `reserveHourSlot`).
    /// `humor`: solo para reescribir en suave una pieza que Google ha bloqueado; normalmente es el nivel elegido en Ajustes.
    static func piece(kind: RadioPieceKind, previous: SongItem?, next: SongItem, facts: String = "", extras: [String] = [], spoken: Date = Date(), allowHour: Bool = false, humor: RadioHumorLevel? = nil) async -> [RadioTurn] {
        let isMini = kind == .mini
        let level = humor ?? RadioHumor.current
        // Los datos de la zona (titulares locales, LaLiga) no se repiten el mismo dia: la misma noticia en tres piezas seguidas cansa.
        let nearby = RadioWorld.nearbyLines().filter { !usedZoneLines().contains($0) }
        let plan = RadioBlueprint.draw(kind: kind, hasPrevious: previous != nil, hasLocal: !nearby.isEmpty, hasFacts: !facts.isEmpty, humor: level)
        // El nombre de la emisora, solo en una de cada cuatro piezas.
        let allowStation = Int.random(in: 0..<4) == 0
        // De que va: el chiste sale de los mazos de formatos de siempre; lo demas, de su texto fijo (con su dato).
        // Los propositos son los de siempre, con naturalidad (con picante o negro ya no piden "pulla": todo salia como una burla).
        var purpose = plan.purpose.instruction
        var topic = ""
        var mania = ""
        var zoneLine: String?
        switch plan.purpose {
        case .banter:
            if isMini {
                if allowHour {
                    purpose = draw(&miniHourDeck, from: miniHourFormats)
                } else if level == .mild {
                    purpose = draw(&miniDeck, from: miniFormats)
                } else {
                    purpose = RadioHumor.naturalMiniPurpose
                }
            } else {
                if allowHour {
                    purpose = draw(&charlaHourDeck, from: charlaHourFormats)
                } else {
                    switch level {
                    case .mild: purpose = draw(&charlaDeck, from: charlaFormats)
                    case .spicy: purpose = draw(&spicyCharlaDeck, from: RadioHumor.charlaFormats)
                    case .dark: purpose = draw(&darkCharlaDeck, from: RadioHumor.charlaFormats)
                    }
                }
                // Con picante o negro, el tema al azar solo acompaña a la anecdota y no hay manias (empujaban a sacar un sketch sin relacion con la cancion).
                if level == .mild || purpose == RadioHumor.anecdoteFormat { topic = draw(&topicDeck, from: topics) }
                if level == .mild { mania = draw(&maniaDeck, from: manias) }
            }
        case .local:
            zoneLine = nearby.randomElement()
            if let zoneLine { markZoneLine(zoneLine) }
        default:
            break
        }
        // Para el informe: el plan sorteado de esta pieza (de que va, forma, longitud y formato), para saber que la empujo.
        PlaybackReport.record("radio: plan de la \(isMini ? "mini" : "charla"): \(plan.purpose) / \(plan.shape) / \(plan.length)\(isMini ? "" : "; formato «\(purpose.prefix(110))»")\(topic.isEmpty ? "" : "; tema: \(topic)")")
        let system = fichaWith(humor: level) + "\n\n" + rules(for: level, mini: isMini)
        var notice = ""
        var best: [RadioTurn] = []
        var bestTopic: String?
        // Si ningun intento cumple la longitud, se usa el mas cercano (recortado) antes que dejar el paso sin voz.
        var lengthFallback: [RadioTurn] = []
        var fallbackTopic: String?
        // Con picante o negro, las charlas las escribe el modelo del humor (las minis, naturales y sencillas, el de siempre).
        let strong = kind == .charla && level != .mild && RadioSettings.strongChats
        // De donde es el artista (Puerto Rico, la tierra de los dos), si MusicBrainz lo sabe: dato real y opcional (ver `RadioOrigin`).
        let origin = await RadioOrigin.block(previous: previous, next: next)
        for attempt in 0..<3 {
            var prompt = "Escribe la PIEZA que suena entre dos canciones.\n"
            prompt += dataBlock(previous: previous, next: next, spoken: spoken, allowHour: allowHour)
            prompt += origin
            prompt += allowStation ? "Puedes nombrar la emisora UNA vez, solo si cabe natural.\n" : "En esta pieza NO nombres la emisora.\n"
            prompt += "PLAN DE ESTA PIEZA (respetalo):\n- DE QUE VA: \(purpose)\n- FORMA: \(plan.shape.instruction)\n- LONGITUD: \(plan.length.instruction)\n"
            if !topic.isEmpty { prompt += "TEMA DE ESTA VEZ (opcional): \(topic).\n" }
            if !mania.isEmpty { prompt += "MANIA DE ESTA VEZ (opcional, solo si cabe natural; no la fuerces): \(mania).\n" }
            if let zoneLine { prompt += "DATO DE LA ZONA (usa SOLO este dato, tal cual, sin inventar nada mas): \(zoneLine)\n" }
            prompt += "Recuerda: solo conoces esos datos; no inventes nada mas sobre las canciones ni los artistas."
            if !extras.isEmpty {
                prompt += "\n\nDATOS REALES EXTRA (usa UNO solo, tal cual, y solo si cabe natural):\n" + extras.map { "- " + $0 }.joined(separator: "\n")
            }
            if !facts.isEmpty { prompt += "\n\n" + facts }
            prompt += RadioHistory.promptBlock(count: 6) + RadioNotebook.promptBlock() + notice
            let json: String
            do {
                json = try await humorText(system: system, prompt: prompt, temperature: level == .mild ? 1.2 : 1.1, strong: strong, strongTimeout: 25, timeout: 12, label: kind == .charla ? "charla" : "mini")
            } catch let failure as Gemini.Failure where failure.isBlocked && level != .mild {
                // Google se ha negado: la pieza se vuelve a escribir en suave (con su propio plan), para no quedarse sin ella.
                PlaybackReport.record("radio: pieza bloqueada por Google con humor \(RadioHumor.name(level)); se reescribe en suave")
                return await piece(kind: kind, previous: previous, next: next, facts: facts, extras: extras, spoken: spoken, allowHour: allowHour, humor: .mild)
            } catch {
                break
            }
            let turns = parseTurns(json)
            let words = turns.reduce(0) { $0 + $1.text.split(separator: " ").count }
            let all = turns.map(\.text).joined(separator: " ")
            if let problem = plan.length.problem(words: words, lines: turns.count) {
                if !turns.isEmpty, !mentionsFood(all) {
                    lengthFallback = turns
                    fallbackTopic = parseTopic(json)
                }
                PlaybackReport.record("radio: \(kind == .charla ? "charla" : "mini") se reescribe: longitud (\(words) palabras en \(turns.count) lineas)")
                notice = "\n\nTU INTENTO ANTERIOR " + problem
                continue
            }
            if mentionsFood(all) {
                notice = "\n\nTU INTENTO ANTERIOR HABLABA DE COMIDA. Reescribelo desde cero sin mencionar nada de comer, beber ni cocina."
                best = []
                bestTopic = nil
                continue
            }
            // La forma, la hora, la emisora y las muletillas se comprueban "suave": se reintenta y, al ultimo intento, sale igual.
            let shapeProblem = plan.shape.problem(in: turns)
            // La formula de presentar la cancion y el chiste del "oidos hechos polvo" solo cuentan si ya salieron en las ultimas 3 piezas (repetirse es lo que cansa).
            let recentPieces = Array(RadioHistory.all().suffix(3))
            let bridgeRepeat = hasBridgeFormula(turns) && recentPieces.contains(where: hasBridgeFormula)
            let damageRepeat = hasBodyDamage(turns) && recentPieces.contains(where: hasBodyDamage)
            let vosotrosHit = hasVosotros(in: turns)
            let closerRepeat = hasCloser(turns) && recentPieces.contains(where: hasCloser)
            let realText = (extras + [facts]).joined(separator: " ")
            let albumHit = hasInventedAlbum(turns, realText: realText)
            let selfHit = hasSelfAddress(turns)
            let inventedHit = hasInventedCounts(turns, realText: realText)
            let styleNotice = styleProblem(
                all, allowHour: allowHour, allowStation: allowStation, tagInsults: level != .mild && hasTagInsults(in: turns),
                bridge: bridgeRepeat, damage: damageRepeat, vosotros: vosotrosHit, invented: inventedHit, album: albumHit, selfName: selfHit, closer: closerRepeat
            )
            if attempt < 2, bridgeRepeat || damageRepeat || vosotrosHit || inventedHit || albumHit || selfHit || closerRepeat {
                var motives: [String] = []
                if inventedHit { motives.append("inventa escuchas") }
                if albumHit { motives.append("inventa el nombre de un disco") }
                if selfHit { motives.append("un locutor dice su propio nombre") }
                if closerRepeat { motives.append("cierre con orden «escucha/pon» repetido") }
                if bridgeRepeat { motives.append("formula de presentar la cancion repetida") }
                if damageRepeat { motives.append("chiste de oidos hechos polvo repetido") }
                if vosotrosHit { motives.append("vosotros") }
                PlaybackReport.record("radio: \(kind == .charla ? "charla" : "mini") se reescribe: " + motives.joined(separator: ", "))
            }
            if attempt < 2, shapeProblem != nil || styleNotice != nil {
                PlaybackReport.record("radio: \(kind == .charla ? "charla" : "mini") se reescribe: " + (shapeProblem != nil ? "forma (\(String((shapeProblem ?? "").prefix(70))))" : "aviso de estilo"))
                best = turns  // si los reintentos fallan por otra cosa, esta vale
                bestTopic = parseTopic(json)
                notice = (styleNotice ?? "") + (shapeProblem.map { "\n\nLA FORMA NO SE CUMPLE: " + $0 + "." } ?? "")
                continue
            }
            best = turns
            bestTopic = parseTopic(json)
            break
        }
        if best.isEmpty, !lengthFallback.isEmpty {
            best = plan.length.trimmed(lengthFallback)
            bestTopic = fallbackTopic
        }
        // Una cifra de escuchas o un disco inventado no salen al aire aunque se acaben los intentos: mejor ese hueco solo con musica.
        if !best.isEmpty {
            let realText = (extras + [facts]).joined(separator: " ")
            if hasInventedCounts(best, realText: realText) {
                PlaybackReport.record("radio: \(kind == .charla ? "charla" : "mini") descartada: seguia inventando cuantas veces has escuchado algo")
                return []
            }
            if hasInventedAlbum(best, realText: realText) {
                PlaybackReport.record("radio: \(kind == .charla ? "charla" : "mini") descartada: seguia inventando el nombre de un disco")
                return []
            }
        }
        if !best.isEmpty {
            RadioHistory.add(best)
            if let bestTopic { RadioNotebook.add(bestTopic) }
        }
        return best
    }

    /// El campo "tema" de la respuesta de una pieza (de que ha ido), para el cuaderno del programa.
    static func parseTopic(_ text: String) -> String? {
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let topic = (object["tema"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty else { return nil }
        return String(topic.prefix(80))
    }

    /// Una frase corta para recordar de una charla (algo que quedo pendiente o un gag), para retomarla otro dia. Vacia si no sale.
    static func recallNote(for turns: [RadioTurn]) async -> String {
        let text = turns.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n")
        let system = "Resumes una charla de radio para que los locutores la recuerden otro dia. Devuelve SOLO un JSON {\"nota\": \"...\"} con UNA frase de maximo 14 palabras: lo que quedo pendiente o el gag, solo lo que se dijo en la charla; sin inventar nada."
        guard let json = try? await Gemini.text(system: system, prompt: text, temperature: 0.3, timeout: 8),
              let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let note = object["nota"] as? String else { return "" }
        return note
    }

    // MARK: - Frases fijas (se generan una vez y se guardan)

    /// La pregunta con la que empieza la radio (varias, para que no suene siempre igual).
    static let questions: [[RadioTurn]] = [
        [RadioTurn(speaker: "Pitirre", text: "¡Sónar efe eme en el aire! Dime, nene, ¿qué te ponemos hoy?"),
         RadioTurn(speaker: "Chuleta", text: "Y no digas lo que sea, eh. Que aquí se viene a pedir.")],
        [RadioTurn(speaker: "Chuleta", text: "¡Buenas! Bienvenido a la radio. ¿Qué quieres escuchar?"),
         RadioTurn(speaker: "Pitirre", text: "Tú mandas, nosotros ponemos los discos.")],
        [RadioTurn(speaker: "Pitirre", text: "Sónar efe eme, a tu servicio. ¿Qué se te antoja hoy?"),
         RadioTurn(speaker: "Chuleta", text: "Dinos un estilo, una época, un artista... y a darle.")],
        [RadioTurn(speaker: "Chuleta", text: "Mira quién llegó. ¿Qué vamos a poner, jefe?"),
         RadioTurn(speaker: "Pitirre", text: "Pide sin miedo, que la casa invita.")]
    ]

    /// Mientras se prepara la respuesta.
    static let fillers: [RadioTurn] = [
        RadioTurn(speaker: "Pitirre", text: "Dame un segundito, que miro en el cajón de los discos."),
        RadioTurn(speaker: "Chuleta", text: "Espérate, que ya lo busco."),
        RadioTurn(speaker: "Pitirre", text: "Uy, buena petición. Ahorita te lo pongo.")
    ]

    /// Una pregunta ya guardada; si no hay ninguna, se genera la primera ahora (la unica vez que hay que esperar).
    static func question() async -> RadioClip? {
        let order = questions.shuffled()
        for turns in order {
            if let cached = RadioVoice.cachedClip(turns, fixed: true) { return cached }
        }
        return await RadioVoice.clip(order[0], fixed: true, timeout: 12)
    }

    static func cachedFiller() -> RadioClip? {
        for filler in fillers.shuffled() {
            if let cached = RadioVoice.cachedClip([filler], fixed: true) { return cached }
        }
        return nil
    }

    /// Deja guardadas las frases fijas (con una pausa entre peticiones para no pasarse del limite por minuto). Devuelve cuantas ha generado.
    static func prewarm() async -> Int {
        var items: [(turns: [RadioTurn], style: String?)] = []
        for question in questions { items.append((turns: question, style: nil)) }
        for filler in fillers { items.append((turns: [filler], style: nil)) }
        var made = 0
        for item in items {
            if RadioVoice.cachedClip(item.turns, style: item.style, fixed: true) != nil { continue }
            try? await Task.sleep(nanoseconds: 6_500_000_000)
            if await RadioVoice.clip(item.turns, style: item.style, fixed: true) != nil { made += 1 }
        }
        return made
    }
}
