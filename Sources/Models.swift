//
//  Models.swift
//  Cortex v2 — iOS-only personal living memory OS
//

import Foundation

protocol MemoryNode: Codable, Equatable, Identifiable {
    var id: String { get }
    var updated_at: String { get set }
    var deleted: Bool { get set }
}

struct IdentityNode: Codable, Equatable, Identifiable, MemoryNode {
    var id: String
    var category: String
    var key: String
    var value: String
    var confidence: Double
    var updated_at: String
    var deleted: Bool
}

struct EventNode: Codable, Equatable, Identifiable, MemoryNode {
    var id: String
    var title: String
    var event_date: String
    var context_notes: String
    var auto_expire_after: String
    var status: String
    var updated_at: String
    var deleted: Bool
}

struct GrowthNode: Codable, Equatable, Identifiable, MemoryNode {
    var id: String
    var domain: String
    var current_state: String
    var action_required: String
    var history_log: [String]
    var priority: String
    var updated_at: String
    var deleted: Bool
}

struct OpenLoopNode: Codable, Equatable, Identifiable, MemoryNode {
    var id: String
    var question_for_user: String
    var reason: String
    var trigger_after: String
    var asked_count: Int
    var resolved: Bool
    var updated_at: String
    var deleted: Bool
}

// MARK: - Settings (local only, never leaves the device)

struct CortexSettings: Codable {
    var provider: String          // gemini | groq | openrouter
    var api_key: String
    var model_name: String        // Fast
    var deep_model_name: String   // Deep / Build
    var user_name: String

    static let `default` = CortexSettings(
        provider: "gemini",
        api_key: "",
        model_name: "gemini-3.8-flash",
        deep_model_name: "gemini-3.8-flash",
        user_name: "Gioele"
    )
}

// MARK: - Session chat (last 16 turns, persisted)

struct ChatTurn: Codable, Equatable, Identifiable {
    let id: String
    let role: String              // user | assistant
    let content: String
    let image_note: String?       // short note on an attached image
    let created_at: String

    init(id: String = UUID().uuidString, role: String, content: String, image_note: String? = nil, created_at: String = "") {
        self.id = id
        self.role = role
        self.content = content
        self.image_note = image_note
        self.created_at = created_at.isEmpty ? Self.iso() : created_at
    }

    static func iso() -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        return f.string(from: Date())
    }
}

struct ChatImage: Codable {
    let base64: String
    let mime_type: String         // image/jpeg
}

// MARK: - LLM output

struct MemoryMutation: Codable {
    var action: String
    var target_file: String
    var node_id: String?
    var payload: [String: AnyCodable]
    var pill_label: String
}

struct CortexLLMResponse {
    var reply: String
    var mutations: [MemoryMutation]
    var notice: String? = nil
}

// MARK: - Type-erased Codable

struct AnyCodable: Codable {
    let value: Any
    init(_ value: Any) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if (try? c.decodeNil()) == true { value = NSNull(); return }
        if let v = try? c.decode(Int.self) { value = v }
        else if let v = try? c.decode(Double.self) { value = v }
        else if let v = try? c.decode(Bool.self) { value = v }
        else if let v = try? c.decode(String.self) { value = v }
        else if let v = try? c.decode([AnyCodable].self) { value = v.map { $0.value } }
        else if let v = try? c.decode([String: AnyCodable].self) { value = v.mapValues { $0.value } }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported value") }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch value {
        case let v as Int: try c.encode(v)
        case let v as Double: try c.encode(v)
        case let v as Bool: try c.encode(v)
        case let v as String: try c.encode(v)
        case let v as [Any]: try c.encode(v.map { AnyCodable($0) })
        case let v as [String: Any]: try c.encode(v.mapValues { AnyCodable($0) })
        case is NSNull: try c.encodeNil()
        default: try c.encode(String(describing: value))
        }
    }
}

// MARK: - Active context node (snake_case for the model)

struct ActiveContextNode: Codable, Identifiable {
    var id: String { nodeId }
    let nodeId: String
    let sourceFile: String
    let title: String
    let priority: String
    let updatedAt: String
    let raw: [String: AnyCodable]

    enum CodingKeys: String, CodingKey {
        case nodeId = "node_id"
        case sourceFile = "source_file"
        case title, priority
        case updatedAt = "updated_at"
        case raw
    }
}
