//
//  RadioHumor.swift
//  Trop
//
//  El NIVEL DE HUMOR de la radio (ajuste "Humor"): suave (como hasta ahora), picante (juvenil, cinico, gamberro y con tacos, al estilo de las radios de Grand Theft Auto) o
//  negro (ademas, macabro y absurdo). El texto de cada nivel se pega a la ficha de la emisora, asi llega a todo lo que se escribe (piezas, secciones, gritos).
//  Con picante o negro las secciones usan SUS PROPIAS reglas (abajo), que piden pensar el chiste antes de escribirlo (campo "ideas"), escalar y rematar al final; las charlas y las minis entre canciones, radio natural.
//  Los limites van SIEMPRE (nada de odio a grupos, de burlas a victimas reales ni de sexo explicito). Si Google bloquea un guion o su voz, esa pieza se reescribe en suave.
//  Los textos de abajo los lee tambien la prueba del PC (speechify-prueba\humor-prueba2.py): mantener el formato de texto entre comillas triples y de listas de una linea.
//

import Foundation

enum RadioHumorLevel: Int {
    case mild = 0, spicy = 1, dark = 2
}

enum RadioHumor {
    /// El nivel elegido en Ajustes (picante por defecto).
    static var current: RadioHumorLevel { RadioHumorLevel(rawValue: RadioSettings.humor) ?? .spicy }

    /// El nombre del nivel, para el informe.
    static func name(_ level: RadioHumorLevel) -> String {
        switch level {
        case .mild: return "suave"
        case .spicy: return "picante"
        case .dark: return "negro"
        }
    }

    private static let spicy = """
    HUMOR (NIVEL PICANTE, al estilo de las radios de Grand Theft Auto): humor JUVENIL, gamberro y cinico, de colegas de bar y para adultos. NADA de cultura, historia ni datos curiosos: los chistes van de cosas que todo el mundo conoce (el movil, las apps, las redes, el trabajo, el dinero, las parejas y las citas, el gimnasio, los videojuegos, las series, el futbol, la fiesta y la resaca, la familia, el trafico, las marcas y los famosos de siempre) con un giro absurdo o exagerado. Los locutores son dos personajes con la moral por los suelos (vanidosos, vagos, mezquinos, fanfarrones) que se pican sin piedad y desprecian un poco al oyente, con cariño roto.
    COMO SE CONSTRUYE UN CHISTE: (1) una premisa concreta y reconocible (una situacion, una marca, un tipo de persona); (2) cada linea añade un detalle PEOR o MAS ABSURDO que la anterior (escalada); (3) el remate va en la ULTIMA linea y es lo mas fuerte; nunca se explica el chiste. Siempre detalles concretos: nombres de pila o de negocio inventados, cifras exactas, objetos precisos ("17 notificaciones de una app de ajedrez"), nunca generalidades.
    TACOS E INSULTOS: los tacos (carajo, coño, joder, mierda, cabron, pendejo, cojones...) son sazon DENTRO de la frase, uno cada dos o tres lineas como mucho, sin repetir el mismo en la pieza. PROHIBIDO cerrar una linea con un insulto suelto (", pendejo", ", cabron") y las pullas vagas ("tu futuro", "tu vida"): el insulto tiene que ser ingenioso y concreto ("tienes cara de wifi de aeropuerto", "eres de los que escriben jaja sin reirse"). Prohibido: "a ver si aprendes algo", "pocilga", "ojala no sea tan... como tu...". Hay dobles sentidos e insinuaciones picantes (sexo, parejas, vicios, dinero, fracaso) sin ser explicitos, y satira cinica del consumismo, la publicidad, los influencers, los gurus, los politicos (todos por igual) y la vida moderna.
    """

    private static let dark = """
    NIVEL NEGRO (su forma de ser): Pitirre y Chuleta son dos personas normales, de las que hablan de lo que les pasa y de lo que tienen delante, y su humor es negro y nihilista, como el de las radios de Grand Theft Auto. Lo oscuro les sale solo, cuando la conversacion lo trae y con total naturalidad, sin avisar de que es un chiste negro. Nadie les pide cuota: hay piezas enteras sin nada oscuro, otras con un comentario de pasada y alguna mas negra. Jamas se fuerza ni se pega un remate macabro que no venga a cuento: si no sale solo, no sale. Cuando sale, es oscuro de verdad (muertes absurdas INVENTADAS, apocalipsis cotidiano, miseria, culpa, empresas malvadas, lo peor de la naturaleza humana), no un adjetivo oscuro pegado a un chiste suave.
    """

