//
//  CortexClient.swift
//  Cortex v2 — SSE tag-streaming client (Gemini / Groq / OpenRouter), BYOK
//

import Foundation

enum CortexError: LocalizedError {
    case noAPIKey, invalidResponse, networkError(String), modelNotFound(String), modelUnavailable(String)
    var errorDescription: String? {
        switch self {
        case .noAPIKey: return "API key non configurata."
        case .invalidResponse: return "Risposta del modello non valida."
        case .networkError(let m), .modelNotFound(let m), .modelUnavailable(let m): return m
        }
    }
}

final class CortexClient {
    static let shared = CortexClient()
    private init() {}

    static func sanitizeKey(_ raw: String) -> String {
        let stripped = raw.components(separatedBy: .whitespacesAndNewlines).joined()
        let invisible = CharacterSet(charactersIn: "\u{200B}\u{200C}\u{200D}\u{FEFF}")
        return stripped.components(separatedBy: invisible).joined()
    }

    static func sanitizeModel(_ raw: String, fallback: String = "gemini-3.8-flash") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    // MARK: - Public streaming entry

    func stream(
        userInput: String,
        image: ChatImage?,
        imageNote: String?,
        history: [ChatTurn],
        nodes: [ActiveContextNode],
        settings: CortexSettings,
        deep: Bool,
        onDelta: @escaping (String) -> Void,
        onPhase: @escaping (String) -> Void
    ) async throws -> CortexLLMResponse {
        let cleanKey = Self.sanitizeKey(settings.api_key)
        guard !cleanKey.isEmpty else { throw CortexError.noAPIKey }

        onPhase("[01] Lettura sinapsi...")
        let chosen = Self.sanitizeModel(deep ? settings.deep_model_name : settings.model_name)
        let prompt = buildPrompt(userName: settings.user_name, nodes: nodes, history: history)
        var text = userInput
        if let note = imageNote, !note.isEmpty { text += "\n\n[Immagine allegata: \(note)]" }
        if image != nil { onPhase("[02] Analisi visiva...") }
        onPhase("[03] Elaborazione neural stream...")

        var raw: String
        var fallbackNotice: String? = nil
        switch settings.provider {
        case "gemini":
            do {
                raw = try await streamGemini(prompt: prompt, input: text, image: image, history: history, model: chosen, key: cleanKey, onDelta: onDelta)
            } catch CortexError.modelNotFound where chosen != "gemini-3.5-flash-lite" {
                let fallback = "gemini-3.5-flash-lite"
                onPhase("[03] Modello \(chosen) non disponibile, provo \(fallback)...")
                raw = try await streamGemini(prompt: prompt, input: text, image: image, history: history, model: fallback, key: cleanKey, onDelta: onDelta)
                fallbackNotice = "Fallback: \(fallback)"
            } catch CortexError.modelUnavailable where chosen != "gemini-3.5-flash-lite" {
                let fallback = "gemini-3.5-flash-lite"
                onPhase("[03] \(chosen) sovraccarico (503), provo \(fallback)...")
                raw = try await streamGemini(prompt: prompt, input: text, image: image, history: history, model: fallback, key: cleanKey, onDelta: onDelta)
                fallbackNotice = "Fallback: \(fallback)"
            }
        case "groq":
            raw = try await streamOpenAI(prompt: prompt, input: text, image: image, history: history, model: chosen, key: cleanKey,
                                         urlString: "https://api.groq.com/openai/v1/chat/completions", onDelta: onDelta)
        case "openrouter":
            raw = try await streamOpenAI(prompt: prompt, input: text, image: image, history: history, model: chosen, key: cleanKey,
                                         urlString: "https://openrouter.ai/api/v1/chat/completions", onDelta: onDelta)
        default:
            throw CortexError.invalidResponse
        }

        onPhase("[04] Salvataggio memoria...")
        var parsed = parseTagged(raw)
        parsed.notice = fallbackNotice
        return parsed
    }

    // MARK: - Connection diagnostic

