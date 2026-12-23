//
//  LyricsAlignmentMatcher.swift
//  Trop
//
//  Casa las palabras oidas por el reconocimiento de voz con las de la letra: no cambia el texto, solo le pone los tiempos. Se alinea la
//  cancion entera de una vez, como una cadena que solo avanza por la letra y por el audio.
//  Adaptado de BitChord (github.com/bagumamartin/BitChord, GPL-3.0): LyricsAudioAlignment.
//

import Foundation

/// Una palabra oida, en segundos de la cancion.
struct HeardWord: Sendable {
    let text: String
    let start: TimeInterval
    let end: TimeInterval
    let confidence: Double
}

enum LyricsAlignmentMatcher {
    private static let minConfidence = 0.20
    private static let minSimilarity = 0.74
    private static let orderTolerance = 0.3
    private static let slotTolerance = 1.5
    private static let maxAnchorDrift = 12.0
    private static let lyricSkip = 0.04
    private static let heardSkip = 0.015
    private static let nearObservations = 140
    private static let farStep = 3.0
    private static let unitSeconds = 0.38
    private static let lineBreakSeconds = 0.9
    private static let lateSlack = 4.0
    private static let earlySlack = 1.5

    /// Una palabra de la letra (o un caracter, en escrituras sin espacios).
    private struct Unit {
        let key: String
        let line: Int
        let token: Int
    }

    private struct Heard {
        let key: String
        let start: TimeInterval
        let end: TimeInterval
        let confidence: Double
    }

    private struct Match {
        let unitFrom: Int
        let unitTo: Int
        let heardFrom: Int
        let heardTo: Int
        let score: Double
    }

    private struct Span {
        var start: TimeInterval
        var end: TimeInterval
    }

    static func align(_ lines: [LyricLine], heard observations: [HeardWord]) -> [LyricLine] {
        if lines.isEmpty || observations.isEmpty { return lines }
        var seen: Set<String> = []
        let heard: [Heard] = observations
            .filter { $0.confidence >= minConfidence && $0.end > $0.start }
            .sorted { $0.start < $1.start }
            .filter { seen.insert("\(fold($0.text))|\(Int($0.start * 1000) / 120)").inserted }
            .flatMap(split)
        if heard.isEmpty { return lines }

        let tokens = lines.map { $0.text.split(whereSeparator: \.isWhitespace).map(String.init) }
        let fixed = lines.indices.map { index in
            !tokens[index].isEmpty && lines[index].words.count >= tokens[index].count
        }
        var units: [Unit] = []
        for index in lines.indices where !lines[index].isInstrumentalMarker && !fixed[index] {
            for (token, word) in tokens[index].enumerated() {
                for piece in splitUnits(fold(word)) {
                    units.append(Unit(key: piece, line: index, token: token))
                }
            }
        }
        if units.isEmpty { return lines }

        let pairs = candidatePairs(units, heard, windows(lines, fixed))
        if pairs.isEmpty { return lines }
        let path = chain(units, heard, pairs)

        // Lo oido para cada palabra de cada linea.
        var anchors: [Int: [Int: Span]] = [:]
        var unitsPerLine = [Int](repeating: 0, count: lines.count)
        var heardPerLine = [Int](repeating: 0, count: lines.count)
        var heardLength = [Int](repeating: 0, count: lines.count)
        for unit in units { unitsPerLine[unit.line] += 1 }
        for match in path {
            let start = heard[match.heardFrom].start
            let end = heard[match.heardTo].end
            let step = (end - start) / Double(match.unitTo - match.unitFrom + 1)
            for index in stride(from: match.unitFrom, through: match.unitTo, by: 1) {
                let unit = units[index]
                let from = start + step * Double(index - match.unitFrom)
                let to = index == match.unitTo ? end : from + step
                if let span = anchors[unit.line]?[unit.token] {
                    anchors[unit.line]?[unit.token] = Span(start: min(span.start, from), end: max(span.end, to))
                } else {
                    anchors[unit.line, default: [:]][unit.token] = Span(start: from, end: to)
                }
                heardPerLine[unit.line] += 1
                heardLength[unit.line] += unit.key.count
            }
        }

        var placed = [Bool](repeating: false, count: lines.count)
        for index in lines.indices {
            guard let spans = anchors[index]?.values,
                  let first = spans.map(\.start).min(), let last = spans.map(\.end).max() else { continue }
            placed[index] = heardEnough(unitsPerLine[index], heardPerLine[index], heardLength[index])
                // Una linea no puede ocupar un tramo de canto sin limite.
                && last - first <= max(12, Double(tokens[index].count) * 1.6)
        }
        // Una linea con una sola palabra clara, entre dos colocadas por las suyas, tambien se coloca.
        let sung = lines.indices.filter { !lines[$0].isInstrumentalMarker && !tokens[$0].isEmpty }
        let settled = lines.indices.map { placed[$0] || fixed[$0] }
        for (position, index) in sung.enumerated() {
            if placed[index] || heardPerLine[index] == 0 || heardLength[index] < 3 { continue }
            if position > 0, position + 1 < sung.count, settled[sung[position - 1]], settled[sung[position + 1]] {
                placed[index] = true
            }
        }

        var result = lines
        for index in lines.indices where placed[index] {
            guard let spans = anchors[index] else { continue }
            let words = interpolate(tokens[index], spans)
            guard let first = words.first, let last = words.last else { continue }
            result[index].words = words
            if result[index].startTime == nil { result[index].startTime = first.start }
            result[index].endTime = max(result[index].endTime ?? 0, last.end)
        }
        return result
    }

