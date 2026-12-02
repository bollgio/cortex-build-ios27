//
//  ContentView.swift
//  Cortex v2 — cyber-minimal chat, streaming, multimodal
//

import SwiftUI
import UIKit

struct ChatItem: Identifiable {
    let id: String
    var role: String              // user | assistant | system
    var content: String
    var pills: [String] = []
    var image: UIImage? = nil
}

struct ContentView: View {
    @EnvironmentObject var store: MemoryStore
    @State private var input = ""
    @State private var messages: [ChatItem] = []
    @State private var phase = ""
    @State private var isThinking = false
    @State private var deepMode = false
    @State private var showSettings = false
    @State private var showVault = false
    @State private var showMediaMenu = false
    @State private var showPhoto = false
    @State private var showCamera = false
    @State private var pickedData: Data?
    @State private var chatImage: ChatImage?

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("CORTEX").font(.system(size: 18, weight: .heavy, design: .monospaced)).foregroundColor(.cxCyan)
                    Text("v2").font(.system(size: 10, design: .monospaced)).foregroundColor(.cxMuted)
                    Spacer()
                    Button(action: { store.clearSessionChat(); loadChat() }) {
                        Image(systemName: "square.and.pencil").foregroundColor(.cxMuted)
                    }
                    Button(action: { showVault = true }) {
                        Image(systemName: "lock.rectangle.stack").foregroundColor(.cxMuted)
                    }
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape").foregroundColor(.cxMuted)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.cxCard)