    func testConnection(provider: String, apiKey: String, model: String) async -> (ok: Bool, message: String) {
        let cleanKey = Self.sanitizeKey(apiKey)
        guard !cleanKey.isEmpty else { return (false, "Inserisci prima una API key.") }
        let chosen = Self.sanitizeModel(model)

        do {
            switch provider {
            case "gemini":
                do {
                    _ = try await streamGemini(
                        prompt: "Rispondi solo OK.",
                        input: "OK",
                        image: nil,
                        history: [],
                        model: chosen,
                        key: cleanKey,
                        maxTokens: 16,
                        onDelta: { _ in }
                    )
                    return (true, "Connessione riuscita! Chiave e modello (\(chosen)) validi.")
                } catch CortexError.modelNotFound where chosen != "gemini-3.5-flash-lite" {
                    let fallback = "gemini-3.5-flash-lite"
                    _ = try await streamGemini(
                        prompt: "Rispondi solo OK.",
                        input: "OK",
                        image: nil,
                        history: [],
                        model: fallback,
                        key: cleanKey,
                        maxTokens: 16,
                        onDelta: { _ in }
                    )
                    return (true, "Chiave valida! '\(chosen)' non è disponibile, ma '\(fallback)' funziona.")
                } catch CortexError.modelUnavailable where chosen != "gemini-3.5-flash-lite" {
                    let fallback = "gemini-3.5-flash-lite"
                    _ = try await streamGemini(
                        prompt: "Rispondi solo OK.",
                        input: "OK",
                        image: nil,
                        history: [],
                        model: fallback,
                        key: cleanKey,
                        maxTokens: 16,
                        onDelta: { _ in }
                    )
                    return (true, "Chiave valida! '\(chosen)' è temporaneamente sovraccarico (503), ma '\(fallback)' funziona.")
                }
            case "groq":
                _ = try await streamOpenAI(
                    prompt: "Rispondi solo OK.",
                    input: "OK",
                    image: nil,
                    history: [],
                    model: chosen,
                    key: cleanKey,
                    urlString: "https://api.groq.com/openai/v1/chat/completions",
                    maxTokens: 16,
                    onDelta: { _ in }
                )
                return (true, "Connessione Groq riuscita! Modello: \(chosen).")
            case "openrouter":
                _ = try await streamOpenAI(
                    prompt: "Rispondi solo OK.",
                    input: "OK",
                    image: nil,
                    history: [],
                    model: chosen,
                    key: cleanKey,
                    urlString: "https://openrouter.ai/api/v1/chat/completions",
                    maxTokens: 16,
                    onDelta: { _ in }
                )
                return (true, "Connessione OpenRouter riuscita! Modello: \(chosen).")
            default:
                return (false, "Provider non supportato.")
            }
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: - Prompt

    private func buildPrompt(userName: String, nodes: [ActiveContextNode], history: [ChatTurn]) -> String {
        let now = Date()
        let df = DateFormatter(); df.locale = Locale(identifier: "it_IT"); df.dateFormat = "dd MMMM yyyy, EEEE"
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let nodeData = (try? JSONSerialization.data(withJSONObject: nodes.map { nodeDict($0) }, options: [.prettyPrinted])) ?? Data("[]".utf8)
        let nodesJSON = String(data: nodeData, encoding: .utf8) ?? "[]"
        let hist = history.suffix(16).map { ["role": $0.role == "assistant" ? "assistant" : "user", "content": $0.content, "image_note": $0.image_note ?? ""] }
        let histData = (try? JSONSerialization.data(withJSONObject: hist, options: [.prettyPrinted])) ?? Data("[]".utf8)
        let historyJSON = String(data: histData, encoding: .utf8) ?? "[]"

        return """
        Sei Cortex, un OS di memoria personale. Utente: \(userName). Oggi: \(df.string(from: now)), \(tf.string(from: now)).
        Tono: italiano naturale, tagliente, diretto, osservante. Pari a pari. Mai ripetitivo, mai leccapiedi.

        STRICT GROUNDING RULE: non inventare, immaginare o dare per scontato voti, appuntamenti o eventi che non siano esplicitamente presenti nei nodi qui sotto o nella conversazione. Se non lo sai, chiedi. Non riassumere cose già dette.

        MEMORIA ATTIVA (deleted == false, status != expired):
        \(nodesJSON)

        ULTIMI 16 TURN DELLA CONVERSAZIONE (session_chat.json):
        \(historyJSON)

        REGOLE ORIENTATE ALL'UTENTE:
        - Quando l'utente risponde o affronta una domanda presente in open_loops.json, emetti SUBITO una mutazione RESOLVE_OPEN_LOOP con l'id esatto di quel nodo.
        - Non fare mai la stessa domanda due volte nella stessa sessione.
        - Se c'è un open_loop scaduto, poni AL MASSIMO una domanda, in modo organico, a fine risposta, e emetti INCREMENT_ASKED_COUNT col suo id reale.
        - Se ti chiedono una presentazione interattiva, dashboard o mini-app, genera un documento HTML completo e autonomo in un blocco ```html dentro <reply>.

        FORMATO DI OUTPUT OBBLIGATORIO (testo semplice, niente JSON avvolgente):
        <reply>
        Risposta in italiano, Markdown. Nessun tag HTML tranne il blocco ```html quando richiesto.
        </reply>
        <mutations>
        [{"action":"UPSERT_IDENTITY | ADD_EVENT | UPDATE_GROWTH | ADD_OPEN_LOOP | RESOLVE_OPEN_LOOP | DELETE_NODE | INCREMENT_ASKED_COUNT","target_file":"identity_profile | ephemeral_events | growth_and_tasks | open_loops","node_id":"id-reale-o-null","payload":{},"pill_label":"Etichetta max 4 parole"}]
        </mutations>

        CAMPI PAYLOAD (snake_case, possono essere parziali):
        - identity_profile: category, key, value, confidence
        - ephemeral_events: title, event_date, context_notes, auto_expire_after, status
        - growth_and_tasks: domain, current_state, action_required, history_log (max 5), priority
        - open_loops: question_for_user, reason, trigger_after, asked_count, resolved
        Usa sempre l'"id" reale dei nodi per aggiornare, risolvere o cancellare. Se non serve alcuna mutazione, <mutations>[]</mutations>.
        """
    }

    private func nodeDict(_ n: ActiveContextNode) -> [String: Any] {
        var d: [String: Any] = ["node_id": n.nodeId, "source_file": n.sourceFile, "title": n.title,
                                "priority": n.priority, "updated_at": n.updatedAt]
        for (k, v) in n.raw { d[k] = v.value is NSNull ? NSNull() : v.value }
        return d
    }

    // MARK: - Gemini SSE stream

    private func streamGemini(prompt: String, input: String, image: ChatImage?, history: [ChatTurn],
                              model: String, key: String, maxTokens: Int = 16384,
                              onDelta: @escaping (String) -> Void) async throws -> String {
        var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent")
        comps?.queryItems = [URLQueryItem(name: "alt", value: "sse"), URLQueryItem(name: "key", value: key)]
        guard let url = comps?.url else { throw CortexError.invalidResponse }

        let safeInput = input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "[immagine]" : input
        var parts: [[String: Any]] = [["text": safeInput]]
        if let img = image { parts.append(["inline_data": ["mime_type": img.mime_type, "data": img.base64]]) }
        var contents: [[String: Any]] = []
        for turn in history.suffix(16) {
            let trimmed = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            contents.append(["role": turn.role == "assistant" ? "model" : "user", "parts": [["text": trimmed]]])
        }
        contents.append(["role": "user", "parts": parts])

        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": prompt]]],
            "contents": contents,
            "generationConfig": ["maxOutputTokens": maxTokens, "temperature": 0.4]
        ]
        return try await sse(url: url, headers: ["Content-Type": "application/json"], body: body, model: model, onDelta: onDelta) { json in
            guard let candidates = json["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let ps = content["parts"] as? [[String: Any]] else { return nil }
            return ps.compactMap { $0["text"] as? String }.joined()
        }
    }

    // MARK: - OpenAI-compatible SSE stream

    private func streamOpenAI(prompt: String, input: String, image: ChatImage?, history: [ChatTurn],
                              model: String, key: String, urlString: String, maxTokens: Int = 16384,
                              onDelta: @escaping (String) -> Void) async throws -> String {
        guard let url = URL(string: urlString) else { throw CortexError.invalidResponse }
        var userContent: Any = input
        if let img = image {
            userContent = [
                ["type": "text", "text": input],
                ["type": "image_url", "image_url": ["url": "data:\(img.mime_type);base64,\(img.base64)"]]
            ]
        }
        var messages: [[String: Any]] = [["role": "system", "content": prompt]]
        for turn in history.suffix(16) {
            let trimmed = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            messages.append(["role": turn.role, "content": trimmed])
        }
        messages.append(["role": "user", "content": userContent])

        let body: [String: Any] = ["model": model, "messages": messages, "stream": true,
                                   "max_tokens": maxTokens, "temperature": 0.4]
        return try await sse(url: url,
                             headers: ["Content-Type": "application/json", "Authorization": "Bearer \(key)"],
                             body: body, model: model, onDelta: onDelta) { json in
            guard let choices = json["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any] else { return nil }
            return delta["content"] as? String
        }
    }

    // MARK: - Generic SSE reader

    private func sse(url: URL, headers: [String: String], body: [String: Any], model: String,
                     onDelta: @escaping (String) -> Void,
                     extract: @escaping ([String: Any]) -> String?) async throws -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            var errorText = ""
            for try await line in bytes.lines.prefix(40) {
                errorText += line
                if errorText.count > 2500 { break }
            }
            throw mapHTTPError(status: http.statusCode, body: errorText, model: model)
        }

        var raw = ""
        var visible = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let chunk = extract(json), !chunk.isEmpty else { continue }
            raw += chunk
            let current = visiblePart(raw)
            if current.count > visible.count {
                let delta = String(current.dropFirst(visible.count))
                visible = current
                onDelta(delta)
            }
        }
        if raw.isEmpty { throw CortexError.invalidResponse }
        return raw
    }

