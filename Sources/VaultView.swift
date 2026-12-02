//
//  VaultView.swift
//  Cortex v2 — 4-tab memory vault with inline edit / swipe delete
//

import SwiftUI

struct VaultView: View {
    @EnvironmentObject var store: MemoryStore
    @Environment(\.dismiss) var dismiss
    @State private var tab = 0

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("Sezione", selection: $tab) {
                    Text("Identità").tag(0)
                    Text("Eventi").tag(1)
                    Text("Crescita & Task").tag(2)
                    Text("Curiosità").tag(3)
                }
                .pickerStyle(.segmented).padding(12)
                .background(Color.cxCard)

                Group {
                    switch tab {
                    case 0: identityList
                    case 1: eventList
                    case 2: growthList
                    default: loopList
                    }
                }
                .background(Color.cxBg)
            }
            .navigationTitle("Cortex Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Chiudi") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) { Button(action: addCurrent) { Image(systemName: "plus") } }
            }
        }
    }

    private func addCurrent() {
        let now = ISO8601DateFormatter().string(from: Date())
        switch tab {
        case 0:
            store.identity.append(IdentityNode(id: UUID().uuidString, category: "identity", key: "Nuovo", value: "", confidence: 0.8, updated_at: now, deleted: false))
        case 1:
            store.events.append(EventNode(id: UUID().uuidString, title: "Nuovo evento", event_date: now, context_notes: "",
                                          auto_expire_after: Calendar.current.date(byAdding: .day, value: 7, to: Date()).map { ISO8601DateFormatter().string(from: $0) } ?? now,
                                          status: "active", updated_at: now, deleted: false))
        case 2:
            store.growth.append(GrowthNode(id: UUID().uuidString, domain: "nuovo", current_state: "", action_required: "",
                                           history_log: [], priority: "medium", updated_at: now, deleted: false))
        default:
            store.loops.append(OpenLoopNode(id: UUID().uuidString, question_for_user: "Nuova domanda?", reason: "",
                                            trigger_after: now, asked_count: 0, resolved: false, updated_at: now, deleted: false))
        }
        store.persistAll()
    }

    // MARK: - Lists

    private var identityList: some View {
        List {
            ForEach(store.identity.indices, id: \.self) { i in
                NavigationLink(destination: IdentityEditor(index: i).environmentObject(store)) {
                    VStack(alignment: .leading) {
                        Text(store.identity[i].key).foregroundColor(.cxCyan)
                        Text(store.identity[i].value).font(.caption).foregroundColor(.cxMuted).lineLimit(2)
                    }
                }
            }
            .onDelete { store.identity.remove(atOffsets: $0); store.persistAll() }
        }.listStyle(.plain)
    }

    private var eventList: some View {
        List {
            ForEach(store.events.indices, id: \.self) { i in
                NavigationLink(destination: EventEditor(index: i).environmentObject(store)) {
                    VStack(alignment: .leading) {
                        Text(store.events[i].title).foregroundColor(.cxCyan)
                        Text(store.events[i].event_date).font(.caption).foregroundColor(.cxMuted)
                    }
                }
            }
            .onDelete { store.events.remove(atOffsets: $0); store.persistAll() }
        }.listStyle(.plain)
    }

    private var growthList: some View {
        List {
            ForEach(store.growth.indices, id: \.self) { i in
                NavigationLink(destination: GrowthEditor(index: i).environmentObject(store)) {
                    VStack(alignment: .leading) {
                        Text(store.growth[i].domain).foregroundColor(.cxCyan)
                        Text(store.growth[i].current_state).font(.caption).foregroundColor(.cxMuted).lineLimit(2)
                    }
                }
            }
            .onDelete { store.growth.remove(atOffsets: $0); store.persistAll() }
        }.listStyle(.plain)
    }

    private var loopList: some View {
        List {
            ForEach(store.loops.indices, id: \.self) { i in
                NavigationLink(destination: LoopEditor(index: i).environmentObject(store)) {
                    VStack(alignment: .leading) {
                        Text(store.loops[i].question_for_user).foregroundColor(.cxCyan)
                        Text("Richieste: \(store.loops[i].asked_count) · \(store.loops[i].resolved ? "risolta" : "aperta")")
                            .font(.caption).foregroundColor(.cxMuted)
                    }
                }
            }
            .onDelete { store.loops.remove(atOffsets: $0); store.persistAll() }
        }.listStyle(.plain)
    }
}

