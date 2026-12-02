//
//  App.swift
//  Cortex v2 — iOS / LiveContainer entry
//

import SwiftUI

@main
struct CortexApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = MemoryStore.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .onOpenURL { CortexURLHandler.handle($0) }
        }
    }
}

enum CortexURLHandler {
    static func handle(_ url: URL) {
        guard url.scheme == "cortex" else { return }
        switch url.host ?? "" {
        case "quick":
            if let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "text" })?.value, !text.isEmpty {
                store().quickCapture(text)
            }
        case "new":
            store().clearSessionChat()
        default: break
        }
    }

    private static func store() -> MemoryStore { MemoryStore.shared }
}

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MemoryStore.shared.loadAll()
        if let url = launchOptions?[.url] as? URL { CortexURLHandler.handle(url) }
        return true
    }
    func application(_ app: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        CortexURLHandler.handle(url)
        return true
    }
}
