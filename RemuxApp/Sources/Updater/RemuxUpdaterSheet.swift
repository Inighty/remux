import SwiftUI

/// Sheet presenting update status, TrollStore one-tap hand-off, and IPA download fallback.
struct RemuxUpdaterSheet: View {
    @ObservedObject private var updater = RemuxUpdater.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            switch updater.phase {
            case .checking:
                ProgressView()
                    .controlSize(.large)
                Text("Checking for updates…")
                    .foregroundStyle(.secondary)

            case .upToDate:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
                VStack(spacing: 4) {
                    Text("You're up to date")
                        .font(.headline)
                    Text("Current version: \(RemuxReleaseChecker.currentDisplayVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                doneButton

            case .available(let release):
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.accentColor)
                VStack(spacing: 4) {
                    Text("Update Available: \(release.displayVersion)")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text("Current version: \(RemuxReleaseChecker.currentDisplayVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !release.changelog.isEmpty {
                    changelogCard(release.changelog)
                } else {
                    Text("TrollStore installs directly in one tap. Otherwise download the IPA to re-sign with AltStore, SideStore, or ESign.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                primaryButton("Install via TrollStore") {
                    updater.installViaTrollStore(release)
                }
                Button("Download IPA for Sideloading") {
                    updater.download(release)
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)
                laterButton

            case .downloading(let progress):
                RemuxUpdateProgressRing(progress: progress)
                Text("Downloading \(Int(progress * 100))%")
                    .font(.headline)
                    .monospacedDigit()
                Button("Cancel", role: .cancel) {
                    updater.cancelDownload()
                }
                .buttonStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            case .readyToInstall(let url):
                Image(systemName: "square.and.arrow.down.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("Download Complete")
                    .font(.headline)
                Text("Saved to Files ▸ On My iPhone ▸ Remux. Share it to your signing app or open it in Files.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                primaryButton("Share IPA to Signer") {
                    updater.share(url)
                }
                doneButton

            case .handedOff(let release):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
                VStack(spacing: 4) {
                    Text("Sent to TrollStore")
                        .font(.headline)
                    Text("Finish installation in TrollStore. If TrollStore reports -1005, download the IPA here and share it to TrollStore.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button("Download IPA & Share to TrollStore") {
                    updater.download(release)
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)
                doneButton

            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Open Releases Page") {
                    UIApplication.shared.open(RemuxReleaseChecker.releasesPageURL)
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)
                doneButton

            case .idle:
                EmptyView()
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .presentationDetents(sheetDetents)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("updater.sheet")
    }

    private var sheetDetents: Set<PresentationDetent> {
        if case .available(let release) = updater.phase, !release.changelog.isEmpty {
            return [.height(500), .large]
        }
        return [.height(360)]
    }

    private func changelogCard(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What's New")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 6) {
                            Text("•")
                                .foregroundStyle(.secondary)
                            Text(line)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 150)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var laterButton: some View {
        Button("Later") {
            updater.showSheet = false
            dismiss()
        }
        .buttonStyle(.plain)
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var doneButton: some View {
        Button("Done") {
            updater.showSheet = false
            dismiss()
        }
        .buttonStyle(.bordered)
    }
}

private struct RemuxUpdateProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(.primary.opacity(0.12), lineWidth: 8)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    Color.accentColor,
                    style: StrokeStyle(lineWidth: 8, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.2), value: progress)
            Text("\(Int(progress * 100))")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 96, height: 96)
    }
}

/// Self-contained Settings section wired via a single line in `TerminalSettingsView`.
struct RemuxUpdateSettingsSection: View {
    @AppStorage(RemuxUpdater.autoCheckUpdatesKey) private var autoCheckUpdates = true
    @AppStorage(RemuxUpdater.downloadMirrorPrefixKey) private var downloadMirrorPrefix = ""
    @ObservedObject private var updater = RemuxUpdater.shared

    var body: some View {
        if RemuxDistributionChannel.current.allowsSelfUpdate {
            Section {
                Toggle("Check for updates on launch", isOn: $autoCheckUpdates)
                    .tint(.accentColor)
                    .accessibilityIdentifier("settings.updates.auto-check")

                TextField("Download mirror URL (optional)", text: $downloadMirrorPrefix)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("settings.updates.mirror")

                Button {
                    updater.check(interactive: true)
                } label: {
                    Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier("settings.updates.check")
            } header: {
                Text("Updates")
            } footer: {
                Text(
                    "Version \(RemuxReleaseChecker.currentDisplayVersion). "
                        + "TrollStore supports one-tap in-app updates; other sideload tools can re-sign the downloaded IPA. "
                        + "If GitHub downloads fail with -1005, set a GitHub proxy prefix or use Download IPA and share to TrollStore."
                )
            }
            .remuxAppListRowSurface()
        }
    }
}

private struct RemuxSideloadUpdaterModifier: ViewModifier {
    @ObservedObject private var updater = RemuxUpdater.shared

    func body(content: Content) -> some View {
        content
            .task {
                updater.autoCheckOnLaunchIfNeeded()
            }
            .sheet(isPresented: $updater.showSheet) {
                RemuxUpdaterSheet()
            }
    }
}

extension View {
    /// Attaches launch update checks and the updater sheet from the app entry point.
    func remuxSideloadUpdater() -> some View {
        modifier(RemuxSideloadUpdaterModifier())
    }
}
