//
//  LyricsWordParsing.swift
//  Trop
//
//  Lectores de letras con tiempos por palabra: TTML (Apple Music) y LRC con marcas <mm:ss.xx>.
//  Adaptado de BitChord (github.com/bagumamartin/BitChord, GPL-3.0): TtmlLyrics, EnhancedLrc y SyllableRuns.
//

import Foundation

/// Un trozo de texto con su momento (una silaba, un trozo de palabra o una palabra).
struct LyricRun {
    let start: TimeInterval
    let end: TimeInterval
    var raw: String
}

enum LyricsRuns {
    /// Junta las silabas en palabras. Si la fuente separa con espacios, un trozo sin espacio delante continua la palabra anterior.
    static func words(from runs: [LyricRun]) -> [LyricWord] {
        let explicitSpacing = runs.contains { run in run.raw.contains { $0.isWhitespace } }
        var words: [LyricWord] = []
        var current = ""
        var start: TimeInterval = 0
        var end: TimeInterval = 0

        func flush() {
            if !current.isEmpty {
                words.append(LyricWord(text: current, start: start, end: max(start, end)))
            }
            current = ""
            end = 0
        }

        for run in runs {
            let content = run.raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if content.isEmpty {
                flush()
                continue
            }
            var joins = false
            if explicitSpacing, let last = current.last, let next = content.first {
                joins = run.raw.first?.isWhitespace == false && !isUnspaced(last) && !isUnspaced(next)
            }
            if !joins { flush() }
            if current.isEmpty { start = run.start }
            current += content
            end = max(end, run.end)
            if run.raw.last?.isWhitespace == true { flush() }
        }
        flush()
        return words
    }

    /// Chino, japones y tailandes se escriben sin espacios entre palabras.
    private static func isUnspaced(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(scalar) || (0x3400...0x9FFF).contains(scalar)
            || (0xFF00...0xFFEF).contains(scalar) || (0x0E00...0x0E7F).contains(scalar)
    }
}

/// TTML: lineas `<p>` con `<span>` cronometrados. Se recorre por etiquetas para que los span anidados cuadren.
enum TtmlLyrics {
    private struct Context {
        var timingId: Int?
        var begin: TimeInterval = 0
        var end: TimeInterval = 0
        var background = false
        var suppressed = false
    }

    private struct Content {
        var lead: [LyricRun] = []
        var backing: [LyricRun] = []
        var plain = ""
    }

