import UIKit
import AVFoundation

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        configureMediaSession()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = BrowserViewController()
        window.makeKeyAndVisible()
        self.window = window
        application.beginReceivingRemoteControlEvents()
        return true
    }

    private func configureMediaSession() {
        AirPlayDiagnostics.shared.start()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try session.setActive(true)
            AirPlayDiagnostics.shared.logSessionSnapshot(reason: "media_session_configured")
        } catch {
            NSLog("FloatWeb audio session setup failed: %@", error.localizedDescription)
            AirPlayDiagnostics.shared.record(event: "audio.session_setup_failed", fields: ["error": error.localizedDescription])
        }
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        .allButUpsideDown
    }
}