    /// Como `align`, pero si los tiempos que trae la letra no encajan (coloca menos del 60 % de las lineas: suele ser la de la original en
    /// una version lenta o acelerada) se casa desde cero, y se queda con eso solo si coloca mas.
    /// `detail`: cuantas lineas coloco cada pasada, para el registro (una que no llega se descarta y antes no se sabia cuanto le falto).
    static func alignRetiming(_ lines: [LyricLine], heard: [HeardWord]) -> (lines: [LyricLine], retimed: Bool, detail: String) {
        let anchored = align(lines, heard: heard)
        let sung = lines.filter { !$0.isInstrumentalMarker }.count
        func placed(_ result: [LyricLine]) -> Int { result.filter { !$0.words.isEmpty && !$0.isInstrumentalMarker }.count }
        let timed = lines.contains { $0.startTime != nil }
        let first = "\(timed ? "con sus tiempos" : "sin tiempos") \(placed(anchored))"
        guard timed, placed(anchored) * 5 < sung * 3 else { return (anchored, false, first) }
        let free = align(lines.map(\.untimed), heard: heard)
        let detail = "\(first), desde cero \(placed(free))"
        guard placed(free) * 5 >= sung * 3, placed(free) > placed(anchored) else { return (anchored, false, detail) }
        return (free, true, detail)
    }

    /// Lineas sin ningun momento entre otras que si lo tienen: se reparten para que el resaltado no salte.
    static func fillMissingStarts(_ lines: [LyricLine]) -> [LyricLine] {
        var result = lines
        var previous: (index: Int, time: TimeInterval)?
        var index = 0
        while index < result.count {
            if let time = result[index].startTime {
                previous = (index, time)
                index += 1
                continue
            }
            var next = index
            while next < result.count, result[next].startTime == nil { next += 1 }
            let base = previous?.time ?? 0
            let baseIndex = previous?.index ?? -1
            for missing in index..<next {
                let steps = Double(missing - baseIndex)
                if next < result.count, let following = result[next].startTime {
                    result[missing].startTime = base + max(following - base, 0) * steps / Double(next - baseIndex)
                } else {
                    result[missing].startTime = base + 4 * steps
                }
            }
            index = next
        }
        return result
    }

    private static func heardEnough(_ all: Int, _ heard: Int, _ characters: Int) -> Bool {
        if heard == 0 { return false }
        if all <= 3 { return characters >= 3 || heard == all }
        return heard >= max(2, (all + 3) / 4)
    }