    static func parse(_ ttml: String) -> [LyricLine] {
        guard let paragraph = try? NSRegularExpression(pattern: #"(?is)<p\b([^>]*)>(.*?)</p>"#),
              let tag = try? NSRegularExpression(
                pattern: #"(?is)<!--.*?-->|<(/?)([a-z][\w:.-]*)\b((?:"[^"]*"|'[^']*'|[^'">])*)>"#
              ) else { return [] }
        var lines: [LyricLine] = []
        var firstAgent: String?
        let whole = NSRange(ttml.startIndex..., in: ttml)
        for match in paragraph.matches(in: ttml, range: whole) {
            guard let attributesRange = Range(match.range(at: 1), in: ttml),
                  let innerRange = Range(match.range(at: 2), in: ttml) else { continue }
            let attributes = String(ttml[attributesRange])
            let role = attribute("ttm:role", in: attributes)
            if role == "x-translation" || role == "x-roman" { continue }
            let content = parseContent(String(ttml[innerRange]), tag: tag)
            let lead = LyricsRuns.words(from: content.lead)
            let backing = LyricsRuns.words(from: content.backing)
            let begin = attribute("begin", in: attributes).flatMap(time)
            let end = attribute("end", in: attributes).flatMap(time)
            let agent = attribute("ttm:agent", in: attributes) ?? attribute("agent", in: attributes)
            if firstAgent == nil, agent != "v1000" { firstAgent = agent }
            let opposite = agent != nil && agent != "v1000" && agent != firstAgent
            if let first = lead.first {
                lines.append(LyricLine(
                    text: lead.map(\.text).joined(separator: " "),
                    startTime: min(begin ?? first.start, first.start),
                    words: lead,
                    endTime: lead.last?.end,
                    backing: backing,
                    oppositeSide: opposite
                ))
            } else {
                let text = content.plain.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                lines.append(LyricLine(
                    text: text, startTime: begin, endTime: end, backing: backing, oppositeSide: opposite
                ))
            }
        }
        return lines.enumerated().sorted { a, b in
            let left = a.element.startTime ?? 0, right = b.element.startTime ?? 0
            return left != right ? left < right : a.offset < b.offset
        }.map(\.element)
    }

    private static func parseContent(_ inner: String, tag: NSRegularExpression) -> Content {
        var out = Content()
        var stack: [Context] = []
        var leading = ""
        var backingLeading = ""
        var lastLead: Int?
        var lastBacking: Int?

        func append(_ raw: String) {
            let context = stack.last ?? Context()
            if context.suppressed || raw.isEmpty { return }
            let text = raw.decodingHTMLEntities()
            if context.background {
                let same = context.timingId != nil && context.timingId == lastBacking
                if !out.backing.isEmpty && (context.timingId == nil || same) {
                    out.backing[out.backing.count - 1].raw += text
                } else if context.timingId != nil {
                    out.backing.append(LyricRun(start: context.begin, end: context.end, raw: backingLeading + text))
                    backingLeading = ""
                    lastBacking = context.timingId
                } else {
                    backingLeading += text
                }
            } else {
                out.plain += text
                let same = context.timingId != nil && context.timingId == lastLead
                if !out.lead.isEmpty && (context.timingId == nil || same) {
                    out.lead[out.lead.count - 1].raw += text
                } else if context.timingId != nil {
                    out.lead.append(LyricRun(start: context.begin, end: context.end, raw: leading + text))
                    leading = ""
                    lastLead = context.timingId
                } else {
                    leading += text
                }
            }
        }

        let source = inner as NSString
        var previousEnd = 0
        for match in tag.matches(in: inner, range: NSRange(location: 0, length: source.length)) {
            if match.range.location > previousEnd {
                append(source.substring(with: NSRange(location: previousEnd, length: match.range.location - previousEnd)))
            }
            previousEnd = match.range.location + match.range.length
            guard match.range(at: 2).location != NSNotFound else { continue }
            let name = source.substring(with: match.range(at: 2)).lowercased()
            let closing = match.range(at: 1).location != NSNotFound && match.range(at: 1).length > 0
            if name == "br" && !closing {
                append(" ")
                continue
            }
            guard name == "span" else { continue }
            if closing {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }
            let attributes = match.range(at: 3).location != NSNotFound ? source.substring(with: match.range(at: 3)) : ""
            if attributes.trimmingCharacters(in: .whitespaces).hasSuffix("/") { continue }
            let parent = stack.last ?? Context()
            let role = attribute("ttm:role", in: attributes)
            var context = parent
            if let begin = attribute("begin", in: attributes).flatMap(time) {
                context.timingId = match.range.location
                context.begin = begin
                context.end = attribute("end", in: attributes).flatMap(time)
                    ?? (parent.timingId != nil ? parent.end : begin + 0.2)
            }
            context.background = parent.background || role == "x-bg"
            context.suppressed = parent.suppressed || role == "x-translation" || role == "x-roman"
            stack.append(context)
        }
        if source.length > previousEnd {
            append(source.substring(from: previousEnd))
        }
        return out
    }

    private static func attribute(_ name: String, in attributes: String) -> String? {
        let pattern = "(?i)(?<![\\w:.-])" + NSRegularExpression.escapedPattern(for: name) + "\\s*=\\s*[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes)),
              let value = Range(match.range(at: 1), in: attributes) else { return nil }
        return String(attributes[value])
    }

    static func time(_ value: String) -> TimeInterval? {
        let clock = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if clock.hasSuffix("ms") { return Double(clock.dropLast(2)).map { $0 / 1000 } }
        let stripped = clock.hasSuffix("s") ? String(clock.dropLast()) : clock
        let pieces = stripped.split(separator: ":").map { Double($0) }
        guard !pieces.isEmpty, pieces.count <= 3, pieces.allSatisfy({ $0 != nil }) else { return nil }
        return pieces.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }
}

/// LRC con una marca delante de cada palabra: `[00:27.39]<00:27.39>I <00:27.54>been`.
enum EnhancedLrc {
    private static let tailSeconds: TimeInterval = 0.8

