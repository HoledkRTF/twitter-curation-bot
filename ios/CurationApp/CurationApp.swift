import AVFoundation
import SwiftUI

@main
struct CurationApp: App {
    @State private var settings = AppSettings()
    @State private var selectedTab: Tab = .queue
    @State private var showSettings = false

    enum Tab: Hashable {
        case queue
        case saved
    }

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                QueueView(isTabActive: selectedTab == .queue, openSettings: { showSettings = true })
                    .tabItem {
                        Label("Queue", systemImage: "rectangle.stack.fill")
                    }
                    .tag(Tab.queue)

                SavedGridView(openSettings: { showSettings = true })
                    .tabItem {
                        Label("Saved", systemImage: "heart.fill")
                    }
                    .tag(Tab.saved)
            }
            .tint(.white)
            .preferredColorScheme(.dark)
            .environment(settings)
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environment(settings)
            }
            .onAppear {
                if settings.normalizedBaseURL == nil {
                    showSettings = true
                }
            }
        }
    }
}