    /// Donde puede haberse oido cada linea, segun las que ya tienen tiempo.
    private static func windows(_ lines: [LyricLine], _ fixed: [Bool]) -> [(from: Double, to: Double)] {
        func start(_ index: Int) -> Double { lines[index].startTime ?? lines[index].words.first?.start ?? 0 }
        func end(_ index: Int) -> Double { fixed[index] ? (lines[index].words.map(\.end).max() ?? start(index)) : start(index) }

        var nextStart = [Double](repeating: .greatestFiniteMagnitude, count: lines.count + 1)
        for index in lines.indices.reversed() {
            let here = fixed[index] || (lines[index].startTime ?? 0) > 0 ? start(index) : 0
            nextStart[index] = here > 0 ? here : nextStart[index + 1]
        }
        var windows: [(from: Double, to: Double)] = []
        var previousEnd = 0.0
        for index in lines.indices {
            let later = nextStart[index + 1]
            if let time = lines[index].startTime, time > 0 {
                let until = later != .greatestFiniteMagnitude && later > time ? later : time + maxAnchorDrift
                windows.append((time - slotTolerance, until + slotTolerance))
                previousEnd = max(previousEnd, end(index))
            } else {
                let to = later == .greatestFiniteMagnitude ? later : later + orderTolerance
                windows.append((previousEnd - orderTolerance, to))
                if fixed[index] { previousEnd = max(previousEnd, end(index)) }
            }
        }
        return windows
    }

    private static func candidatePairs(_ units: [Unit], _ heard: [Heard], _ windows: [(from: Double, to: Double)]) -> [Match] {
        var byKey: [String: [Int]] = [:]
        for (index, word) in heard.enumerated() { byKey[word.key, default: []].append(index) }
        var pairs: [Match] = []

        func fits(_ unit: Unit, _ from: Int, _ to: Int) -> Bool {
            heard[from].start >= windows[unit.line].from && heard[to].end <= windows[unit.line].to
        }
        func weight(_ key: String, _ similarity: Double, _ confidence: Double) -> Double {
            let strength = (similarity - 0.5) * 2 * (0.6 + 0.4 * confidence)
            // "y", "a", "la" se oyen en todas partes: colocan poco.
            return key.count <= 2 ? strength * 0.5 : strength
        }
        // Palabras oidas seguidas, por si el reconocimiento partio una en dos.
        var byJoined: [String: [Int]] = [:]
        for index in 0..<max(0, heard.count - 1) {
            let joined = heard[index].key + heard[index + 1].key
            if joined.count >= 5 { byJoined[joined, default: []].append(index) }
        }
        let heardKeys = byKey.keys.map { (key: $0, characters: Array($0)) }
        var similar: [String: [(key: String, value: Double)]] = [:]
        for (unitIndex, unit) in units.enumerated() {
            let matches: [(key: String, value: Double)]
            if let known = similar[unit.key] {
                matches = known
            } else {
                let characters = Array(unit.key)
                matches = heardKeys.compactMap { other -> (key: String, value: Double)? in
                    let value = similarity(characters, other.characters)
                    return value >= minSimilarity ? (other.key, value) : nil
                }
                similar[unit.key] = matches
            }
            for match in matches {
                for index in byKey[match.key] ?? [] where fits(unit, index, index) {
                    pairs.append(Match(
                        unitFrom: unitIndex, unitTo: unitIndex, heardFrom: index, heardTo: index,
                        score: weight(unit.key, match.value, heard[index].confidence)
                    ))
                }
            }
            if unit.key.count >= 5 {
                for index in byJoined[unit.key] ?? [] where fits(unit, index, index + 1) {
                    pairs.append(Match(
                        unitFrom: unitIndex, unitTo: unitIndex, heardFrom: index, heardTo: index + 1,
                        score: weight(unit.key, 1, min(heard[index].confidence, heard[index + 1].confidence))
                    ))
                }
            }
            // ...o dos palabras de la letra oidas como una.
            if unitIndex + 1 < units.count, units[unitIndex + 1].line == unit.line {
                let joined = unit.key + units[unitIndex + 1].key
                for index in byKey[joined] ?? [] where fits(unit, index, index) {
                    pairs.append(Match(
                        unitFrom: unitIndex, unitTo: unitIndex + 1, heardFrom: index, heardTo: index,
                        score: weight(joined, 1, heard[index].confidence) * 1.5
                    ))
                }
            }
        }
        return pairs.sorted { $0.heardFrom != $1.heardFrom ? $0.heardFrom < $1.heardFrom : $0.unitFrom < $1.unitFrom }
    }