    static func looksEnhanced(_ raw: String) -> Bool {
        raw.range(of: #"<\d{1,3}:\d{2}([.:]\d{1,3})?>"#, options: .regularExpression) != nil
    }

    static func parse(_ raw: String) -> [LyricLine] {
        guard let lineStamp = try? NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#),
              let wordStamp = try? NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>([^<]*)"#) else { return [] }

        struct Row {
            var start: TimeInterval
            var words: [(start: TimeInterval, text: String)]
            var plain: String
        }
        var offset: TimeInterval = 0
        var rows: [Row] = []
        for piece in raw.split(whereSeparator: \.isNewline) {
            let line = String(piece).trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("[offset:") {
                let digits = line.dropFirst(8).prefix { $0 != "]" }.trimmingCharacters(in: .whitespaces)
                offset = (Double(digits) ?? 0) / 1000
                continue
            }
            let text = line as NSString
            var body = line
            var start: TimeInterval?
            if let match = lineStamp.firstMatch(in: line, range: NSRange(location: 0, length: text.length)) {
                start = seconds(match, in: text) + offset
                body = text.substring(from: match.range.location + match.range.length)
            }
            let content = body as NSString
            let matches = wordStamp.matches(in: body, range: NSRange(location: 0, length: content.length))
            let words = matches.map { match -> (start: TimeInterval, text: String) in
                let range = match.range(at: 4)
                let word = range.location == NSNotFound ? "" : content.substring(with: range)
                return (max(0, seconds(match, in: content) + offset), word.decodingHTMLEntities())
            }
            guard let begin = start ?? words.first?.start else { continue }
            let plain = body.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            rows.append(Row(start: max(0, begin), words: words, plain: plain.decodingHTMLEntities()))
        }
        rows.sort { $0.start < $1.start }
        guard rows.contains(where: { !$0.words.isEmpty }) else { return [] }

        return rows.enumerated().map { index, row -> LyricLine in
            guard !row.words.isEmpty else { return LyricLine(text: row.plain, startTime: row.start) }
            let next = index + 1 < rows.count ? rows[index + 1].start : nil
            var runs: [LyricRun] = []
            for (position, word) in row.words.enumerated() where !word.text.isEmpty {
                let end = position + 1 < row.words.count
                    ? row.words[position + 1].start
                    : min(next ?? .greatestFiniteMagnitude, word.start + tailSeconds)
                runs.append(LyricRun(start: word.start, end: max(word.start, end), raw: word.text))
            }
            let words = LyricsRuns.words(from: runs)
            guard let first = words.first else { return LyricLine(text: row.plain, startTime: row.start) }
            return LyricLine(
                text: words.map(\.text).joined(separator: " "),
                startTime: min(row.start, first.start),
                words: words,
                endTime: words.last?.end
            )
        }
    }

    private static func seconds(_ match: NSTextCheckingResult, in text: NSString) -> TimeInterval {
        let minutes = Double(text.substring(with: match.range(at: 1))) ?? 0
        let secs = Double(text.substring(with: match.range(at: 2))) ?? 0
        let range = match.range(at: 3)
        let fraction = range.location == NSNotFound ? 0 : (Double("0." + text.substring(with: range)) ?? 0)
        return minutes * 60 + secs + fraction
    }

    static func stamp(_ time: TimeInterval) -> String {
        let centis = Int((max(0, time) * 100).rounded())
        return String(format: "%02d:%02d.%02d", centis / 6000, (centis / 100) % 60, centis % 100)
    }
}