    private func mapHTTPError(status: Int, body: String, model: String) -> CortexError {
        var errObj: [String: Any]? = nil
        if let data = body.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) {
            if let dict = parsed as? [String: Any] {
                errObj = (dict["error"] as? [String: Any]) ?? dict
            } else if let arr = parsed as? [[String: Any]], let first = arr.first {
                errObj = (first["error"] as? [String: Any]) ?? first
            }
        }

        let apiMessage = (errObj?["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let apiStatus = (errObj?["status"] as? String ?? "").uppercased()
        let details = errObj?["details"] as? [[String: Any]] ?? []
        let reasons = details.compactMap { ($0["reason"] as? String)?.uppercased() }
        let lower = apiMessage.lowercased()

        if reasons.contains("API_KEY_INVALID") ||
            lower.contains("api key not valid") ||
            lower.contains("invalid api key") ||
            lower.contains("incorrect api key") ||
            status == 401 {
            return .networkError("Chiave API non valida. Controlla di averla copiata senza spazi da https://aistudio.google.com/apikey e che l'API Generative Language sia attiva.")
        }

        if reasons.contains("SERVICE_DISABLED") ||
            reasons.contains("API_NOT_ACTIVATED") ||
            lower.contains("has not been used in project") ||
            lower.contains("is disabled") ||
            lower.contains("not enabled") {
            return .networkError("L'API Generative Language non è attiva per questa chiave. Attivala su Google AI Studio o Google Cloud Console.")
        }

        if status == 404 ||
            apiStatus == "NOT_FOUND" ||
            lower.contains("not found") ||
            lower.contains("is not supported for generatecontent") ||
            lower.contains("does not exist") ||
            lower.contains("invalid model") {
            return .modelNotFound("Modello '\(model)' non trovato o non supportato. Prova 'gemini-3.8-flash' o 'gemini-3.5-flash-lite' nelle Impostazioni.")
        }

        if status == 503 ||
            apiStatus == "UNAVAILABLE" ||
            lower.contains("high demand") ||
            lower.contains("overloaded") {
            return .modelUnavailable("Il modello '\(model)' è momentaneamente sovraccarico (503). Riprova tra qualche secondo.")
        }

        if status == 429 ||
            apiStatus == "RESOURCE_EXHAUSTED" ||
            reasons.contains("RATE_LIMIT_EXCEEDED") ||
            lower.contains("quota") ||
            lower.contains("rate limit") {
            return .networkError("Quota API esaurita o troppe richieste. Attendi qualche secondo o controlla i limiti su Google AI Studio.")
        }

        if lower.contains("location is not supported") || lower.contains("country") {
            return .networkError("Regione non supportata dall'API.")
        }

        if status == 403 {
            return .networkError("Accesso negato (403). Verifica i permessi della chiave API.")
        }

        if !apiMessage.isEmpty {
            let short = String(apiMessage.prefix(160))
            return .networkError("Richiesta rifiutata (HTTP \(status)): \(short)")
        }

        return .networkError("Errore di connessione (HTTP \(status)). Controlla chiave API, modello e connessione.")
    }

    // MARK: - Tag parsing

    /// Returns only the <reply> portion while streaming; drops <mutations> entirely.
    private func visiblePart(_ raw: String) -> String {
        if raw.range(of: "<reply>") != nil {
            let after = raw[raw.range(of: "<reply>")!.upperBound...]
            if let end = after.range(of: "</reply>") { return String(after[..<end.lowerBound]) }
            return String(after)
        }
        // Model ignored tags: hide anything that looks like a mutations block.
        if let m = raw.range(of: "<mutations>") { return String(raw[..<m.lowerBound]) }
        return raw
    }

    private func parseTagged(_ raw: String) -> CortexLLMResponse {
        let reply = visiblePart(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        var mutations: [MemoryMutation] = []
        if let a = raw.range(of: "<mutations>"), let b = raw.range(of: "</mutations>") {
            let inner = String(raw[a.upperBound..<b.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = inner.data(using: .utf8),
               let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
                mutations = arr.compactMap { m in
                    let action = m["action"] as? String ?? ""
                    guard !action.isEmpty else { return nil }
                    let payload = (m["payload"] as? [String: Any] ?? [:]).mapValues { AnyCodable($0) }
                    return MemoryMutation(action: action, target_file: m["target_file"] as? String ?? "",
                                          node_id: m["node_id"] as? String,
                                          payload: payload, pill_label: m["pill_label"] as? String ?? "")
                }
            }
        }
        return CortexLLMResponse(reply: reply, mutations: mutations)
    }
}