    /// La mejor cadena que avanza por la letra y por el audio.
    private static func chain(_ units: [Unit], _ heard: [Heard], _ pairs: [Match]) -> [Match] {
        var best = [Double](repeating: 0, count: pairs.count)
        var previous = [Int](repeating: -1, count: pairs.count)
        var far = MaxTree(units.count)
        var farCursor = 0
        var endingAt = [[Int]](repeating: [], count: heard.count)
        for (index, pair) in pairs.enumerated() { endingAt[pair.heardTo].append(index) }
        let groups = endingAt.map { group in group.sorted { pairs[$0].unitTo > pairs[$1].unitTo } }
        var groupBest = [Double](repeating: -.infinity, count: heard.count)

        for (index, pair) in pairs.enumerated() {
            while farCursor < index, pairs[farCursor].heardTo < pair.heardFrom - nearObservations {
                let done = pairs[farCursor]
                far.raise(done.unitTo, best[farCursor] + lyricSkip * Double(done.unitTo), farCursor)
                farCursor += 1
            }
            var score = pair.score - lyricSkip * Double(pair.unitFrom)
            var from = -1
            let (farScore, farIndex) = far.max(pair.unitFrom - 1)
            if farIndex >= 0 {
                let candidate = farScore - lyricSkip * Double(pair.unitFrom - 1) - farStep + pair.score
                if candidate > score {
                    score = candidate
                    from = farIndex
                }
            }
            let lowest = max(0, pair.heardFrom - nearObservations)
            for heardIndex in stride(from: pair.heardFrom - 1, through: lowest, by: -1) {
                let skipped = heardSkip * Double(pair.heardFrom - heardIndex - 1)
                let ceiling = groupBest[heardIndex] + pair.score - skipped
                if ceiling <= score { continue }
                let group = groups[heardIndex]
                var low = 0
                var high = group.count
                while low < high {
                    let middle = (low + high) / 2
                    if pairs[group[middle]].unitTo >= pair.unitFrom { low = middle + 1 } else { high = middle }
                }
                for position in stride(from: low, to: group.count, by: 1) {
                    let before = group[position]
                    let gapUnits = Double(pair.unitFrom - pairs[before].unitTo - 1)
                    if ceiling - lyricSkip * gapUnits <= score { break }
                    let reach = best[before] + pair.score
                    if reach - skipped - lyricSkip * gapUnits <= score { continue }
                    let candidate = reach - stepCost(units, heard, pairs[before], pair)
                    if candidate > score {
                        score = candidate
                        from = before
                    }
                }
            }
            best[index] = score
            groupBest[pair.heardTo] = max(groupBest[pair.heardTo], score)
            previous[index] = from
        }
        guard var end = best.indices.max(by: { best[$0] < best[$1] }) else { return [] }
        var path: [Match] = []
        while end >= 0 {
            path.append(pairs[end])
            end = previous[end]
        }
        return path.reversed()
    }

    /// Lo que cuesta ir de `from` a `to`: palabras saltadas y un ritmo poco creible.
    private static func stepCost(_ units: [Unit], _ heard: [Heard], _ from: Match, _ to: Match) -> Double {
        let skippedUnits = Double(to.unitFrom - from.unitTo - 1)
        let skippedHeard = Double(to.heardFrom - from.heardTo - 1)
        let breaks = Double(units[to.unitFrom].line - units[from.unitTo].line)
        let gap = heard[to.heardFrom].start - heard[from.heardTo].end
        let expected = unitSeconds * skippedUnits + lineBreakSeconds * breaks
        let late = gap - expected - lateSlack
        let early = expected - gap - earlySlack
        // Tarde suele ser verdad (un instrumental) y crece despacio; una estrofa en un segundo, no.
        let pace = late > 0 ? 2 * log(1 + late / 4) : (early > 0 ? early / 2 : 0)
        return lyricSkip * skippedUnits + heardSkip * skippedHeard + pace
    }

    /// Maximo por prefijos sobre las palabras de la letra, para los saltos largos.
    private struct MaxTree {
        private var values: [Double]
        private var owners: [Int]

        init(_ size: Int) {
            values = [Double](repeating: -.infinity, count: size + 1)
            owners = [Int](repeating: -1, count: size + 1)
        }

        mutating func raise(_ position: Int, _ value: Double, _ owner: Int) {
            var at = position + 1
            while at < values.count {
                if value > values[at] {
                    values[at] = value
                    owners[at] = owner
                }
                at += at & -at
            }
        }

        func max(_ position: Int) -> (Double, Int) {
            var at = Swift.min(position + 1, values.count - 1)
            var value = -Double.infinity
            var owner = -1
            while at > 0 {
                if values[at] > value {
                    value = values[at]
                    owner = owners[at]
                }
                at -= at & -at
            }
            return (value, owner)
        }
    }

