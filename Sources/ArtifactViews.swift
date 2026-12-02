//
//  ArtifactViews.swift
//  Cortex v2 — cyber theme, Markdown, HTML artifact cards, WKWebView, media
//

import SwiftUI
import WebKit
import PhotosUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Theme

extension Color {
    static let cxBg = Color(hex: "09090B")
    static let cxCard = Color(hex: "18181B")
    static let cxLine = Color(hex: "27272A")
    static let cxCyan = Color(hex: "06B6D4")
    static let cxEmerald = Color(hex: "10B981")
    static let cxMuted = Color(hex: "A1A1AA")
    static let cxText = Color(hex: "FAFAFA")

    init(hex: String) {
        let h = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: h).scanHexInt64(&v)
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255, opacity: 1)
    }
}

// MARK: - Markdown (lightweight, dependency-free)

struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block.kind {
                case .code(let code):
                    CodeBlock(code: code)
                case .heading(let level, let content):
                    Text(inline(content))
                        .font(level <= 1 ? .title3.bold() : .headline.bold())
                        .foregroundColor(.cxCyan)
                case .bullet(let content):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundColor(.cxEmerald)
                        Text(inline(content))
                    }
                case .plain(let content):
                    Text(inline(content))
                        .fixedSize(horizontal: false, vertical: true)
                case .empty:
                    EmptyView()
                }
            }
        }
    }

    private enum Block {
        case code(String), heading(Int, String), bullet(String), plain(String), empty
    }

    private var blocks: [Block] {
        var out: [Block] = []
        var inCode = false
        var code: [String] = []
        for line in text.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if inCode { out.append(.code(code.joined(separator: "\n"))); code = [] }
                inCode.toggle()
                continue
            }
            if inCode { code.append(line); continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { out.append(.empty) }
            else if t.hasPrefix("### ") { out.append(.heading(3, String(t.dropFirst(4)))) }
            else if t.hasPrefix("## ") { out.append(.heading(2, String(t.dropFirst(3)))) }
            else if t.hasPrefix("# ") { out.append(.heading(1, String(t.dropFirst(2)))) }
            else if t.hasPrefix("- ") || t.hasPrefix("* ") { out.append(.bullet(String(t.dropFirst(2)))) }
            else { out.append(.plain(t)) }
        }
        if inCode && !code.isEmpty { out.append(.code(code.joined(separator: "\n"))) }
        return out
    }

    private func inline(_ s: String) -> AttributedString {
        var result = AttributedString(s.replacingOccurrences(of: "**", with: ""))
        result.foregroundColor = .cxText
        return result
    }
}

struct CodeBlock: View {
    let code: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("CODICE").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(.cxMuted)
                Spacer()
                Button(action: {
                    UIPasteboard.general.string = code
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }) {
                    Label(copied ? "Copiato" : "Copia", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2)
                }
            }
            ScrollView(.horizontal) {
                Text(code).font(.system(size: 12, design: .monospaced)).foregroundColor(.cxEmerald)
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.5))
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cxLine))
    }
}

// MARK: - HTML artifact detection + card

func extractHTML(from text: String) -> String? {
    if let r = text.range(of: "```html"), let end = text.range(of: "```", range: r.upperBound..<text.endIndex) {
        return String(text[r.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if text.localizedCaseInsensitiveContains("<!DOCTYPE html>") { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
    return nil
}

struct ArtifactCard: View {
    let html: String
    @State private var preview = false
    @State private var share = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "cube.transparent").foregroundColor(.cxCyan)
                Text("Artifact interattivo").font(.caption.bold()).foregroundColor(.cxCyan)
                Spacer()
                Text("HTML").font(.system(size: 10, design: .monospaced)).foregroundColor(.cxMuted)
            }
            HStack(spacing: 8) {
                Button(action: { preview = true }) {
                    Label("Apri Anteprima Live", systemImage: "play.rectangle")
                        .font(.caption.bold()).foregroundColor(.black).padding(.vertical, 7)
                        .frame(maxWidth: .infinity).background(Color.cxCyan).cornerRadius(8)
                }
                Button(action: { share = true }) {
                    Label("Salva / Condividi .html", systemImage: "square.and.arrow.up")
                        .font(.caption.bold()).foregroundColor(.cxCyan).padding(.vertical, 7)
                        .frame(maxWidth: .infinity).background(Color.cxCard).cornerRadius(8)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cxCyan))
                }
            }
        }
        .padding(12)
        .background(Color.cxCard)
        .cornerRadius(10)
        .sheet(isPresented: $preview) { WebViewSheet(html: html) }
        .sheet(isPresented: $share) { ShareSheet(items: [htmlFileURL(html)]) }
    }

    private func htmlFileURL(_ html: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cortex-artifact.html")
        try? html.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

struct WebViewSheet: View {
    let html: String
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationView {
            WebView(html: html).ignoresSafeArea()
                .navigationTitle("Anteprima Live")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Chiudi") { dismiss() } } }
        }
    }
}

struct WebView: UIViewRepresentable {
    let html: String
    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView()
        w.loadHTMLString(html, baseURL: nil)
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {}
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Image compression + pickers

enum ImageCompressor {
    static func base64(from data: Data) -> ChatImage? {
        guard let ui = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1280
        let scale = min(1, maxSide / max(ui.size.width, ui.size.height))
        let size = CGSize(width: ui.size.width * scale, height: ui.size.height * scale)
        UIGraphicsBeginImageContextWithOptions(size, false, 1)
        ui.draw(in: CGRect(origin: .zero, size: size))
        let resized = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        guard let jpeg = resized?.jpegData(compressionQuality: 0.8) else { return nil }
        return ChatImage(base64: jpeg.base64EncodedString(), mime_type: "image/jpeg")
    }
}

struct PhotoPicker: UIViewControllerRepresentable {
    @Binding var imageData: Data?
    @Environment(\.dismiss) var dismiss

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ ui: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoPicker
        init(_ p: PhotoPicker) { parent = p }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            if let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    DispatchQueue.main.async { self.parent.imageData = data; self.parent.dismiss() }
                }
            } else { parent.dismiss() }
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    @Binding var imageData: Data?
    @Environment(\.dismiss) var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ p: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                parent.imageData = img.jpegData(compressionQuality: 0.8)
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
