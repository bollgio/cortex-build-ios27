//
//  CortexClient.swift
//  Cortex v2 — SSE tag-streaming client (Gemini / Groq / OpenRouter), BYOK
//

import Foundation

enum CortexError: LocalizedError {
    case noAPIKey, invalidResponse, networkError(String)
    var errorDescription: String? {
        switch self {
        case .noAPIKey: return "API key non configurata."
        case .invalidResponse: return "Risposta del modello non valida."
        case .networkError(let m): return "Errore di rete: \(m)"
        }
    }
}

final class CortexClient {
    static let shared = CortexClient()
    private init() {}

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
        guard !settings.api_key.isEmpty else { throw CortexError.noAPIKey }

        onPhase("[01] Lettura sinapsi...")
        let model = deep ? settings.deep_model_name : settings.model_name
        let chosen = model.isEmpty ? "gemini-3.8-flash" : model
        let prompt = buildPrompt(userName: settings.user_name, nodes: nodes, history: history)
        var text = userInput
        if let note = imageNote, !note.isEmpty { text += "\n\n[Immagine allegata: \(note)]" }
        if image != nil { onPhase("[02] Analisi visiva...") }
        onPhase("[03] Elaborazione neural stream...")

        let raw: String
        switch settings.provider {
        case "gemini":
            raw = try await streamGemini(prompt: prompt, input: text, image: image, history: history, model: chosen, key: settings.api_key, onDelta: onDelta)
        case "groq":
            raw = try await streamOpenAI(prompt: prompt, input: text, image: image, history: history, model: chosen, key: settings.api_key,
                                         urlString: "https://api.groq.com/openai/v1/chat/completions", onDelta: onDelta)
        case "openrouter":
            raw = try await streamOpenAI(prompt: prompt, input: text, image: image, history: history, model: chosen, key: settings.api_key,
                                         urlString: "https://openrouter.ai/api/v1/chat/completions", onDelta: onDelta)
        default:
            throw CortexError.invalidResponse
        }

        onPhase("[04] Salvataggio memoria...")
        return parseTagged(raw)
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
                              model: String, key: String, onDelta: @escaping (String) -> Void) async throws -> String {
        var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent")
        comps?.queryItems = [URLQueryItem(name: "alt", value: "sse"), URLQueryItem(name: "key", value: key)]
        guard let url = comps?.url else { throw CortexError.invalidResponse }

        var parts: [[String: Any]] = [["text": input]]
        if let img = image { parts.append(["inline_data": ["mime_type": img.mime_type, "data": img.base64]]) }
        var contents: [[String: Any]] = [["role": "user", "parts": parts]]
        for turn in history.suffix(16) {
            contents.insert(["role": turn.role == "assistant" ? "model" : "user", "parts": [["text": turn.content]]], at: contents.count - 1)
        }

        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": prompt]]],
            "contents": contents,
            "generationConfig": ["maxOutputTokens": 16384, "temperature": 0.4]
        ]
        return try await sse(url: url, headers: ["Content-Type": "application/json"], body: body, onDelta: onDelta) { json in
            guard let candidates = json["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let ps = content["parts"] as? [[String: Any]] else { return nil }
            return ps.compactMap { $0["text"] as? String }.joined()
        }
    }

    // MARK: - OpenAI-compatible SSE stream

    private func streamOpenAI(prompt: String, input: String, image: ChatImage?, history: [ChatTurn],
                              model: String, key: String, urlString: String,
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
        for turn in history.suffix(16) { messages.append(["role": turn.role, "content": turn.content]) }
        messages.append(["role": "user", "content": userContent])

        let body: [String: Any] = ["model": model, "messages": messages, "stream": true,
                                   "max_tokens": 16384, "temperature": 0.4]
        return try await sse(url: url,
                             headers: ["Content-Type": "application/json", "Authorization": "Bearer \(key)"],
                             body: body, onDelta: onDelta) { json in
            guard let choices = json["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any] else { return nil }
            return delta["content"] as? String
        }
    }

    // MARK: - Generic SSE reader

    private func sse(url: URL, headers: [String: String], body: [String: Any],
                     onDelta: @escaping (String) -> Void,
                     extract: @escaping ([String: Any]) -> String?) async throws -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            // Read the server's error body so the user sees the real reason.
            var errorText = ""
            for try await line in bytes.lines.prefix(20) {
                errorText += line
                if errorText.count > 1500 { break }
            }
            throw CortexError.networkError("HTTP \(http.statusCode): \(errorText.isEmpty ? "nessun dettaglio" : errorText)")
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
