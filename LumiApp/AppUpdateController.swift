import Foundation
import Sparkle

@MainActor
final class AppUpdateController: NSObject, SPUUpdaterDelegate {
    static let shared = AppUpdateController()

    nonisolated static let feedBaseURL = "https://github.com/CofficLab/LumiCode/releases/latest/download"
    nonisolated static let publicEDKey = "MBq8T/2Swr34XqcIgpYnPatxAaKQeGNaEWMVHdQe1vk="

    #if arch(arm64)
    nonisolated static let currentArchitecture = "arm64"
    #else
    nonisolated static let currentArchitecture = "x86_64"
    #endif

    private(set) var updaterController: SPUStandardUpdaterController?

    var updaterInitializationStub: (() -> Void)?
    var sparkleCheckStub: (() -> Void)?
    var unitTestsOverride: Bool?

    private var isUnitTestEnvironment: Bool {
        unitTestsOverride ?? LumiCodeAssembly.isRunningUnitTests
    }

    nonisolated static func feedURL(forArchitecture architecture: String) -> URL {
        precondition(
            architecture == "arm64" || architecture == "x86_64",
            "Unsupported architecture: \(architecture)"
        )
        return URL(string: "\(feedBaseURL)/appcast-\(architecture).xml")!
    }

    static var currentFeedURL: URL {
        feedURL(forArchitecture: currentArchitecture)
    }

    var automaticallyChecksForUpdates: Bool {
        updaterController?.updater.automaticallyChecksForUpdates ?? true
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        if let stub = updaterInitializationStub, updaterController == nil {
            stub()
        } else {
            ensureUpdaterInitialized()
        }
        updaterController?.updater.automaticallyChecksForUpdates = enabled
    }

    func start() {
        guard !isUnitTestEnvironment else { return }
        ensureUpdaterInitialized()
    }

    func ensureUpdaterInitialized() {
        guard updaterController == nil else { return }

        if isUnitTestEnvironment {
            updaterInitializationStub?()
            return
        }

        let controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        _ = controller.updater.clearFeedURLFromUserDefaults()
        controller.startUpdater()
        updaterController = controller
    }

    func checkForUpdates() {
        if let sparkleCheckStub {
            sparkleCheckStub()
            return
        }
        guard !isUnitTestEnvironment else { return }
        ensureUpdaterInitialized()
        updaterController?.checkForUpdates(nil)
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        Self.currentFeedURL.absoluteString
    }
}