    private static func interpolate(_ tokens: [String], _ spans: [Int: Span]) -> [LyricWord] {
        let anchors = spans.keys.sorted()
        return tokens.indices.map { index -> LyricWord in
            if let exact = spans[index] {
                return LyricWord(text: tokens[index], start: exact.start, end: max(exact.start + 0.001, exact.end))
            }
            let beforeIndex = anchors.last { $0 < index }
            let afterIndex = anchors.first { $0 > index }
            var start = 0.0
            var end = 0.0
            if let beforeIndex, let afterIndex, let before = spans[beforeIndex], let after = spans[afterIndex] {
                let step = max(0.08, max(0, after.start - before.end) / Double(afterIndex - beforeIndex))
                start = before.end + step * Double(index - beforeIndex - 1)
                end = start + max(0.08, min(step, 0.4))
            } else if let beforeIndex, let before = spans[beforeIndex] {
                start = before.end + 0.26 * Double(index - beforeIndex - 1)
                end = start + 0.24
            } else if let afterIndex, let after = spans[afterIndex] {
                let wordEnd = max(0, after.start - 0.26 * Double(afterIndex - index - 1))
                start = max(0, wordEnd - 0.24)
                end = wordEnd
            }
            return LyricWord(text: tokens[index], start: start, end: max(start + 0.001, end))
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    /// Chino, japones, tailandes...: cada caracter es una unidad.
    private static func splitUnits(_ folded: String) -> [String] {
        var out: [String] = []
        var run = ""
        for character in folded {
            if isUnspaced(character) {
                if !run.isEmpty {
                    out.append(canonical(run))
                    run = ""
                }
                out.append(String(character))
            } else if character.isLetter || character.isNumber {
                run.append(character)
            }
        }
        if !run.isEmpty { out.append(canonical(run)) }
        return out
    }

    private static func split(_ word: HeardWord) -> [Heard] {
        let units = splitUnits(fold(word.text))
        guard units.count > 1 else {
            return units.map { Heard(key: $0, start: word.start, end: word.end, confidence: word.confidence) }
        }
        let step = (word.end - word.start) / Double(units.count)
        return units.enumerated().map { index, unit in
            let start = word.start + step * Double(index)
            return Heard(
                key: unit, start: start, end: index == units.count - 1 ? word.end : start + step, confidence: word.confidence
            )
        }
    }

    private static func isUnspaced(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(scalar) || (0x3400...0x4DBF).contains(scalar) || (0x4E00...0x9FFF).contains(scalar)
            || (0x0E00...0x0EFF).contains(scalar) || (0x1000...0x109F).contains(scalar) || (0x1780...0x17FF).contains(scalar)
    }

    /// Las grafias que cantantes y reconocimiento intercambian.
    private static let aliases: [String: String] = [
        "because": "cause", "cuz": "cause", "cos": "cause", "coz": "cause", "ok": "okay", "okey": "okay",
        "until": "till", "til": "till", "them": "em", "goin": "going", "tho": "though", "thru": "through",
        "nite": "night", "luv": "love", "ya": "you", "yah": "yeah", "yea": "yeah", "lil": "little",
        "nothin": "nothing", "somethin": "something", "wit": "with", "da": "the",
        "pa": "para", "toy": "estoy", "ta": "esta", "na": "nada"
    ]

    private static func canonical(_ word: String) -> String { aliases[word] ?? word }

    private static func similarity(_ left: [Character], _ right: [Character]) -> Double {
        if left == right { return 1 }
        if left.isEmpty || right.isEmpty { return 0 }
        let shorter = min(left.count, right.count)
        let longer = max(left.count, right.count)
        if shorter < 3 || longer - shorter > 2 { return 0 }
        // "glo" por "glow", "cansao" por "cansado": se come el final.
        if left.starts(with: right) || right.starts(with: left) { return 0.8 }
        if shorter < 4 { return 0 }
        var previous = Array(0...right.count)
        for i in left.indices {
            var current = [Int](repeating: 0, count: right.count + 1)
            current[0] = i + 1
            for j in right.indices {
                current[j + 1] = min(current[j] + 1, previous[j + 1] + 1, previous[j] + (left[i] == right[j] ? 0 : 1))
            }
            previous = current
        }
        return 1 - Double(previous[right.count]) / Double(longer)
    }
}
