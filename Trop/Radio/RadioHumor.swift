//
//  RadioHumor.swift
//  Trop
//
//  El NIVEL DE HUMOR de la radio (ajuste "Humor"): suave (como hasta ahora), picante (juvenil, cinico, gamberro y con tacos, al estilo de las radios de Grand Theft Auto) o
//  negro (ademas, macabro y absurdo). El texto de cada nivel se pega a la ficha de la emisora, asi llega a todo lo que se escribe (piezas, secciones, gritos).
//  Con picante o negro las piezas y las secciones usan SUS PROPIAS reglas (abajo), que piden pensar el chiste antes de escribirlo (campo "ideas"), escalar y rematar al final.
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
    NIVEL NEGRO (OBLIGATORIO en todo lo que se diga): ademas, humor macabro, nihilista y absurdo: muertes comicas e INVENTADAS, apocalipsis, miseria, culpa, empresas malvadas, finales siniestros y lo peor de la naturaleza humana contado con total naturalidad y con detalles concretos. No basta con un adjetivo oscuro: tiene que ser oscuro de verdad (mas Grand Theft Auto o Black Mirror que comedia familiar).
    """

    /// Solo con el nivel negro, al final de las reglas de una pieza entre canciones: el remate macabro es OBLIGATORIO y manda sobre lo de "humor de lo mas conocido".
    private static let darkPieceRule = """

    NIVEL NEGRO (OBLIGATORIO en ESTA pieza, sin excepcion): el REMATE tiene que ser macabro, nihilista o siniestro, contado con total naturalidad y con un detalle concreto (una cifra, un objeto, un nombre inventado): una muerte absurda de alguien INVENTADO, un apocalipsis cotidiano, una empresa o institucion malvada, un final siniestro, miseria, culpa o lo peor de la naturaleza humana. Un chiste suave con un adjetivo oscuro NO vale. Esto manda sobre lo de "humor juvenil y de lo mas conocido": puedes partir de algo cotidiano, pero el giro final es OSCURO. Si la ultima linea es la presentacion de la cancion, que lleve ella el giro macabro (o que el remate macabro vaya justo antes). Respeta siempre los LIMITES de la ficha: la muerte y la miseria son de personajes INVENTADOS, de los propios locutores o de la sociedad en general, nunca de personas reales, grupos ni victimas reales, y nada de suicidio.
    """

    /// Solo con el nivel negro, al final de las reglas de una seccion (con datos reales, mensajes de oyentes u horoscopo).
    private static let darkSectionRule = """

    NIVEL NEGRO (OBLIGATORIO en ESTA seccion, sin excepcion): el REMATE FINAL (la ultima linea de los locutores) y ademas AL MENOS OTRA pulla intermedia tienen que ser macabros, nihilistas o siniestros, con un detalle concreto (una cifra, un objeto, un nombre inventado): una muerte absurda de alguien INVENTADO, un apocalipsis cotidiano, una empresa malvada, miseria, culpa o un final siniestro. Un chiste suave con un adjetivo oscuro NO vale: tiene que ser oscuro de verdad. Lo macabro va SIEMPRE sobre lo INVENTADO (los propios locutores, una situacion imaginaria, la sociedad en general), nunca sobre las victimas, muertos o heridos de los datos ni sobre personas reales. En el horoscopo: sin salud ni muerte; destinos siniestros, traiciones, deudas eternas y apocalipsis cotidianos. Esto manda sobre lo de "humor juvenil y de lo mas conocido".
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

    /// Reglas de las piezas entre canciones con picante o negro. El modelo piensa tres chistes ("ideas"), elige el mejor y escribe el dialogo con el remate al final.
    private static let pieceRulesText = """
    REGLAS (PIEZA ENTRE CANCIONES, HUMOR):
    - El PLAN dice de que va, la FORMA de la conversacion y la LONGITUD: respetalos. Como mucho un <laugh>.
    - PRIMERO PIENSA EL CHISTE: en "ideas" escribe 3 premisas distintas y concretas (con un nombre inventado, una cifra, un objeto o una marca muy famosa o ficticia). Elige la MAS CONCRETA y graciosa (la que lleve un detalle preciso: una cifra, un objeto, una hora; no una comparacion vaga), desarrollala con escalada y pon el remate en la ULTIMA linea. Si la pieza es de UNA sola frase, el chiste entero cabe en esa frase: una escena concreta, no un juego de palabras con el titulo de la cancion. Si el PLAN es presentar la cancion sin chiste, "ideas" va vacio.
    - Humor juvenil y de lo MAS conocido (movil, redes, trabajo, parejas, futbol, videojuegos, series, fiesta, dinero, marcas famosas) con un giro absurdo o exagerado. Nada de historia, cultura, arte ni datos curiosos.
    - Cada linea aporta algo: un detalle nuevo, una pulla ingeniosa o una reaccion con gracia. Prohibidas las replicas de relleno ("aja", "¿en serio?", "no me digas") salvo que sean el remate. No se explican los chistes.
    - EN UNA PIEZA CORTA con una escena o una queja, la segunda linea AÑADE el detalle peor o un giro absurdo (nunca una opinion generica del tipo "necesitas terapia"), y la presentacion de la cancion sale de lo anterior, no es un anuncio suelto pegado al final. La emisora, solo si encaja.
    - PRESENTAR LA CANCION CAMBIA CADA VEZ: a veces una pregunta, a veces un contraste, un "y ahora..." o solo su nombre con una reaccion corta. NO cierres siempre con una orden del tipo "escucha «X»", "pon «X»" o "dale a «X»": casi nunca. PROHIBIDO el patron "Para [problema], entra/suena/nos suelta [artista] con «cancion»" y "pues para olvidarlo...": se ha gastado, no lo uses.
    - NO reacciones SIEMPRE a como suena la cancion anterior. Los chistes de que "me ha dejado los oidos, el cuerpo, los huesos o el cerebro hechos polvo" (tímpanos, columna, subwoofer, neuronas) casi nunca: busca otro tema (lo cotidiano, la zona, la persona que escucha).
    - Los locutores son boricuas: hablan de USTEDES ("suelten", "pongan", "escuchen"), NUNCA de vosotros ("soltad", "poned", "sois", "vuestro").
    - NUNCA digas cuantas veces ha escuchado la persona algo ni "esta semana" o "este mes" con una cifra, salvo que ese numero venga tal cual en los DATOS REALES EXTRA. Sin dato, no hay cifra.
    - Suena a dos colegas hablando, no a texto escrito: frases cortas (maximo 18 palabras), alguna duda o interrupcion.
    - Nombra la cancion que viene (titulo y artista) cuando sea natural, al final o al principio; en las piezas muy cortas puede bastar con eso. NO inventes nada sobre la cancion, el artista, su vida, su discografia ni sus premios.
    - Si se te dan DATOS REALES EXTRA o RECUERDOS de la persona, usa como mucho UNO y solo si da pie a un chiste; si no, ignoralos. Esos datos son de LA PERSONA que oye la radio: se los dices a ella ("tu la escuchaste hace dos semanas"), nunca como si fueran de los locutores. No inventes ningun dato mas sobre ella.
    - Puedes nombrar cosas muy conocidas (videojuegos, series, memes, marcas, futbolistas, cantantes) por lo que son publicamente, sin inventar hechos ni acusar de nada a nadie ni imitar su voz. No pongas indicaciones escenicas entre parentesis. Para una risa usa exactamente la etiqueta <laugh>.
    - NO hables de comida, bebida, dieta, cocina ni hambre. Regla estricta.
    - Cada pieza DISTINTA de las anteriores (YA SE DIJO ANTES): otro tema, otros objetos, otro tipo de chiste. No cierres todas con una frase hecha ni empieces siempre con "oye" o "mira". Prohibido decir "wepa". La jerga puertorriqueña, muy poca y sin repetir.
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Lo normal es animado, burlon, sarcasmo, calido, tranquilo o ningun tono. "grito", "susurro" e "incredulo" casi nunca, solo cuando el contenido lo pida de verdad, y "emocionado" solo si pasa algo emocionante. Nadie chilla en una conversacion normal.
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"ideas": ["...", "...", "..."], "tema": "de que va la pieza en 3 a 6 palabras", "lineas": [{"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Reglas de las secciones con datos reales (noticiero, tiempo, anuncios, top 5, un dia como hoy, deportes) con picante o negro.
    private static let sectionRulesText = """
    REGLAS CON DATOS REALES Y HUMOR:
    - Los DATOS de abajo son la UNICA fuente de hechos reales. Un resultado deportivo se cuenta con el GANADOR primero ("ganó 4-0"), nunca con el perdedor delante. Cuenta cada dato TAL CUAL, en una frase clara, sin mezclarlo con otros y sin cambiar nombres, equipos, deportes ni cifras; el chiste va DESPUES, sobre la situacion. No añadas hechos, cifras, citas, lugares ni nombres que no esten en ellos. Si no estas seguro de algo, no lo digas.
    - PRIMERO PIENSA EL CHISTE: en "ideas" escribe 3 chistes posibles sobre los datos (con detalles concretos: un nombre inventado, una cifra, un objeto) y elige el mejor para el remate de la seccion; cada dato lleva su pulla corta y el mejor chiste va al final.
    - Humor juvenil y de lo MAS conocido (movil, redes, trabajo, parejas, futbol, videojuegos, series, fiesta, dinero, marcas famosas), nunca de cultura ni de historia: si un dato es de historia lejana o muy culto, resumelo en una frase y pasa al siguiente.
    - No atribuyas frases ni acciones inventadas a personas reales con nombre; el humor va sobre la situacion, lo absurdo o la reaccion de los locutores. Sin insultos a personas reales con nombre. Si toca politica, se pica a todos por igual. Nada de bromas con muertes, accidentes, violencia ni victimas REALES de los datos: si un dato es asi, usa otro. Tampoco bromas con lesiones de deportistas con nombre, ni reales ni hipoteticas.
    - Cada linea aporta algo (un dato, una pulla ingeniosa o una reaccion con gracia): prohibidas las replicas de relleno. Frases cortas (maximo 18 palabras), como dos colegas hablando. Sin descripciones entre parentesis; para una risa usa la etiqueta <laugh> (maximo dos).
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Prohibido decir "wepa". La jerga puertorriqueña, con moderacion y sin cerrar siempre con ella. Los locutores son boricuas: hablan de USTEDES ("suelten", "pongan"), nunca de vosotros ("soltad", "poned", "sois").
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Lo normal es animado, burlon, sarcasmo, calido, tranquilo o ningun tono. "grito", "susurro" e "incredulo" casi nunca, solo cuando el contenido lo pida de verdad, y "emocionado" solo si pasa algo emocionante. Nadie chilla en una conversacion normal.
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"ideas": ["...", "...", "..."], "lineas": [{"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Reglas de los mensajes de oyentes (WhatsApp) con picante o negro: todo es ficcion evidente.
    private static let listenerRulesText = """
    REGLAS (MENSAJES DE OYENTES, HUMOR: todo es ficcion evidente):
    - Los oyentes y sus mensajes son INVENTADOS: nombres de pila normales y pueblos y barrios de la zona de la emisora ({PUEBLOS}), nunca famosos ni personas reales. Cada mensaje es una mini historia absurda y concreta (una cifra, un objeto, un detalle ridiculo) que empeora con cada frase, y los locutores se burlan de ellos con ingenio.
    - PRIMERO PIENSA EL CHISTE: en "ideas" escribe 3 ideas de mensajes distintos y elige las mejores.
    - De la cancion SOLO conoces el titulo y el artista que se te dan: no inventes nada mas sobre ellos.
    - La nota de voz del oyente suena a AUDIO DE WHATSAPP real: sin ceremonia, con muletillas y frases a medias, español de Catalunya ("poned", "ponedme", "porfa", "tio/tia"), y se despide a lo informal.
    - Nada de comida, bebida ni cocina. Sin politica ni marcas comerciales reales. Humor juvenil y de lo mas conocido, nada de cultura. Cada linea aporta algo: prohibidas las replicas de relleno. Sin descripciones entre parentesis; para una risa usa <laugh> (maximo dos).
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Frases cortas (maximo 18 palabras). Prohibido decir "wepa".
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Lo normal es animado, burlon, sarcasmo, tranquilo o ningun tono; "grito", "susurro" e "incredulo" casi nunca (el oyente de la nota de voz, sin tono: habla como un oyente normal).
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"ideas": ["...", "...", "..."], "lineas": [{"speaker": "Pitirre" o "Chuleta" o el nombre del oyente, "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Reglas del horoscopo absurdo con picante o negro: todo es parodia, sin datos reales.
    static let fictionRules = """
    REGLAS (HOROSCOPO ABSURDO, HUMOR: todo es parodia evidente):
    - Las predicciones son INVENTADAS y absurdas, cotidianas y muy concretas (una cifra, un objeto, una situacion ridicula) y empeoran frase a frase. Ningun dato real, ninguna persona real ni famosos.
    - PRIMERO PIENSA EL CHISTE: en "ideas" escribe 3 predicciones posibles y elige las mejores; la mejor va al final.
    - Nada de salud, enfermedades, muerte, dinero serio ni consejos serios. Nada de comida, bebida ni cocina. Sin politica ni marcas comerciales reales. Humor juvenil y de lo mas conocido (movil, redes, trabajo, parejas, futbol, fiesta).
    - Cada linea aporta algo: prohibidas las replicas de relleno. Frases cortas (maximo 18 palabras). Sin descripciones entre parentesis; para una risa usa <laugh> (maximo dos).
    - Si nombras la emisora, escribe su nombre como "Sónar efe eme". Los locutores son boricuas: hablan de USTEDES, nunca de vosotros. Prohibido decir "wepa".
    - Cada linea puede llevar un campo opcional "tono" con UNO de estos valores: \(RadioTone.names). Lo normal es animado, burlon, sarcasmo, tranquilo o ningun tono; "grito", "susurro" e "incredulo" casi nunca.
    - Responde SOLO con un JSON, sin texto antes ni despues: un objeto {"ideas": ["...", "...", "..."], "lineas": [{"speaker": "Pitirre" o "Chuleta", "text": "...", "tono": "..." (opcional)}]}.
    """

    /// Las reglas de las piezas para este nivel (`nil` en suave: valen las de siempre).
    static func pieceRules(for level: RadioHumorLevel) -> String? {
        switch level {
        case .mild: return nil
        case .spicy: return pieceRulesText
        case .dark: return pieceRulesText + darkPieceRule
        }
    }

    /// Las reglas de una seccion para este nivel (`nil` en suave); `listeners`: los mensajes de oyentes.
    static func sectionRules(for level: RadioHumorLevel, listeners: Bool) -> String? {
        guard level != .mild else { return nil }
        let own = listeners ? listenerRulesText : sectionRulesText
        return level == .dark ? own + darkSectionRule : own
    }

    /// Las reglas del horoscopo absurdo para este nivel (suave: las de siempre, que pone quien llama).
    static func fictionText(for level: RadioHumorLevel) -> String {
        level == .dark ? fictionRules + darkSectionRule : fictionRules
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

    /// Para las piezas cortas (entre canciones, sin charla). Con el nivel picante o negro sustituyen a los de siempre.
    static let miniFormats = [
        "una escena concreta del oyente en UNA frase, con un detalle absurdo y preciso (una cifra, un objeto, una hora: 'seis horas actualizando el driver de una impresora de 2005'), y la presentacion de la siguiente sale de la escena (sin la formula \"Para [problema], entra [artista]\")",
        "una queja cinica y concreta de un locutor sobre algo cotidiano (el jefe, el banco, el wifi, la pareja, el vecino) con un detalle preciso y un giro en la segunda linea (no una opinion generica), y presentan la siguiente de mala gana, a su manera (sin la formula \"Para [problema], entra [artista]\")",
        "una pulla ingeniosa de UNA frase de un locutor al otro, sobre algo concreto de su vida (su coche, su trabajo, su ultima cita), y anuncia la siguiente cancion",
        "una exageracion absurda y concreta sobre lo que acaba de sonar (sin afirmar nada concreto de la cancion) y anuncia la siguiente",
        "una amenaza absurda e inofensiva de un locutor al otro, con un detalle preciso, y anuncia la siguiente",
        "un comentario de mala leche sobre el oyente (que lleva toda la tarde sin hacer nada), con una escena precisa, y anuncia la siguiente",
        "un chiste de UNA frase con una referencia muy conocida (una app, un videojuego, una serie, el futbol) contado como una ESCENA concreta, no como una comparacion, y anuncia la siguiente",
        "presentar la siguiente cancion con un solo taco bien puesto y mucha chuleria, sin chiste"
    ]

    /// Para las charlas.
    static let charlaFormats = [
        "un anuncio de radio falso de un producto o servicio absurdo y muy cotidiano (de una marca inventada), con promesas ridiculas y una letra pequeña siniestra al final",
        "uno cuenta lo que le paso con una app, una cita o un videojuego, cada vez peor, y el otro lo remata",
        "un consejo malisimo para el oyente (el trabajo, la pareja, el dinero, la resaca), dicho con total seguridad, y el otro lo empeora",
        "una queja furiosa y comica sobre algo cotidiano muy concreto del TEMA, cada vez mas exagerada, y el otro le echa leña",
        "dos colegas discuten a muerte por una tonteria (quien tiene razon en un videojuego, una serie, el futbol o el chat del grupo)",
        "uno presume de algo que es mentira y el otro lo desmonta con un detalle concreto que lo deja en ridiculo",
        "una noticia falsa y ridicula de un sitio INVENTADO (con un tal Brayan o una tal Yaritza y un negocio de nombre inventado), con cifras exactas y un final absurdo",
        "se ponen a imaginar el peor trabajo o la peor cita posible, cada vez peor",
        "un horoscopo falso y cinico del dia, con consejos que no ayudan a nadie",
        "una charla de colegas tranquila y con chispa, con algun taco suelto, y presentan la cancion"
    ]

    /// Solo con el nivel negro: se añaden a los de arriba.
    static let darkCharlaFormats = [
        "una historia macabra y absurda INVENTADA (un negocio, un vecino, un invento) contada con total naturalidad y un final siniestro",
        "un anuncio de servicio publico siniestro, de una institucion INVENTADA, con recomendaciones absurdamente inutiles",
        "unos vecinos INVENTADOS (un tal Brayan, una tal Yaritza) cuentan con total naturalidad lo peor que ha pasado en su edificio (el ascensor, la comunidad, una mudanza), y cada detalle es mas siniestro que el anterior hasta un final macabro",
        "un anuncio de una empresa INVENTADA con un producto o servicio que parece normal y cuya letra pequeña revela algo siniestro y concreto (una cifra, una clausula, un precio)",
        "un parte del fin del mundo dado con total calma, como si fuera el trafico o el tiempo, con cifras exactas y un detalle absurdo y siniestro",
        "uno confiesa algo terrible e INVENTADO que hizo (en una oficina, una boda, una mudanza) como si fuera una anecdota graciosa, y el otro le pide mas detalles, cada vez peores",
        "los consejos de supervivencia o de autoayuda de un gurú INVENTADO, cada uno peor y mas siniestro que el anterior, dichos con total seguridad",
        "una leyenda urbana siniestra e INVENTADA de un barrio o un pueblo de la zona, contada con detalle y con un final de cuento de terror"
    ]

    /// Solo con el nivel negro, para las minis (una o dos frases): se añaden a los de las minis picantes.
    static let darkMiniFormats = [
        "una escena siniestra de UNA frase, con una cifra o un objeto precisos (una muerte absurda de alguien INVENTADO, una empresa malvada), contada con total naturalidad, y la presentacion de la siguiente sale de ahi",
        "un anuncio de servicio publico siniestro y brevisimo de una institucion INVENTADA, y anuncia la siguiente",
        "una amenaza macabra pero inofensiva de un locutor al otro, con un detalle muy concreto, y anuncia la siguiente",
        "un parte del fin del mundo de una o dos frases, dicho con total calma, y anuncia la siguiente",
        "una confesion nihilista de un locutor sobre su vida (su trabajo, su coche, su ultima cita) con un detalle preciso y un final siniestro, y anuncia la siguiente"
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
            text = "TONO: anuncio al estilo de las radios de GTA: producto absurdo y turbio ligado a un dato, promesas ridiculas y una LETRA PEQUEÑA SINIESTRA INVENTADA leida a toda prisa. Humor cinico sobre el consumismo."
        case .top5:
            text = "TONO: se cachondean sin piedad de los gustos del oyente y de las veces que ha puesto cada cosa, con cariño sucio y algun taco."
        case .hoy:
            text = "TONO: comentan cada hecho como dos colegas en un bar: una frase clara de lo que paso (sin clase de historia) y una pulla o un chiste de lo mas cotidiano conectandolo con hoy (el movil, las redes, el trabajo, las citas)."
        case .deportes:
            text = "TONO: humor de vestuario subido de tono: cada titular se cuenta claro y se remata con una pulla dura entre ellos o a los equipos como colectivos (no a jugadores ni arbitros con nombre), con tacos de estadio."
        case .llamada:
            text = "TONO: un oyente desquiciado llama al estudio EN DIRECTO y su historia empeora frase a frase; los locutores lo reciben con una mezcla de cariño y mala leche, y le dan el remate. Todo inventado."
        case .tecnologia:
            text = "TONO: dos frikis con mala leche: cada titular se cuenta claro y se remata con una pulla sobre moviles, apps, suscripciones, parches o la gente que hace cola por un aparato. Sin acusar de nada real a ninguna empresa."
        case .horoscopo:
            text = "TONO: horoscopo de radio dicho con total seriedad y predicciones cada vez mas absurdas, cotidianas y cinicas, con un consejo final que no ayuda a nadie."
        case .whatsapp:
            text = "TONO: los oyentes inventados pueden ser unos chalados: mensajes desquiciados, pesados, groseros o absurdos (siempre inventados) que empeoran frase a frase, y los locutores los desprecian con cariño. La nota de voz tambien."
        }
        if level == .dark {
            text += " Nivel NEGRO (OBLIGATORIO): el remate final y al menos otra pulla intermedia son macabros, nihilistas o siniestros, sobre algo INVENTADO (nunca sobre las victimas o los muertos de los datos)."
            if kind == .anuncios {
                text += " La LETRA PEQUEÑA tiene que ser BRUTAL: una clausula macabra y concreta (muertes absurdas de gente INVENTADA, deudas eternas, cesion de organos o del alma, empresas malvadas)."
            }
        }
        return "\n\n" + text
    }
}
