import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var appUpdater: AppUpdateController
    @AppStorage("integrations.clipboardSuggestions") private var clipboardSuggestions = AppPreferenceDefaults.clipboardSuggestions

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }
            downloads
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }
            engine
                .tabItem { Label("Engine", systemImage: "wrench.and.screwdriver") }
            privacy
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
            about
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 610, height: 440)
        .padding(18)
    }

    private var general: some View {
        Form {
            Section("Updates") {
                if appUpdater.isConfigured {
                    LabeledContent("Vidindir", value: "Checks daily for updates")
                    Button("Check for App Updates…") { appUpdater.checkForUpdates() }
                } else {
                    Text("This build doesn’t check for app updates.")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Library") {
                Text("All Media includes every saved link. Review Later is a list you can work through without deleting links or files.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Suggest copied media links", isOn: $clipboardSuggestions)
                Text("When you return to Vidindir, offer to add the link on the clipboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var downloads: some View {
        Form {
            Section("Default Download") {
                Picker("Format", selection: formatBinding) {
                    Text("Video (MP4)").tag(DownloadFormat.mp4)
                    Text("Audio (MP3)").tag(DownloadFormat.mp3)
                }
                if model.selectedFormat == .mp4 {
                    Picker("Quality", selection: qualityBinding) {
                        ForEach(DownloadQuality.allCases) { quality in
                            Text(quality.displayName).tag(quality)
                        }
                    }
                }
                LabeledContent("Folder") {
                    HStack {
                        Text(model.destinationDirectory.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: model.chooseDestinationDirectory)
                    }
                }
            }

            Section {
                Text("Video and audio can use different folders. Quality applies to video.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var engine: some View {
        Form {
            Section("Download Engine") {
                LabeledContent("Status") {
                    Label(
                        model.engineStatus.isReady ? "Ready" : "Needs attention",
                        systemImage: model.engineStatus.isReady
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(model.engineStatus.isReady ? VidindirTheme.success : .orange)
                }
                LabeledContent("Automatic maintenance") {
                    Text("Enabled · checked daily")
                        .foregroundStyle(.secondary)
                }
                Text(model.engineUpdateMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Refresh Status", action: model.refreshEngineStatus)
                    Button("Update Engine Now…", action: model.updateEngineNow)
                        .disabled(
                            model.hasPendingDownloads || model.isEnqueuingDownload || model.phase.isBusy
                                || model.isInstallingTools
                                || model.isCheckingEngineUpdates
                        )
                    if !model.engineStatus.isReady {
                        Button(model.engineSetupActionLabel, action: model.prepareEngine)
                            .disabled(model.hasPendingDownloads || model.isEnqueuingDownload || model.phase.isBusy
                                      || model.isInstallingTools || model.isCheckingEngineUpdates)
                            .buttonStyle(.borderedProminent)
                            .tint(VidindirTheme.accent)
                    }
                }
            }

            Section("Components") {
                LabeledContent("Metadata & downloads", value: "yt-dlp")
                LabeledContent("Media processing", value: "FFmpeg")
                LabeledContent("Extractor runtime", value: "Deno")
                Text("Updates never delete your library or downloaded media.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var privacy: some View {
        Form {
            Section("On this Mac") {
                Text("Your library, download history and preferences stay on this Mac. Vidindir has no ads, analytics or account sign-in.")
            }
            Section("Network access") {
                Text("Loading a preview or downloading a file sends the link to the media source. Vidindir checks GitHub for app updates and uses Homebrew to maintain the download tools.")
            }
        }
        .formStyle(.grouped)
    }

    private var about: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 72, height: 72)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Vidindir")
                    .font(.title.weight(.bold))
                Text("Version \(appVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Link("Built by etherman-os", destination: URL(string: "https://github.com/etherman-os")!)
                Text("·").foregroundStyle(.tertiary)
                Link("etherman.org", destination: URL(string: "https://etherman.org")!)
            }
            Text("Open source under the MIT License")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 35)
    }

    private var formatBinding: Binding<DownloadFormat> {
        Binding(
            get: { model.selectedFormat },
            set: { model.selectFormat($0) }
        )
    }

    private var qualityBinding: Binding<DownloadQuality> {
        Binding(
            get: { model.selectedQuality },
            set: { model.selectQuality($0) }
        )
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "Development"
    }
}