                if isThinking {
                    HStack(spacing: 6) {
                        Circle().fill(Color.cxEmerald).frame(width: 6, height: 6)
                        Text(phase.isEmpty ? "[01] Lettura sinapsi..." : phase)
                            .font(.system(size: 11, design: .monospaced)).foregroundColor(.cxEmerald)
                        Spacer()
                    }
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .background(Color.cxBg)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(messages) { msg in
                                MessageRow(item: msg).id(msg.id)
                            }
                        }
                        .padding(12)
                    }
                    .background(Color.cxBg)
                    .onChange(of: messages.last?.content) { _ in
                        if let last = messages.last { withAnimation(.none) { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }

                inputBar
            }
            .background(Color.cxBg)
            .navigationBarHidden(true)
            .onAppear {
                store.loadAll()
                loadChat()
                if messages.isEmpty { messages.append(ChatItem(id: UUID().uuidString, role: "system", content: "Cortex è pronto. Dimmi cosa hai in mente.")) }
            }
            .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
            .sheet(isPresented: $showVault) { VaultView().environmentObject(store) }
            .sheet(isPresented: $showPhoto) {
                PhotoPicker(imageData: $pickedData).onChange(of: pickedData) { d in if d != nil { prepareImage(); showPhoto = false } }
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker(imageData: $pickedData).onChange(of: pickedData) { d in if d != nil { prepareImage(); showCamera = false } }
            }
            .confirmationDialog("Allega immagine", isPresented: $showMediaMenu) {
                Button("Foto dalla libreria") { showPhoto = true }
                Button("Scatta foto") { showCamera = true }
                Button("Annulla", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Input bar

    private var inputBar: some View {
        VStack(spacing: 8) {
            if let data = pickedData, let ui = UIImage(data: data) {
                HStack(spacing: 8) {
                    Image(uiImage: ui).resizable().scaledToFill().frame(width: 54, height: 54).clipped().cornerRadius(8)
                    Text("Immagine pronta").font(.caption).foregroundColor(.cxMuted)
                    Spacer()
                    Button(action: { pickedData = nil; chatImage = nil }) {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.cxMuted)
                    }
                }
                .padding(8).background(Color.cxCard).cornerRadius(8)
            }

            HStack(spacing: 8) {
                Button(action: { showMediaMenu = true }) {
                    Image(systemName: "plus.circle").font(.system(size: 22)).foregroundColor(.cxCyan)
                }
                TextField("Scrivi un pensiero…", text: $input, axis: .vertical)
                    .textFieldStyle(.plain).padding(10)
                    .background(Color.cxCard).cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.cxLine))
                    .foregroundColor(.cxText).lineLimit(1...4)
                    .autocapitalization(.none).disableAutocorrection(true)

                Button(action: { deepMode.toggle() }) {
                    Text(deepMode ? "🧠 Deep" : "⚡ Fast")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(deepMode ? Color.cxCard : Color.cxCyan.opacity(0.15))
                        .foregroundColor(deepMode ? .cxCyan : .cxEmerald)
                        .cornerRadius(8)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(deepMode ? Color.cxCyan : Color.cxEmerald))
                }

                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 26))
                        .foregroundColor(input.isEmpty || isThinking ? .cxMuted : .cxCyan)
                }
                .disabled(input.isEmpty || isThinking)
            }
        }
        .padding(12).background(Color.cxCard)
    }

    // MARK: - Logic

    private func prepareImage() {
        guard let d = pickedData else { return }
        chatImage = ImageCompressor.base64(from: d)
    }

    private func loadChat() {
        messages = store.sessionChat.map { turn in
            ChatItem(id: turn.id, role: turn.role, content: turn.content,
                     pills: [], image: nil)
        }
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || chatImage != nil else { return }
        input = ""
        isThinking = true
        phase = "[01] Lettura sinapsi..."

        let history = store.sessionChat
        let imageNote = chatImage != nil ? "foto allegata" : nil
        messages.append(ChatItem(id: UUID().uuidString, role: "user", content: text, image: UIImage(data: pickedData ?? Data())))
        store.appendChat(role: "user", content: text, imageNote: imageNote)

        let sentImage = chatImage
        let note = imageNote
        pickedData = nil
        chatImage = nil

        let liveID = UUID().uuidString
        messages.append(ChatItem(id: liveID, role: "assistant", content: ""))

        Task {
            do {
                let response = try await CortexClient.shared.stream(
                    userInput: text,
                    image: sentImage,
                    imageNote: note,
                    history: history,
                    nodes: store.activeNodes(),
                    settings: store.settings,
                    deep: deepMode,
                    onDelta: { delta in
                        DispatchQueue.main.async {
                            if let i = self.messages.firstIndex(where: { $0.id == liveID }) {
                                self.messages[i].content += delta
                            }
                        }
                    },
                    onPhase: { p in DispatchQueue.main.async { self.phase = p } }
                )
                var pills = store.applyMutations(response.mutations)
                if let notice = response.notice, !notice.isEmpty { pills.append(notice) }
                store.appendChat(role: "assistant", content: response.reply)
                await MainActor.run {
                    if let i = self.messages.firstIndex(where: { $0.id == liveID }) {
                        self.messages[i].content = response.reply
                        self.messages[i].pills = pills
                    }
                    self.isThinking = false
                    self.phase = ""
                }
            } catch {
                await MainActor.run {
                    if let i = self.messages.firstIndex(where: { $0.id == liveID }) {
                        self.messages[i].content = "Errore: \(error.localizedDescription)"
                        self.messages[i].role = "system"
                    }
                    self.isThinking = false
                    self.phase = ""
                }
            }
        }
    }
}

// MARK: - Message row

struct MessageRow: View {
    let item: ChatItem
    var body: some View {
        VStack(alignment: item.role == "user" ? .trailing : .leading, spacing: 6) {
            if let img = item.image {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(maxWidth: 220, maxHeight: 180).clipped().cornerRadius(10)
            }
            if item.role == "assistant" {
                MarkdownView(text: item.content)
            } else {
                Text(item.content).foregroundColor(.cxText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.role == "assistant", let html = extractHTML(from: item.content) {
                ArtifactCard(html: html)
            }
            if !item.pills.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(item.pills, id: \.self) { pill in
                            Text(pill).font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.cxCard).foregroundColor(.cxEmerald)
                                .cornerRadius(6).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cxLine))
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: item.role == "user" ? .trailing : .leading)
        .background(item.role == "user" ? Color.cxCard : Color.cxBg)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(item.role == "assistant" ? Color.cxCyan.opacity(0.4) : Color.cxLine))
    }
}