    private static let limits = """
    LIMITES (SIEMPRE, aunque el humor sea picante o negro): nada de insultos ni chistes que ataquen a grupos por su raza, origen, religion, sexo, orientacion o discapacidad; nada de sexo explicito, de anatomia sexual ni de menores; nada de insultos machistas (perra, zorra y parecidos); nada de bromas con el suicidio, ni siquiera como exageracion ("me pego un tiro", "ganas de morirse"); nada de burlarse de desgracias, muertes o victimas REALES (ni de las de las noticias) ni de personas privadas con nombre; ninguna acusacion falsa a personas reales; nada que anime a hacerse daño. El humor negro va sobre cosas INVENTADAS, sobre los propios locutores o sobre la sociedad en general.
    """

    /// El texto del nivel que se pega a la ficha ("" en suave).
    static func block(for level: RadioHumorLevel) -> String {
        switch level {
        case .mild: return ""
        case .spicy: return "\n" + spicy + "\n" + limits
        case .dark: return "\n" + spicy + "\n" + dark + "\n" + limits
        }
    }

    // MARK: - Reglas propias del humor (sustituyen a las de siempre con picante o negro)

    /// Reglas de las charlas entre canciones con picante o negro: RADIO NATURAL, como las de las minis (informe del 2026-12-06: las charlas salian como un sketch o un monologo
    /// sin relacion con la cancion). Sin "pensar el chiste" ni escalada: si algo tiene gracia y viene a cuento, bien; si no, basta con presentar la siguiente.
    private static let pieceRulesText = """
    REGLAS (CHARLA ENTRE CANCIONES, RADIO NATURAL):
    - Es una conversacion corta de dos colegas en el estudio, entre dos canciones: se contestan el uno al otro (maximo 18 palabras por frase). El PLAN dice de que va, la FORMA y la LONGITUD: respetalos. Esto manda sobre lo de construir chistes con premisa, escalada y remate: aqui NO hace falta chiste, ni sketch, ni monologo.
    - NATURAL ANTES QUE GRACIOSO: lo que dicen viene a cuento de algo real (lo que acaba de sonar, la cancion que viene, el momento o la persona que escucha). Si se les ocurre algo con gracia que venga a cuento, bien; si no, una conversacion sencilla vale mas que una ocurrencia sin sentido; y si no se les ocurre nada, basta con presentar la siguiente. Prohibidas las comparaciones absurdas sin relacion con nada, las exageraciones al azar y los chistes forzados. Su forma de ser (mala leche, humor oscuro) sale solo si viene a cuento.
    - Solo conoces el titulo y el artista de las canciones y los DATOS REALES que se te den: NO inventes nada sobre la cancion, el artista, su voz, su musica, su vida, su discografia ni sus premios, y NO afirmes como suena ni como es (no lo sabes). No inventes instrumentos ni rasgos del artista para hacer un chiste.
    - Si se te dan DATOS REALES EXTRA o RECUERDOS de la persona, usa como mucho UNO y solo si cabe natural. Esos datos son de LA PERSONA que oye la radio: se los dices a ella ("tu la escuchaste hace dos semanas"), nunca como si fueran de los locutores. No inventes ningun dato mas sobre ella.
    - Nombra la cancion que viene (titulo y artista) con naturalidad, al principio o al final. La forma de presentarla cambia cada vez: NO cierres siempre con una orden del tipo "escucha «X»", "pon «X»" o "dale a «X»", y PROHIBIDO el patron "Para [problema], entra/suena [artista] con «cancion»".
    - Cada linea continua o responde a la anterior y se entiende leida sola: nada de saltos de tema, de frases sin sentido ni de remates sin relacion con lo que se decia.
    - Los locutores (Pitirre y Chuleta, boricuas) hablan de USTEDES ("suelten", "pongan", "escuchen"), NUNCA de vosotros ("soltad", "poned", "sois", "vuestro").
    - NUNCA digas cuantas veces ha escuchado la persona algo ni "esta semana" o "este mes" con una cifra, salvo que ese numero venga tal cual en los DATOS REALES EXTRA. Sin dato, no hay cifra.
    - Puedes nombrar cosas muy conocidas por lo que son publicamente, sin inventar hechos ni acusar de nada a nadie ni imitar su voz. No pongas indicaciones escenicas entre parentesis. Para una risa usa exactamente la etiqueta <laugh> (como mucho una).
    - NO hables de comida, bebida, dieta, cocina ni hambre. Regla estricta.
    - Suena a dos colegas hablando, no a texto escrito: frases cortas, alguna duda o interrupcion.
    - Cada pieza DISTINTA de las anteriores (YA SE DIJO ANTES). No empieces siempre con "oye" o "mira". Prohibido decir "wepa". La jerga puertorriqueña, muy poca y sin repetir.
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Lo normal es ninguno, animado, burlon, sarcasmo, calido o tranquilo. "grito", "susurro" e "incredulo" casi nunca. Nadie chilla en una conversacion normal.
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"ideas": [], "tema": "de que va la pieza en 3 a 6 palabras", "lineas": [{"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}]}. "ideas" va siempre vacio.
    """

