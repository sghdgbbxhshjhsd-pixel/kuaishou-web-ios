import SwiftUI
import AVFoundation
import UIKit

@main
struct KuaishouWebApp: App {
    init() {
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        UIApplication.shared.isIdleTimerDisabled = true
    }
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
