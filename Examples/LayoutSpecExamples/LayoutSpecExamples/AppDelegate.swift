import Kime
import UIKit

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        ImageLoading.set(
            loader: FallbackImageDownloader(forceOffline: LaunchOptions.forcesOffline),
            cache: nil
        )

        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}

/// Command-line launch arguments, read through the argument domain of `UserDefaults`.
enum LaunchOptions {
    /// `-example <index>` pushes that example screen at launch (0-based, in the overview's order).
    static var exampleIndex: Int? {
        guard let value = UserDefaults.standard.string(forKey: "example") else { return nil }
        return Int(value)
    }

    /// `-offline YES` never touches the network and shows the drawn placeholder images.
    static var forcesOffline: Bool {
        UserDefaults.standard.bool(forKey: "offline")
    }

    /// `-markdownStyle 1` opens the Markdown document screen with its custom style (0: default).
    static var markdownStyleIndex: Int? {
        UserDefaults.standard.string(forKey: "markdownStyle").flatMap(Int.init)
    }

    /// `-markdownMath NO` opens the highlighter screen with its math renderer off.
    static var markdownMathOff: Bool {
        UserDefaults.standard.string(forKey: "markdownMath") == "NO"
    }

    /// `-chatSpeed <0-3>` picks the chat screen's streaming speed: realistic, fast, every frame, as fast
    /// as possible.
    static var chatSpeed: Int? {
        UserDefaults.standard.string(forKey: "chatSpeed").flatMap(Int.init)
    }

    /// `-chatDiagnostics YES` prints what the chat screen saw on every frame once the reply is complete.
    static var chatDiagnostics: Bool {
        UserDefaults.standard.bool(forKey: "chatDiagnostics")
    }

    /// `-markdownScroll <points>` scrolls the Markdown document screens down that far once they appear
    /// (for screenshots).
    static var markdownScroll: CGFloat? {
        UserDefaults.standard.string(forKey: "markdownScroll").flatMap(Double.init).map { CGFloat($0) }
    }
}
