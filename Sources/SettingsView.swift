//
//  SettingsView.swift
//  Cortex v2 — BYOK provider/models + JSON backup export/import
//

import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: MemoryStore
    @Environment(\.dismiss) var dismiss

    @State private var provider = "gemini"
    @State private var apiKey = ""
    @State private var modelName = ""
    @State private var deepModel = ""
    @State private var userName = ""
    @State private var message = ""
    @State private var isTesting = false
    @State private var testMessage = ""
    @State private var testOK = false
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var showImporter = false

    var body: some View {
        NavigationView {
            Form {
                Section("Provider") {
                    Picker("Provider", selection: $provider) {
                        Text("Gemini").tag("gemini")
                        Text("Groq").tag("groq")
                        Text("OpenRouter").tag("openrouter")
                    }
                    .pickerStyle(.segmented)
                }
                Section("API Key") {
                    SecureField("Chiave", text: $apiKey)
                }
                Section("Modelli") {
                    TextField("Fast (es. gemini-3.8-flash)", text: $modelName)
                    TextField("Deep / Build", text: $deepModel)
                    Text("Deep può essere un modello OpenRouter free come deepseek/deepseek-r1:free.")
                        .font(.footnote).foregroundColor(.cxMuted)
                }
                Section("Utente") {
                    TextField("Nome", text: $userName)
                }
                Section {
                    Button("Salva impostazioni") { save() }
                    Button(action: runConnectionTest) {
                        HStack {
                            Text(isTesting ? "Verifica in corso..." : "Testa connessione")
                            if isTesting { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isTesting)
                    if !message.isEmpty { Text(message).font(.footnote).foregroundColor(.cxEmerald) }
                    if !testMessage.isEmpty {
                        Text(testMessage)
                            .font(.footnote)
                            .foregroundColor(testOK ? .cxEmerald : .orange)
                    }
                }
                Section("Backup JSON") {
                    Button("Esporta backup (.json)") { exportBackup() }
                    Button("Importa backup (.json)") { showImporter = true }
                }
            }
            .scrollContentBackground(.hidden).background(Color.cxBg)
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Chiudi") { dismiss() } } }
            .onAppear { loadCurrent() }
            .sheet(isPresented: $showShare) {
                if let url = shareURL { ShareSheet(items: [url]) }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { importBackup(url) }
            }
        }
    }

    private func loadCurrent() {
        let s = store.settings
        provider = s.provider; apiKey = s.api_key; modelName = s.model_name
        deepModel = s.deep_model_name; userName = s.user_name
    }

    private func save() {
        var s = store.settings
        s.provider = provider
        s.api_key = CortexClient.sanitizeKey(apiKey)
        s.model_name = CortexClient.sanitizeModel(modelName)
        s.deep_model_name = CortexClient.sanitizeModel(deepModel, fallback: s.model_name)
        s.user_name = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.user_name.isEmpty { s.user_name = "Gioele" }
        apiKey = s.api_key
        modelName = s.model_name
        deepModel = s.deep_model_name
        store.saveSettings(s)
        message = "Salvato."
    }

    private func runConnectionTest() {
        isTesting = true
        testMessage = ""
        let p = provider
        let k = apiKey
        let m = modelName
        Task {
            let result = await CortexClient.shared.testConnection(provider: p, apiKey: k, model: m)
            await MainActor.run {
                isTesting = false
                testOK = result.ok
                testMessage = result.message
            }
        }
    }

    private func exportBackup() {
        let payload: [String: Any] = [
            "version": 2,
            "settings": settingsDict(store.settings),
            "identity_profile": store.identity.map { dict($0) },
            "ephemeral_events": store.events.map { dict($0) },
            "growth_and_tasks": store.growth.map { dict($0) },
            "open_loops": store.loops.map { dict($0) },
            "session_chat": store.sessionChat.map { dict($0) }
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cortex-backup.json")
        try? data.write(to: url, options: .atomic)
        shareURL = url
        showShare = true
    }

    private func importBackup(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let data = try? Data(contentsOf: url),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { message = "Backup non valido."; return }
        if let arr = obj["identity_profile"] as? [[String: Any]] { store.identity = decode(arr) }
        if let arr = obj["ephemeral_events"] as? [[String: Any]] { store.events = decode(arr) }
        if let arr = obj["growth_and_tasks"] as? [[String: Any]] { store.growth = decode(arr) }
        if let arr = obj["open_loops"] as? [[String: Any]] { store.loops = decode(arr) }
        store.persistAll()
        message = "Backup importato."
    }

    private func settingsDict(_ s: CortexSettings) -> [String: Any] {
        ["provider": s.provider, "api_key": s.api_key, "model_name": s.model_name,
         "deep_model_name": s.deep_model_name, "user_name": s.user_name]
    }

    private func dict<T: Encodable>(_ value: T) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(value))) as? [String: Any] ?? [:]
    }

    private func decode<T: Decodable>(_ arr: [[String: Any]]) -> [T] {
        arr.compactMap { item in
            guard let d = try? JSONSerialization.data(withJSONObject: item) else { return nil }
            return try? JSONDecoder().decode(T.self, from: d)
        }
    }
}
