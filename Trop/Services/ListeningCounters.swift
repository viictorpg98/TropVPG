//
//  ListeningCounters.swift
//  Trop
//
//  Contadores que se guardan de por vida para "Tu año": la tabla de escuchas (`event`) solo sabe de canciones oidas 30 s o mas, asi que no
//  sabe cuantas se saltaron ni cuanto hay de radio. Empiezan a contar el dia que se instala esta version (`since`), y las tarjetas lo dicen.
//  Las canciones de dormir no cuentan. Todo va en el movil (y en la copia de seguridad).
//

import Foundation

enum ListeningCounters {
    struct Month: Codable {
        var plays = 0
        var skips = 0
        var seconds = 0.0
        var radioPlays = 0
        var radioSkips = 0
        var radioSeconds = 0.0
        var radioSessions = 0
    }

    private static let monthsKey = "counters.months.v1"
    private static let requestsKey = "counters.requests.v1"
    private static let sinceKey = "counters.since.v1"
    /// Las cuentas se apuntan una detras de otra en esta cola, y se leen directamente. Sin candados: escribir en UserDefaults con un
    /// candado que el hilo principal pueda estar esperando congela la app.
    private static let writeQueue = DispatchQueue(label: "com.686udjie.Trop.ListeningCounters", qos: .utility)

    private static func monthKey(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// Desde cuando se cuenta (el primer dia que se apunto algo).
    static var since: Date? {
        (UserDefaults.standard.object(forKey: sinceKey) as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    static func months() -> [String: Month] {
        loadMonths()
    }

    private static func loadMonths() -> [String: Month] {
        guard let data = UserDefaults.standard.data(forKey: monthsKey) else { return [:] }
        return (try? JSONDecoder().decode([String: Month].self, from: data)) ?? [:]
    }

    private static func saveMonths(_ months: [String: Month]) {
        if let data = try? JSONEncoder().encode(months) { UserDefaults.standard.set(data, forKey: monthsKey) }
        if UserDefaults.standard.object(forKey: sinceKey) == nil {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: sinceKey)
        }
    }

    /// Una cancion que deja de sonar: `origin` empieza por "radio" si la puso la radio; `reason`, como en el registro (entera, saltada...).
    static func record(origin: String, reason: String, elapsed: TimeInterval, sleep: Bool) {
        guard !sleep, elapsed >= 1 else { return }
        let date = Date()
        writeQueue.async {
            var months = loadMonths()
            let key = monthKey(date)
            var month = months[key] ?? Month()
            month.plays += 1
            month.seconds += elapsed
            if reason == "saltada" { month.skips += 1 }
            if origin.hasPrefix("radio") {
                month.radioPlays += 1
                month.radioSeconds += elapsed
                if reason == "saltada" { month.radioSkips += 1 }
            }
            months[key] = month
            saveMonths(months)
        }
    }

    /// Una radio que empieza (o un cambio de ambiente) con lo que se pidio.
    static func recordRadioRequest(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let date = Date()
        writeQueue.async {
            var months = loadMonths()
            let key = monthKey(date)
            var month = months[key] ?? Month()
            month.radioSessions += 1
            months[key] = month
            saveMonths(months)

            var requests = loadRequests()
            requests[String(clean.lowercased().prefix(80)), default: 0] += 1
            if requests.count > 120 {
                let keep = requests.sorted { $0.value > $1.value }.prefix(60)
                requests = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            }
            if let data = try? JSONEncoder().encode(requests) { UserDefaults.standard.set(data, forKey: requestsKey) }
        }
    }

    private static func loadRequests() -> [String: Int] {
        guard let data = UserDefaults.standard.data(forKey: requestsKey) else { return [:] }
        return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
    }

    /// Lo que mas pides a la radio (en minusculas, como se guardo).
    static func topRequests(limit: Int) -> [(text: String, count: Int)] {
        loadRequests().sorted { $0.value > $1.value }.prefix(limit).map { (text: $0.key, count: $0.value) }
    }

    /// La suma de los meses de un periodo (`year` nil = todo lo contado).
    static func total(year: Int?) -> Month {
        var sum = Month()
        for (key, month) in months() {
            if let year, !key.hasPrefix(String(format: "%04d-", year)) { continue }
            sum.plays += month.plays
            sum.skips += month.skips
            sum.seconds += month.seconds
            sum.radioPlays += month.radioPlays
            sum.radioSkips += month.radioSkips
            sum.radioSeconds += month.radioSeconds
            sum.radioSessions += month.radioSessions
        }
        return sum
    }
}