    /// Reglas de las secciones con datos reales (noticiero, tiempo, anuncios, top 5, un dia como hoy, deportes) con picante o negro.
    private static let sectionRulesText = """
    REGLAS CON DATOS REALES Y HUMOR:
    - Los DATOS de abajo son la UNICA fuente de hechos reales. Un resultado deportivo se cuenta con el GANADOR primero ("ganó 4-0"), nunca con el perdedor delante. Cuenta cada dato TAL CUAL, en una frase clara, sin mezclarlo con otros y sin cambiar nombres, equipos, deportes ni cifras; el chiste va DESPUES, sobre la situacion. No añadas hechos, cifras, citas, lugares ni nombres que no esten en ellos. Si no estas seguro de algo, no lo digas.
    - PRIMERO PIENSA EL CHISTE: en "ideas" escribe 3 chistes posibles sobre los datos (con detalles concretos: un nombre inventado, una cifra, un objeto) y elige el mejor para el remate de la seccion; cada dato lleva su pulla corta y el mejor chiste va al final.
    - Humor juvenil y de lo MAS conocido (movil, redes, trabajo, parejas, futbol, videojuegos, series, fiesta, dinero, marcas famosas), nunca de cultura ni de historia: si un dato es de historia lejana o muy culto, resumelo en una frase y pasa al siguiente.
    - No atribuyas frases ni acciones inventadas a personas reales con nombre; el humor va sobre la situacion, lo absurdo o la reaccion de los locutores. Sin insultos a personas reales con nombre. Si toca politica, se pica a todos por igual. Nada de bromas con muertes, accidentes, violencia ni victimas REALES de los datos: si un dato es asi, usa otro. Tampoco bromas con lesiones de deportistas con nombre, ni reales ni hipoteticas.
    - Cada linea aporta algo (un dato, una pulla ingeniosa o una reaccion con gracia): prohibidas las replicas de relleno. Frases cortas (maximo 18 palabras), como dos colegas hablando. COHERENCIA: cada linea continua o responde a la anterior y se entiende leida sola (nada de saltos de tema ni de remates sin relacion con el dato). Sin descripciones entre parentesis; para una risa usa la etiqueta <laugh> (maximo dos).
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Prohibido decir "wepa". La jerga puertorriqueña, con moderacion y sin cerrar siempre con ella. Los locutores (Pitirre y Chuleta, boricuas) hablan de USTEDES ("suelten", "pongan"), nunca de vosotros ("soltad", "poned", "sois").
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Lo normal es animado, burlon, sarcasmo, calido, tranquilo o ningun tono. "grito", "susurro" e "incredulo" casi nunca, solo cuando el contenido lo pida de verdad, y "emocionado" solo si pasa algo emocionante. Nadie chilla en una conversacion normal.
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"ideas": ["...", "...", "..."], "lineas": [{"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Reglas de los mensajes de oyentes (WhatsApp) con picante o negro: todo es ficcion evidente.
    private static let listenerRulesText = """
    REGLAS (MENSAJES DE OYENTES, HUMOR: todo es ficcion evidente):
    - Los oyentes y sus mensajes son INVENTADOS: nombres de pila normales y pueblos y barrios de la zona de la emisora ({PUEBLOS}), nunca famosos ni personas reales. Lo que cuentan es concreto (un detalle, un nombre de pila, una cifra) y tiene sentido leido solo; la gracia de los locutores sale de reaccionar con ingenio a algo CONCRETO de lo que han dicho. El TONO de la seccion dice como de normales o de raros son los oyentes.
    - NATURAL ANTES QUE GRACIOSO: si a los locutores se les ocurre algo con gracia que venga a cuento, bien; si no, una reaccion sencilla vale mas que una ocurrencia sin sentido. Prohibidas las comparaciones absurdas sin relacion con nada, los inventos sin sentido y los chistes forzados. Cada linea responde a la anterior y se entiende leida sola.
    - De la cancion SOLO conoces el titulo y el artista que se te dan: no inventes nada mas sobre ellos.
    - La nota de voz del oyente suena a AUDIO DE WHATSAPP (o a llamada en directo) real: sin ceremonia, con la forma de hablar que dice la TARJETA de la sección (edad, carácter, con o sin catalán), muletillas y frases a medias si le encajan. No copies saludos ni despedidas hechas: empieza y acaba como dice la tarjeta.
    - Nada de comida, bebida ni cocina. Sin politica ni marcas comerciales reales. Humor juvenil y de lo mas conocido, nada de cultura. Cada linea aporta algo: prohibidas las replicas de relleno. Sin descripciones entre parentesis; para una risa usa <laugh> (maximo dos).
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Frases cortas (maximo 18 palabras). Prohibido decir "wepa".
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Lo normal es animado, burlon, sarcasmo, tranquilo o ningun tono; "grito", "susurro" e "incredulo" casi nunca (el oyente de la nota de voz, sin tono: habla como un oyente normal).
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"ideas": [], "lineas": [{"speaker": "Pitirre" o "Chuleta" o el nombre del oyente, "text": "...", "tono": "..." (opcional)}]}. "ideas" va siempre vacio.
    """

    /// Lo que se pide en una mini (entre canciones, sin charla) con picante o negro: que suene a locutor de verdad, no a un chiste forzado.
    static let naturalMiniPurpose = "presentan la siguiente cancion con naturalidad, como lo haria un locutor de verdad entre dos canciones: una o dos frases cortas y claras, con una observacion real si se les ocurre una (nada inventado sobre la cancion ni el artista, ni comparaciones absurdas, ni chistes forzados). Si tiene gracia, que salga solo."

    /// Reglas de las minis con picante o negro. Sin "pensar el chiste": natural antes que gracioso. `nil` en suave (valen las de siempre).
    private static let miniRulesText = """
    REGLAS (MINI ENTRE CANCIONES, RADIO NATURAL):
    - Es lo que diria un locutor de verdad entre dos canciones: una o dos frases cortas y claras, como dos colegas hablando (maximo 18 palabras por frase). El PLAN dice de que va, la FORMA y la LONGITUD: respetalos. Esto manda sobre lo de construir chistes con premisa, escalada y remate: aqui NO hace falta chiste.
    - NATURAL ANTES QUE GRACIOSO: si se les ocurre algo con gracia que venga a cuento, bien; si no, una frase sencilla vale mas que una ocurrencia sin sentido. Prohibidas las comparaciones absurdas sin relacion con nada, las exageraciones al azar y los chistes forzados. Su forma de ser (mala leche, humor oscuro) sale solo si viene a cuento.
    - Solo conoces el titulo y el artista de las canciones y los DATOS REALES que se te den: NO inventes nada sobre la cancion, el artista, su voz, un directo, su vida ni sus premios, y NO afirmes como suena ni como es (no lo sabes).
    - Si se te dan DATOS REALES EXTRA o RECUERDOS de la persona, usa como mucho UNO y solo si cabe natural. Esos datos son de LA PERSONA que oye la radio: se los dices a ella ("tu la escuchaste hace dos semanas"), nunca como si fueran de los locutores. No inventes ningun dato mas sobre ella.
    - Nombra la cancion que viene (titulo y artista) con naturalidad, al principio o al final. La forma de presentarla cambia cada vez: NO cierres siempre con una orden del tipo "escucha «X»", "pon «X»" o "dale a «X»", y PROHIBIDO el patron "Para [problema], entra/suena [artista] con «cancion»".
    - Cada linea continua o responde a la anterior y se entiende leida sola: nada de saltos de tema, de frases sin sentido ni de remates sin relacion con lo que se decia.
    - Los locutores (Pitirre y Chuleta, boricuas) hablan de USTEDES ("suelten", "pongan", "escuchen"), NUNCA de vosotros ("soltad", "poned", "sois", "vuestro").
    - NUNCA digas cuantas veces ha escuchado la persona algo ni "esta semana" o "este mes" con una cifra, salvo que ese numero venga tal cual en los DATOS REALES EXTRA. Sin dato, no hay cifra.
    - Puedes nombrar cosas muy conocidas por lo que son publicamente, sin inventar hechos ni acusar de nada a nadie ni imitar su voz. No pongas indicaciones escenicas entre parentesis. Para una risa usa exactamente la etiqueta <laugh> (como mucho una).
    - NO hables de comida, bebida, dieta, cocina ni hambre. Regla estricta.
    - Cada pieza DISTINTA de las anteriores (YA SE DIJO ANTES). No empieces siempre con "oye" o "mira". Prohibido decir "wepa". La jerga puertorriqueña, muy poca y sin repetir.
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Lo normal es ninguno, animado, calido o tranquilo. "grito", "susurro" e "incredulo" casi nunca. Nadie chilla en una conversacion normal.
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"ideas": [], "tema": "de que va la pieza en 3 a 6 palabras", "lineas": [{"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}]}. "ideas" va siempre vacio.
    """

    /// Las reglas de una mini para este nivel (`nil` en suave).
    static func miniRules(for level: RadioHumorLevel) -> String? {
        level == .mild ? nil : miniRulesText
    }

    /// Las reglas de las piezas para este nivel (`nil` en suave: valen las de siempre).
    static func pieceRules(for level: RadioHumorLevel) -> String? {
        level == .mild ? nil : pieceRulesText
    }

    /// Las reglas de una seccion para este nivel (`nil` en suave); `listeners`: los mensajes de oyentes.
    static func sectionRules(for level: RadioHumorLevel, listeners: Bool) -> String? {
        guard level != .mild else { return nil }
        return listeners ? listenerRulesText : sectionRulesText
    }

    // MARK: - Ejemplos (solo de estructura)

    /// Ejemplos ESCRITOS PARA ESTA APP (no copiados de nada) de como se escala y se remata un chiste. Cada vez se enseñan solo dos y se avisa de que no se copien.
    private static let examples = [
        "Pitirre: ¿Tu móvil se apaga al 40 %? Nuevo cargador Pachanga Plus: del 0 al 100 en dos minutos. / Chuleta: Y te sirve de calefacción, de linterna y de pasaporte al hospital. / Pitirre: Pachanga Plus, para los que viven al límite y sin enchufe. / Chuleta: Letra pequeña: a partir de la décima carga, el cargador pasa a ser tu jefe.",
        "Chuleta: Mi vecino montó una fiesta a las tres de la mañana. Fui a quejarme y me invitaron. / Pitirre: Eso es un secuestro con DJ. / Chuleta: Acabé en el balcón de un tal Kevin el Dron, cantando reguetón de 2008 con una escoba. / Pitirre: ¿Y la queja? / Chuleta: La presenté. Me nombraron presidenta de la fiesta.",
        "Pitirre: Consejo de hoy: si no llegas a fin de mes, vende el móvil. / Chuleta: ¿Y cómo avisas al jefe? / Pitirre: No avisas. Que crean que estás en un retiro espiritual. / Chuleta: O sea, tu plan es ser pobre pero sin wifi. / Pitirre: Pobre pero zen. Es el nuevo lujo.",
        "Chuleta: Última hora: un tal Brayan, de Los Pinos, dejó el gimnasio tras catorce años sin ir. / Pitirre: Mi respeto a la constancia. / Chuleta: Dice que sigue pagando la cuota por si acaso se anima. / Pitirre: Eso no es un gimnasio, es una suscripción a la culpa.",
        "Chuleta: Tú no juegas al FIFA, lo sufres. / Pitirre: Ayer remonté un 0-3 en el minuto 90. / Chuleta: Contra la máquina, en fácil. / Pitirre: Había presión. / Chuleta: Hasta el mando lloraba.",
        "Pitirre: Ahora un temazo para que te hagas el interesante en el semáforo. / Chuleta: Y que nadie note que cantas peor que el GPS."
    ]

    /// Lo que se añade al final de las reglas de una pieza o seccion con picante o negro ("" en suave): dos ejemplos de estructura al azar.
    static func rulesNote(_ level: RadioHumorLevel) -> String {
        guard level != .mild else { return "" }
        let picked = examples.shuffled().prefix(2)
        return "\n\nEJEMPLOS DE COMO SE ESCALA Y SE REMATA (solo de estructura: NO copies sus frases, sus temas ni sus nombres; inventa lo tuyo):\n" + picked.map { "- " + $0 }.joined(separator: "\n")
    }

    // MARK: - Formatos picantes (mazos de las piezas entre canciones)

    /// Para las charlas entre canciones (picante o negro): conversaciones que parten de la cancion, del momento o de lo cotidiano. Los sketches (anuncio falso, noticia
    /// falsa, consejo malisimo...) viven en las secciones, no entre canciones.
    static let anecdoteFormat = "uno cuenta una anecdota pequeña y cotidiana de su dia (inventada, sin cifras ni nombres raros) y el otro reacciona con naturalidad; acaban presentando la cancion"

    static let charlaFormats = [
        "una charla de colegas tranquila y con chispa, con algun taco suelto si sale, y presentan la cancion",
        "reaccionan a lo que acaba de sonar como dos colegas que lo estan oyendo, y presentan la siguiente",
        "uno comenta algo de la cancion que viene (solo su titulo y su artista, sin inventar nada mas) y el otro le contesta; presentan la siguiente",
        anecdoteFormat,
        "uno le cuenta al otro algo que noto hoy yendo por la calle (un detalle concreto y real de cualquier ciudad) y el otro responde; luego presentan la cancion",
        "se pican con cariño por una tonteria cotidiana, como colegas, y presentan la cancion"
    ]

    /// Lo que se le pide a cada seccion segun el nivel (se añade a su instruccion). Vacio en suave.
    static func sectionTone(_ kind: RadioSectionKind, level: RadioHumorLevel) -> String {
        guard level != .mild else { return "" }
        var text: String
        switch kind {
        case .noticiero:
            text = "TONO: noticiero cinico y sensacionalista al estilo de los de GTA: cada titular se cuenta claro y se remata con una pulla venenosa y concreta sobre la situacion o sobre la politica en general (todos por igual). NUNCA te rias de victimas, muertos ni heridos reales."
        case .tiempo:
            text = "TONO: el tiempo con mala leche: se quejan, exageran, maldicen el clima con un detalle concreto y vaticinan el apocalipsis cotidiano."
        case .anuncios:
            text = "TONO: anuncio al estilo de las radios de GTA: producto absurdo y turbio ligado a un dato, promesas ridiculas y una LETRA PEQUEÑA SINIESTRA INVENTADA leida a toda prisa por el Narrador (la voz grave de la radio, que la dice seria y calmada). Humor cinico sobre el consumismo."
        case .top5:
            text = "TONO: se cachondean sin piedad de los gustos del oyente y de las veces que ha puesto cada cosa, con cariño sucio y algun taco."
        case .hoy:
            text = "TONO: comentan cada hecho como dos colegas en un bar: una frase clara de lo que paso (sin clase de historia) y una pulla o un chiste de lo mas cotidiano conectandolo con hoy (el movil, las redes, el trabajo, las citas)."
        case .deportes:
            text = "TONO: humor de vestuario subido de tono: cada titular se cuenta claro y se remata con una pulla dura entre ellos o a los equipos como colectivos (no a jugadores ni arbitros con nombre), con tacos de estadio."
        case .llamada:
            text = "TONO: un oyente llama al estudio EN DIRECTO (según la tarjeta: a veces desquiciado, a veces emocionado o tranquilo); los locutores lo reciben con una mezcla de cariño y mala leche, y le dan el remate. Todo inventado."
        case .tecnologia:
            text = "TONO: dos frikis con mala leche: cada titular se cuenta claro y se remata con una pulla sobre moviles, apps, suscripciones, parches o la gente que hace cola por un aparato. Sin acusar de nada real a ninguna empresa."
        case .medianoche:
            text = "TONO: los locutores presentan la historia como un espacio fijo de la emisora y bajan la voz para dar paso al Narrador; cuando este acaba, reaccionan como dos colegas a los que se les ha puesto la piel de gallina, a algo concreto de lo que ha contado (un miedo mal disimulado, una pulla entre ellos; si algo les hace gracia, que salga solo). La historia en si va en serio."
        case .whatsapp:
            text = "TONO: los oyentes son gente normal y sus mensajes, creibles y cotidianos (un saludo, una dedicatoria, una peticion, una queja normal de su dia; siempre inventados); los locutores reaccionan con naturalidad y mala leche cariñosa a algo concreto de lo que dicen. La nota de voz tambien suena a un oyente normal."
        }
        if level == .dark { text += " Si surge, pueden soltar algo macabro o nihilista sobre algo INVENTADO, sin forzarlo." }
        return "\n\n" + text
    }
}
