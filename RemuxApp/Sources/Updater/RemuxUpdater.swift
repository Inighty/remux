import Foundation
import SwiftUI
import UIKit

/// In-app sideload updater modeled after missuo/kumone's IOSUpdater:
/// checks GitHub Releases, hands off the IPA URL to TrollStore via
/// `apple-magnifier://install?url=`, or downloads the IPA into Documents and
/// opens the system share sheet for AltStore/SideStore/ESign/Sideloadly.
@MainActor
final class RemuxUpdater: NSObject, ObservableObject {
    static let shared = RemuxUpdater()
    static let autoCheckUpdatesKey = "remux.autoCheckUpdates"

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(RemuxReleaseChecker.Release)
        case downloading(Double)
        case readyToInstall(URL)
        case handedOff
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published var showSheet = false

    private var hasCheckedOnLaunch = false
    private var checkTask: Task<Void, Never>?
    private var activeSession: URLSession?
    private var activeDownloadTask: URLSessionDownloadTask?

    private override init() {
        super.init()
    }

    func autoCheckOnLaunchIfNeeded() {
        guard !hasCheckedOnLaunch else { return }
        hasCheckedOnLaunch = true

        guard RemuxDistributionChannel.current.allowsSelfUpdate else { return }
        guard !Self.isRunningUnderTests else { return }
        #if DEBUG
        return
        #else
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: Self.autoCheckUpdatesKey) as? Bool ?? true
        guard enabled else { return }
        check(interactive: false)
        #endif
    }

    func check(interactive: Bool) {
        checkTask?.cancel()
        phase = .checking
        if interactive {
            showSheet = true
        }

        checkTask = Task { [weak self] in
            guard let self else { return }
            do {
                let latest = try await RemuxReleaseChecker.latest()
                guard !Task.isCancelled else { return }
                if RemuxReleaseChecker.isNewer(latest) {
                    phase = .available(latest)
                    showSheet = true
                } else {
                    phase = .upToDate
                    if !interactive {
                        showSheet = false
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Hands the remote IPA URL straight to TrollStore without fragile `canOpenURL` probing.
    func installViaTrollStore(_ release: RemuxReleaseChecker.Release) {
        guard let ipaURL = release.ipaURL else {
            openReleasePage(release)
            return
        }

        let encoded = ipaURL.absoluteString
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ipaURL.absoluteString
        guard let url = URL(string: "apple-magnifier://install?url=\(encoded)") else {
            phase = .failed("Could not construct TrollStore install link.")
            return
        }

        UIApplication.shared.open(url) { [weak self] success in
            Task { @MainActor in
                self?.phase = success
                    ? .handedOff
                    : .failed("Could not open TrollStore. Use Download IPA to sideload manually.")
            }
        }
    }

    /// Downloads the IPA into Documents and presents the system share sheet.
    func download(_ release: RemuxReleaseChecker.Release) {
        guard let ipaURL = release.ipaURL else {
            openReleasePage(release)
            return
        }

        cancelDownload()
        let filename = Self.sanitizedFilename(for: release.tagName)
        let destinationURL = Self.documentsDirectoryURL().appendingPathComponent(filename)
        phase = .downloading(0)

        Task { [weak self] in
            guard let self else { return }
            do {
                let localURL = try await downloadIPA(from: ipaURL, to: destinationURL)
                phase = .readyToInstall(localURL)
                share(localURL)
            } catch is CancellationError {
                phase = .available(release)
            } catch let urlError as URLError where urlError.code == .cancelled {
                phase = .available(release)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancelDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        activeSession?.invalidateAndCancel()
        activeSession = nil
    }

    func openReleasePage(_ release: RemuxReleaseChecker.Release) {
        UIApplication.shared.open(release.url)
    }

    func share(_ url: URL) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene.windows.first?.rootViewController
        else {
            return
        }

        var presenter = root
        while let next = presenter.presentedViewController {
            presenter = next
        }

        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 0,
                height: 0
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(activity, animated: true)
    }

    private func downloadIPA(from url: URL, to destinationURL: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let delegate = DownloadDelegate(
                destinationURL: destinationURL,
                onProgress: { [weak self] fraction in
                    guard let self else { return }
                    if case .downloading = self.phase {
                        self.phase = .downloading(fraction)
                    }
                },
                onComplete: { [weak self] result in
                    guard let self else { return }
                    self.activeDownloadTask = nil
                    self.activeSession = nil
                    continuation.resume(with: result)
                }
            )
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            let task = session.downloadTask(with: url)
            self.activeSession = session
            self.activeDownloadTask = task
            task.resume()
        }
    }

    private static var isRunningUnderTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["REMUX_UI_TESTING"] == "1" || env["XCTestConfigurationFilePath"] != nil
    }

    private static func documentsDirectoryURL() -> URL {
        (try? FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? FileManager.default.temporaryDirectory
    }

    private static func sanitizedFilename(for tagName: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let cleaned = tagName.unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
        return "Remux-\(String(cleaned)).ipa"
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let onProgress: @MainActor @Sendable (Double) -> Void
    private let onComplete: @MainActor @Sendable (Result<URL, Error>) -> Void
    private let lock = NSLock()
    private var deliveredCompletion = false

    init(
        destinationURL: URL,
        onProgress: @escaping @MainActor @Sendable (Double) -> Void,
        onComplete: @escaping @MainActor @Sendable (Result<URL, Error>) -> Void
    ) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        self.onComplete = onComplete
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        Task { @MainActor [onProgress] in
            onProgress(fraction)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        do {
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: location, to: destinationURL)
            finish(session: session, result: .success(destinationURL))
        } catch {
            finish(session: session, result: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else {
            session.finishTasksAndInvalidate()
            return
        }
        finish(session: session, result: .failure(error))
    }

    private func finish(session: URLSession, result: Result<URL, Error>) {
        lock.lock()
        let shouldDeliver = !deliveredCompletion
        deliveredCompletion = true
        lock.unlock()

        session.finishTasksAndInvalidate()
        guard shouldDeliver else { return }
        Task { @MainActor [onComplete] in
            onComplete(result)
        }
    }
}
