//
//  MemoryStore.swift
//  Cortex v2 — atomic JSON persistence, deterministic decay, session buffer
//

import Foundation

final class MemoryStore: ObservableObject {
    static let shared = MemoryStore()

    let files: [String: String] = [
        "identity_profile": "identity_profile.json",
        "ephemeral_events": "ephemeral_events.json",
        "growth_and_tasks": "growth_and_tasks.json",
        "open_loops": "open_loops.json"
    ]

    var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CortexMemory", isDirectory: true)
    }
    var backupDir: URL { root.appendingPathComponent("_backup", isDirectory: true) }
    var settingsURL: URL { root.appendingPathComponent("settings.json") }
    var chatURL: URL { root.appendingPathComponent("session_chat.json") }

    @Published var settings: CortexSettings = .default
    @Published var identity: [IdentityNode] = []
    @Published var events: [EventNode] = []
    @Published var growth: [GrowthNode] = []
    @Published var loops: [OpenLoopNode] = []
    @Published var sessionChat: [ChatTurn] = []

    private let maxBackups = 5
    private let maxContextNodes = 40
    private let maxChatTurns = 16
    private let queue = DispatchQueue(label: "cortex.store", qos: .userInitiated)

    private init() {
        bootstrap()
        loadAll()
    }

    // MARK: - Bootstrap (copies bundled seed templates on first launch)

    private func bootstrap() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)

        for (_, name) in files {
            let dest = root.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: dest.path),
               let bundled = Bundle.main.url(forResource: name.replacingOccurrences(of: ".json", with: ""),
                                             withExtension: "json", subdirectory: "CortexMemory_template") {
                try? FileManager.default.copyItem(at: bundled, to: dest)
            }
            if !FileManager.default.fileExists(atPath: dest.path) {
                try? "[]\n".write(to: dest, atomically: true, encoding: .utf8)
            }
        }
        if !FileManager.default.fileExists(atPath: settingsURL.path) {
            if let d = try? JSONEncoder().encode(CortexSettings.default) {
                try? d.write(to: settingsURL, options: .atomic)
            }
        }
        if !FileManager.default.fileExists(atPath: chatURL.path) {
            try? "[]\n".write(to: chatURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Load

    func loadAll() {
        queue.sync {
            settings = loadSettings()
            identity = load(IdentityNode.self, "identity_profile")
            events = load(EventNode.self, "ephemeral_events")
            growth = load(GrowthNode.self, "growth_and_tasks")
            loops = load(OpenLoopNode.self, "open_loops")
            sessionChat = load(ChatTurn.self, "session_chat.json")
            runDecayLocked()
        }
        publish()
    }

    private func publish() {
        DispatchQueue.main.async { self.objectWillChange.send() }
    }

    private func load<T: Decodable>(_ type: T.Type, _ name: String) -> [T] {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(name)),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        let dec = JSONDecoder()
        return arr.compactMap { item in
            guard let d = try? JSONSerialization.data(withJSONObject: item) else { return nil }
            return try? dec.decode(T.self, from: d)
        }
    }

    private func loadSettings() -> CortexSettings {
        guard let d = try? Data(contentsOf: settingsURL),
              let s = try? JSONDecoder().decode(CortexSettings.self, from: d) else { return .default }
        return s
    }

    // MARK: - Atomic write + 5 rotating backups

    private func atomicWrite<T: Encodable>(_ value: T, to url: URL) {
        if FileManager.default.fileExists(atPath: url.path) { rotate(url) }
        let tmp = url.appendingPathExtension("tmp")
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: tmp, options: .atomic)
            try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? JSONEncoder().encode(value).write(to: url, options: .atomic)
        }
    }

    private func rotate(_ url: URL) {
        let stamp = iso(Date()).replacingOccurrences(of: ":", with: "-")
        try? FileManager.default.copyItem(at: url, to: backupDir.appendingPathComponent("\(url.lastPathComponent)_\(stamp).json"))
        let stem = url.deletingPathExtension().lastPathComponent
        let all = (try? FileManager.default.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil)) ?? []
        let sorted = all.filter { $0.lastPathComponent.hasPrefix("\(stem)_") }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return a > b
        }
        for old in sorted.dropFirst(maxBackups) { try? FileManager.default.removeItem(at: old) }
    }

    func saveSettings(_ s: CortexSettings) {
        queue.sync { settings = s; atomicWrite(s, to: settingsURL) }
        publish()
    }

    func persistAll() {
        queue.sync {
            atomicWrite(identity, to: root.appendingPathComponent(files["identity_profile"]!))
            atomicWrite(events, to: root.appendingPathComponent(files["ephemeral_events"]!))
            atomicWrite(growth, to: root.appendingPathComponent(files["growth_and_tasks"]!))
            atomicWrite(loops, to: root.appendingPathComponent(files["open_loops"]!))
        }
        publish()
    }

    // MARK: - Session chat (16 turns)

    func appendChat(role: String, content: String, imageNote: String? = nil) {
        queue.sync {
            let turn = ChatTurn(role: role, content: content, image_note: imageNote)
            sessionChat.append(turn)
            if sessionChat.count > maxChatTurns { sessionChat = Array(sessionChat.suffix(maxChatTurns)) }
            atomicWrite(sessionChat, to: chatURL)
        }
        publish()
    }

    /// Called when the streaming reply finishes so the final text replaces the live bubble.
    func replaceLastAssistant(_ content: String) {
        queue.sync {
            if let i = sessionChat.indices.last, sessionChat[i].role == "assistant" {
                sessionChat[i] = ChatTurn(id: sessionChat[i].id, role: "assistant", content: content,
                                          image_note: sessionChat[i].image_note, created_at: sessionChat[i].created_at)
            }
            atomicWrite(sessionChat, to: chatURL)
        }
        publish()
    }

    func clearSessionChat() {
        queue.sync { sessionChat = []; atomicWrite(sessionChat, to: chatURL) }
        publish()
    }

    /// iOS Shortcuts capture: saves the raw thought as an event AND as a chat turn.
    func quickCapture(_ text: String) {
        queue.sync {
            let now = iso(Date())
            let e = EventNode(id: UUID().uuidString, title: "Cattura rapida", event_date: now,
                              context_notes: text, auto_expire_after: future(), status: "active",
                              updated_at: now, deleted: false)
            events.append(e)
            atomicWrite(events, to: root.appendingPathComponent(files["ephemeral_events"]!))
            sessionChat.append(ChatTurn(role: "user", content: text))
            if sessionChat.count > maxChatTurns { sessionChat = Array(sessionChat.suffix(maxChatTurns)) }
            atomicWrite(sessionChat, to: chatURL)
        }
        publish()
    }

    // MARK: - Deterministic decay

    func runDecay() { queue.sync { runDecayLocked() }; publish() }

    private func runDecayLocked() {
        let now = Date()
        var changed = false
        for i in events.indices where events[i].status != "expired" && !events[i].deleted {
            if let exp = isoDate(events[i].auto_expire_after), now > exp {
                events[i].status = "expired"; events[i].updated_at = iso(now); changed = true
            }
        }
        if changed { atomicWrite(events, to: root.appendingPathComponent(files["ephemeral_events"]!)) }
    }

    // MARK: - Mutations

    func applyMutations(_ mutations: [MemoryMutation]) -> [String] {
        let pills = queue.sync { () -> [String] in
            var out: [String] = []
            var touched: Set<String> = []
            for m in mutations {
                let ok: Bool
                switch m.action {
                case "DELETE_NODE": ok = delete(m.node_id, m.target_file)
                case "UPSERT_IDENTITY": ok = upsertIdentity(m)
                case "ADD_EVENT", "UPDATE_GROWTH", "ADD_OPEN_LOOP": ok = upsertGeneric(m)
                case "RESOLVE_OPEN_LOOP": ok = resolve(m, resolved: true)
                case "INCREMENT_ASKED_COUNT": ok = incrementAsked(m)
                default: ok = false
                }
                if ok { touched.insert(m.target_file); if !m.pill_label.isEmpty { out.append(m.pill_label) } }
            }
            for f in touched {
                let url = root.appendingPathComponent(files[f]!)
                switch f {
                case "identity_profile": atomicWrite(identity, to: url)
                case "ephemeral_events": atomicWrite(events, to: url)
                case "growth_and_tasks": atomicWrite(growth, to: url)
                case "open_loops": atomicWrite(loops, to: url)
                default: break
                }
            }
            return out
        }
        publish()
        return pills
    }

    private func delete(_ id: String?, _ file: String) -> Bool {
        guard let id else { return false }
        let before: Int
        switch file {
        case "identity_profile": before = identity.count; identity.removeAll { $0.id == id }; return identity.count < before
        case "ephemeral_events": before = events.count; events.removeAll { $0.id == id }; return events.count < before
        case "growth_and_tasks": before = growth.count; growth.removeAll { $0.id == id }; return growth.count < before
        case "open_loops": before = loops.count; loops.removeAll { $0.id == id }; return loops.count < before
        default: return false
        }
    }

    private func upsertIdentity(_ m: MemoryMutation) -> Bool {
        let p = m.payload
        if let id = m.node_id, let i = identity.firstIndex(where: { $0.id == id }) {
            guard let n = merge(identity[i], p, id) else { return false }; identity[i] = n; return true
        }
        let key = p["key"]?.value as? String ?? ""
        let cat = p["category"]?.value as? String ?? ""
        if !key.isEmpty, let i = identity.firstIndex(where: { !$0.deleted && $0.key == key && $0.category == cat }) {
            guard let n = merge(identity[i], p, identity[i].id) else { return false }; identity[i] = n; return true
        }
        let id = m.node_id ?? UUID().uuidString
        let base = IdentityNode(id: id, category: cat, key: key, value: p["value"]?.value as? String ?? "",
                                confidence: p["confidence"]?.value as? Double ?? 0.9, updated_at: iso(Date()), deleted: false)
        guard let n = merge(base, p, id) else { return false }; identity.append(n); return true
    }

    private func upsertGeneric(_ m: MemoryMutation) -> Bool {
        let p = m.payload
        let id = m.node_id ?? UUID().uuidString
        switch m.target_file {
        case "ephemeral_events":
            let base = EventNode(id: id, title: p["title"]?.value as? String ?? "", event_date: p["event_date"]?.value as? String ?? "",
                                 context_notes: p["context_notes"]?.value as? String ?? "",
                                 auto_expire_after: p["auto_expire_after"]?.value as? String ?? future(), status: p["status"]?.value as? String ?? "active",
                                 updated_at: iso(Date()), deleted: false)
            if let i = events.firstIndex(where: { $0.id == id }) { guard let n = merge(events[i], p, id) else { return false }; events[i] = n }
            else { guard let n = merge(base, p, id) else { return false }; events.append(n) }
        case "growth_and_tasks":
            let base = GrowthNode(id: id, domain: p["domain"]?.value as? String ?? "", current_state: p["current_state"]?.value as? String ?? "",
                                  action_required: p["action_required"]?.value as? String ?? "", history_log: [],
                                  priority: p["priority"]?.value as? String ?? "medium", updated_at: iso(Date()), deleted: false)
            if let i = growth.firstIndex(where: { $0.id == id }) { guard let n = merge(growth[i], p, id) else { return false }; growth[i] = n }
            else { guard let n = merge(base, p, id) else { return false }; growth.append(n) }
            if let i = growth.firstIndex(where: { $0.id == id }) { growth[i].history_log = Array(growth[i].history_log.suffix(5)) }
        case "open_loops":
            let base = OpenLoopNode(id: id, question_for_user: p["question_for_user"]?.value as? String ?? "", reason: p["reason"]?.value as? String ?? "",
                                    trigger_after: p["trigger_after"]?.value as? String ?? future(), asked_count: p["asked_count"]?.value as? Int ?? 0,
                                    resolved: p["resolved"]?.value as? Bool ?? false, updated_at: iso(Date()), deleted: false)
            if let i = loops.firstIndex(where: { $0.id == id }) { guard let n = merge(loops[i], p, id) else { return false }; loops[i] = n }
            else { guard let n = merge(base, p, id) else { return false }; loops.append(n) }
        default: return false
        }
        return true
    }

    private func resolve(_ m: MemoryMutation, resolved: Bool) -> Bool {
        guard let id = m.node_id, let i = loops.firstIndex(where: { $0.id == id }) else { return false }
        loops[i].resolved = resolved; loops[i].updated_at = iso(Date()); return true
    }

    private func incrementAsked(_ m: MemoryMutation) -> Bool {
        guard let id = m.node_id, let i = loops.firstIndex(where: { $0.id == id }) else { return false }
        loops[i].asked_count += 1; loops[i].updated_at = iso(Date()); return true
    }

    private func merge<T: MemoryNode>(_ existing: T, _ payload: [String: AnyCodable], _ id: String) -> T? {
        guard let d = try? JSONEncoder().encode(existing),
              var dict = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        for (k, v) in payload where k != "id" { dict[k] = v.value }
        dict["id"] = id; dict["updated_at"] = iso(Date())
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let node = try? JSONDecoder().decode(T.self, from: data) else { return nil }
        return node
    }

    // MARK: - Helpers

    private func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f.string(from: d)
    }
    private func isoDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f.date(from: s)
    }
    private func future() -> String { iso(Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()) }

    // MARK: - Context for the model

    func activeNodes() -> [ActiveContextNode] {
        let nodes = queue.sync { () -> [ActiveContextNode] in
            runDecayLocked()
            var out: [ActiveContextNode] = []
            func add(_ id: String, _ src: String, _ title: String, _ pri: String, _ upd: String, _ raw: [String: AnyCodable]) {
                var r = raw; r["id"] = AnyCodable(id)
                out.append(ActiveContextNode(nodeId: id, sourceFile: src, title: title, priority: pri, updatedAt: upd, raw: r))
            }
            for n in identity where !n.deleted {
                add(n.id, "identity_profile", "\(n.key): \(n.value)", "medium", n.updated_at,
                    ["key": AnyCodable(n.key), "value": AnyCodable(n.value), "category": AnyCodable(n.category)])
            }
            for n in events where !n.deleted && n.status != "expired" {
                if let e = isoDate(n.auto_expire_after), Date() > e { continue }
                add(n.id, "ephemeral_events", n.title, "high", n.updated_at, ["title": AnyCodable(n.title), "event_date": AnyCodable(n.event_date)])
            }
            for n in growth where !n.deleted {
                add(n.id, "growth_and_tasks", "\(n.domain): \(n.current_state)", n.priority, n.updated_at,
                    ["domain": AnyCodable(n.domain), "action_required": AnyCodable(n.action_required)])
            }
            for n in loops where !n.deleted && !n.resolved {
                add(n.id, "open_loops", n.question_for_user, "medium", n.updated_at,
                    ["question_for_user": AnyCodable(n.question_for_user), "trigger_after": AnyCodable(n.trigger_after), "asked_count": AnyCodable(n.asked_count)])
            }
            let order = ["high": 0, "medium": 1, "low": 2]
            out.sort { (order[$0.priority] ?? 2) != (order[$1.priority] ?? 2) ? (order[$0.priority] ?? 2) < (order[$1.priority] ?? 2) : $0.updatedAt > $1.updatedAt }
            return Array(out.prefix(maxContextNodes))
        }
        publish()
        return nodes
    }

    func dueLoops() -> [OpenLoopNode] {
        queue.sync {
            loops.filter { !$0.deleted && !$0.resolved && (isoDate($0.trigger_after).map { Date() >= $0 } ?? false) }
        }
    }
}
