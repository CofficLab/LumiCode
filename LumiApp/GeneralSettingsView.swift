import LumiUI
import SwiftUI

@MainActor
struct GeneralSettingsView: View {
    let controller: AppUpdateController

    @State private var automaticallyChecks: Bool = true

    init(controller: AppUpdateController = .shared) {
        self.controller = controller
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    var body: some View {
        AppSettingsContentScaffold {
            VStack(alignment: .leading, spacing: 20) {
                AppSettingSection(title: "About") {
                    AppSettingRow(
                        title: "Version",
                        description: "LumiCode \(appVersion) (\(buildNumber))",
                        icon: "info.circle"
                    ) {
                        Text("\(appVersion) (\(buildNumber))")
                            .foregroundStyle(.secondary)
                    }
                }

                AppSettingSection(
                    title: "Software Updates",
                    footer: "LumiCode follows the Stable release channel and downloads updates from GitHub Releases."
                ) {
                    VStack(spacing: 12) {
                        AppSettingRow(
                            title: "Release Channel",
                            description: "Stable releases only",
                            icon: "checkmark.seal"
                        ) {
                            Text("Stable")
                                .foregroundStyle(.secondary)
                        }

                        AppSettingRow(
                            title: "Check for Updates",
                            description: "Look for a newer Stable version on GitHub Releases.",
                            icon: "arrow.triangle.2.circlepath"
                        ) {
                            AppButton(
                                "Check for Updates",
                                systemImage: "arrow.triangle.2.circlepath",
                                style: .secondary,
                                size: .small
                            ) {
                                controller.checkForUpdates()
                            }
                            .accessibilityIdentifier("lumicode.settings.general.check-for-updates")
                        }

                        AppToggleRow(
                            title: "Automatically check for updates",
                            systemImage: "clock.arrow.circlepath",
                            description: "Check for new Stable releases in the background.",
                            isOn: Binding(
                                get: { automaticallyChecks },
                                set: { newValue in
                                    automaticallyChecks = newValue
                                    controller.setAutomaticallyChecksForUpdates(newValue)
                                }
                            )
                        )
                        .accessibilityIdentifier("lumicode.settings.general.automatic-checks")
                    }
                }
            }
            .padding(20)
        }
        .onAppear {
            automaticallyChecks = controller.automaticallyChecksForUpdates
        }
    }
}