// MARK: - Editors

struct IdentityEditor: View {
    @EnvironmentObject var store: MemoryStore
    let index: Int
    @State private var category = ""; @State private var key = ""; @State private var value = ""
    var body: some View {
        Form {
            TextField("Categoria", text: $category)
            TextField("Chiave", text: $key)
            TextField("Valore", text: $value)
            Button("Salva") {
                guard index < store.identity.count else { return }
                var n = store.identity[index]; n.category = category; n.key = key; n.value = value
                n.updated_at = ISO8601DateFormatter().string(from: Date())
                store.identity[index] = n; store.persistAll()
            }
        }.onAppear {
            guard index < store.identity.count else { return }
            category = store.identity[index].category; key = store.identity[index].key; value = store.identity[index].value
        }
    }
}

struct EventEditor: View {
    @EnvironmentObject var store: MemoryStore
    let index: Int
    @State private var title = ""; @State private var date = ""; @State private var notes = ""; @State private var expiry = ""; @State private var status = ""
    var body: some View {
        Form {
            TextField("Titolo", text: $title)
            TextField("Data ISO", text: $date)
            TextField("Note", text: $notes)
            TextField("Scadenza ISO", text: $expiry)
            TextField("Stato (active/expired)", text: $status)
            Button("Salva") {
                guard index < store.events.count else { return }
                var n = store.events[index]; n.title = title; n.event_date = date; n.context_notes = notes
                n.auto_expire_after = expiry; n.status = status; n.updated_at = ISO8601DateFormatter().string(from: Date())
                store.events[index] = n; store.persistAll()
            }
        }.onAppear {
            guard index < store.events.count else { return }
            let n = store.events[index]; title = n.title; date = n.event_date; notes = n.context_notes; expiry = n.auto_expire_after; status = n.status
        }
    }
}

struct GrowthEditor: View {
    @EnvironmentObject var store: MemoryStore
    let index: Int
    @State private var domain = ""; @State private var state = ""; @State private var action = ""; @State private var priority = ""
    var body: some View {
        Form {
            TextField("Dominio", text: $domain)
            TextField("Stato attuale", text: $state)
            TextField("Azione richiesta", text: $action)
            TextField("Priorità (low/medium/high)", text: $priority)
            Button("Salva") {
                guard index < store.growth.count else { return }
                var n = store.growth[index]; n.domain = domain; n.current_state = state; n.action_required = action
                n.priority = priority; n.updated_at = ISO8601DateFormatter().string(from: Date())
                store.growth[index] = n; store.persistAll()
            }
        }.onAppear {
            guard index < store.growth.count else { return }
            let n = store.growth[index]; domain = n.domain; state = n.current_state; action = n.action_required; priority = n.priority
        }
    }
}

struct LoopEditor: View {
    @EnvironmentObject var store: MemoryStore
    let index: Int
    @State private var question = ""; @State private var reason = ""; @State private var trigger = ""; @State private var count = 0; @State private var resolved = false
    var body: some View {
        Form {
            TextField("Domanda", text: $question)
            TextField("Motivo", text: $reason)
            TextField("Trigger ISO", text: $trigger)
            Stepper("Richieste: \(count)", value: $count)
            Toggle("Risolta", isOn: $resolved)
            Button("Salva") {
                guard index < store.loops.count else { return }
                var n = store.loops[index]; n.question_for_user = question; n.reason = reason; n.trigger_after = trigger
                n.asked_count = count; n.resolved = resolved; n.updated_at = ISO8601DateFormatter().string(from: Date())
                store.loops[index] = n; store.persistAll()
            }
        }.onAppear {
            guard index < store.loops.count else { return }
            let n = store.loops[index]; question = n.question_for_user; reason = n.reason; trigger = n.trigger_after
            count = n.asked_count; resolved = n.resolved
        }
    }
}
