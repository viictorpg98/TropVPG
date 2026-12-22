//
//  MusicSearch.swift
//  Trop
//
//  La busqueda de YouTube Music SIN la sesion iniciada. Con la cuenta, la web de YouTube Music (la que imita la app) quita de los resultados justo la
//  cancion que se pide (comprobado el 2026-12-22 en el navegador: con sesion no salia, en una ventana privada si). Solo se busca asi: reproducir,
//  la biblioteca, los me gusta y el inicio siguen con la sesion (`InnerTubeClient.tropShared`).
//

import Foundation

actor MusicSearch {
    static let shared = MusicSearch()

    /// Sin cookies ni nada guardado: el `InnerTubeClient` usa la configuracion normal y podria arrastrar las de la cuenta.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    private struct Rejected: Error { let status: Int }

    /// La respuesta tal cual de `search`. Si YouTube rechaza la peticion sin sesion o contesta algo que no es una busqueda, se pide con la sesion.
    /// Un fallo de red o una cancelacion salen tal cual.
    func raw(query: String, params: String? = nil, continuation: String? = nil) async throws -> [String: Any] {
        do {
            return try await guest(query: query, params: params, continuation: continuation)
        } catch let rejected as Rejected {
            PlaybackReport.record("busqueda sin sesion: respuesta no valida (\(rejected.status)); se busca con la sesion")
            return try await InnerTubeClient.tropShared.search(query: query, params: params, continuation: continuation, client: .webRemix)
        }
    }

    private func guest(query: String, params: String?, continuation: String?) async throws -> [String: Any] {
        let client = YouTubeClient.webRemix
        let region = SettingsStore.shared.contentCountry
        let country = region.isEmpty ? "US" : region
        // En ingles, como el resto de la app: los textos de la respuesta se interpretan.
        let context: [String: Any] = [
            "client": ["clientName": client.clientName, "clientVersion": client.clientVersion, "hl": "en", "gl": country],
            "user": ["lockedSafetyMode": false]
        ]
        var body: [String: Any] = ["context": context, "query": query]
        if let params { body["params"] = params }
        if let continuation { body["continuation"] = continuation }

        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/search?prettyPrint=false") else { throw Rejected(status: 0) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "X-Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-\(country),en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let started = Date()
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        DiagLog.request(continuation == nil ? "search sin sesion" : "search sin sesion+continuacion",
                        status: status, ms: Int(Date().timeIntervalSince(started) * 1000), bytes: data.count)
        guard status == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["contents"] != nil || json["continuationContents"] != nil else { throw Rejected(status: status) }
        return json
    }
}
