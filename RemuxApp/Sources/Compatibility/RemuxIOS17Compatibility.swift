import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// iOS 17-compatible replacement for `Synchronization.Mutex` (which requires iOS 18.0+).
final class RemuxMutex<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ initialValue: Value) {
        value = initialValue
    }

    @discardableResult
    func withLock<Result, E: Error>(_ body: (inout Value) throws(E) -> Result) throws(E) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}

enum RemuxAtomicOrdering: Sendable {
    case relaxed
}

/// iOS 17-compatible replacement for `Synchronization.Atomic<Bool>` (which requires iOS 18.0+).
final class RemuxAtomicBool: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ initialValue: Bool) {
        value = initialValue
    }

    func load(ordering _: RemuxAtomicOrdering) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func store(_ newValue: Bool, ordering _: RemuxAtomicOrdering) {
        lock.lock()
        defer { lock.unlock() }
        value = newValue
    }
}

extension String {
    /// Strict UTF-8 validation helper compatible with iOS 17 (`String(validating:as:)` requires iOS 18.0+).
    static func remuxValidatingUTF8<C: Collection>(_ bytes: C) -> String? where C.Element == UInt8 {
        if #available(iOS 18.0, *) {
            return String(validating: bytes, as: UTF8.self)
        } else {
            return String(bytes: bytes, encoding: .utf8)
        }
    }
}

/// Centralized iOS 17 compatibility View modifiers kept outside upstream source files
/// to minimize merge conflicts when syncing upstream changes.
extension View {
    @MainActor @ViewBuilder
    func navigationContainerClearBackground() -> some View {
        if #available(iOS 18.0, *) {
            containerBackground(.clear, for: .navigation)
        } else {
            self
        }
    }

    @MainActor @ViewBuilder
    func avoidHidingContentSearchToolbarBehavior() -> some View {
        if #available(iOS 17.1, *) {
            searchPresentationToolbarBehavior(.avoidHidingContent)
        } else {
            self
        }
    }

    @MainActor @ViewBuilder
    func defaultScrollAnchorCenter() -> some View {
        if #available(iOS 18.0, *) {
            defaultScrollAnchor(.center, for: .alignment)
        } else {
            defaultScrollAnchor(.center)
        }
    }

    @MainActor @ViewBuilder
    func toolbarKeysScrollInsetReveal(action: @escaping @MainActor () -> Void) -> some View {
        if #available(iOS 18.0, *) {
            onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.bottom } action: { _, _ in
                action()
            }
        } else {
            self
        }
    }

    @MainActor @ViewBuilder
    func toolbarKeysMeasureContentHeightIfNeeded(action: @escaping @MainActor (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self
        } else {
            onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                action(height)
            }
        }
    }

    @MainActor @ViewBuilder
    func toolbarKeysFittedHeightChange(
        onScrollHeight: @escaping @MainActor (CGFloat) -> Void,
        onTopInset: @escaping @MainActor (CGFloat) -> Void
    ) -> some View {
        if #available(iOS 18.0, *) {
            onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height + $0.contentInsets.top } action: { _, height in
                onScrollHeight(height)
            }
        } else {
            onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { inset in
                onTopInset(inset)
            }
        }
    }

    @MainActor @ViewBuilder
    func ghosttyKeyPressPressGesture(
        isEnabled: Bool,
        onLongPress: (() -> Void)?,
        isPressed: Binding<Bool>,
        didHold: Binding<Bool>
    ) -> some View {
        if #available(iOS 18.0, *) {
            gesture(
                GhosttyKeyPressGesture(maximumDistance: 18) { pressing in
                    guard isEnabled else {
                        isPressed.wrappedValue = false
                        return
                    }
                    if pressing {
                        didHold.wrappedValue = false
                        if onLongPress == nil {
                            Haptic.keyboardPress()
                        } else {
                            Haptic.prepareKeyHold()
                        }
                    }
                    isPressed.wrappedValue = pressing
                }
            )
        } else {
            simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard isEnabled else {
                            isPressed.wrappedValue = false
                            return
                        }
                        if !isPressed.wrappedValue {
                            didHold.wrappedValue = false
                            if onLongPress == nil {
                                Haptic.keyboardPress()
                            } else {
                                Haptic.prepareKeyHold()
                            }
                            isPressed.wrappedValue = true
                        }
                    }
                    .onEnded { _ in
                        isPressed.wrappedValue = false
                    }
            )
        }
    }

    /// UIKit-backed replacement for SwiftUI's `.fileImporter` in views with stacked
    /// presentations where `.fileImporter` can stall on dismissal after picking a file.
    @MainActor @ViewBuilder
    func remuxFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        onCompletion: @escaping @MainActor (Result<[URL], Error>) -> Void
    ) -> some View {
        modifier(
            RemuxFileImporterModifier(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: allowsMultipleSelection,
                onCompletion: onCompletion
            )
        )
    }
}

private struct RemuxFileImporterModifier: ViewModifier {
    @Binding var isPresented: Bool
    let allowedContentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onCompletion: @MainActor (Result<[URL], Error>) -> Void

    func body(content: Content) -> some View {
        content.background {
            RemuxDocumentPickerHost(
                isPresented: $isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: allowsMultipleSelection,
                onCompletion: onCompletion
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct RemuxDocumentPickerHost: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let allowedContentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onCompletion: @MainActor (Result<[URL], Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> RemuxDocumentPickerAnchorViewController {
        let controller = RemuxDocumentPickerAnchorViewController()
        let coordinator = context.coordinator
        controller.onWindowReady = { [weak coordinator, weak controller] in
            guard let coordinator, let controller else { return }
            coordinator.presentIfNeeded(from: controller)
        }
        return controller
    }

    func updateUIViewController(
        _ uiViewController: RemuxDocumentPickerAnchorViewController,
        context: Context
    ) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if isPresented {
            coordinator.presentIfNeeded(from: uiViewController)
        } else {
            coordinator.dismissPresentedPicker(animated: true)
        }
    }

    static func dismantleUIViewController(
        _ uiViewController: RemuxDocumentPickerAnchorViewController,
        coordinator: Coordinator
    ) {
        uiViewController.onWindowReady = nil
        coordinator.dismissPresentedPicker(animated: false)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        var parent: RemuxDocumentPickerHost
        private weak var presentedPicker: UIDocumentPickerViewController?
        private var hasDeliveredResult = false
        private var retryTask: Task<Void, Never>?
        private var retryCount = 0
        private static let maxRetries = 12

        init(parent: RemuxDocumentPickerHost) {
            self.parent = parent
        }

        func presentIfNeeded(from host: RemuxDocumentPickerAnchorViewController) {
            guard parent.isPresented, presentedPicker == nil else { return }
            guard let presenter = topMostPresenter(startingFrom: host) else {
                scheduleRetryIfNeeded(from: host)
                return
            }
            guard !presenter.isBeingDismissed,
                  !presenter.isBeingPresented,
                  presenter.presentedViewController == nil else {
                scheduleRetryIfNeeded(from: host)
                return
            }

            cancelScheduledRetry()
            retryCount = 0
            hasDeliveredResult = false

            let contentTypes = parent.allowedContentTypes.isEmpty
                ? [UTType.item]
                : parent.allowedContentTypes
            let picker = UIDocumentPickerViewController(
                forOpeningContentTypes: contentTypes,
                asCopy: true
            )
            picker.allowsMultipleSelection = parent.allowsMultipleSelection
            picker.shouldShowFileExtensions = true
            picker.delegate = self
            picker.presentationController?.delegate = self

            presentedPicker = picker
            presenter.present(picker, animated: true)
        }

        func dismissPresentedPicker(animated: Bool) {
            cancelScheduledRetry()
            retryCount = 0
            guard let picker = presentedPicker else { return }
            presentedPicker = nil
            guard !picker.isBeingDismissed, picker.presentingViewController != nil else { return }
            picker.dismiss(animated: animated)
        }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            finish(controller, result: .success(urls))
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish(controller, result: .failure(CocoaError(.userCancelled)))
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            guard let picker = presentationController.presentedViewController as? UIDocumentPickerViewController else {
                return
            }
            finish(picker, result: .failure(CocoaError(.userCancelled)))
        }

        private func finish(
            _ controller: UIDocumentPickerViewController,
            result: Result<[URL], Error>
        ) {
            guard !hasDeliveredResult else { return }
            hasDeliveredResult = true
            cancelScheduledRetry()
            retryCount = 0
            presentedPicker = nil

            let onCompletion = parent.onCompletion
            if parent.isPresented {
                parent.isPresented = false
            }

            if controller.isBeingDismissed {
                onCompletion(result)
            } else if controller.presentingViewController != nil {
                controller.dismiss(animated: true) {
                    onCompletion(result)
                }
            } else {
                onCompletion(result)
            }
        }

        private func topMostPresenter(
            startingFrom controller: UIViewController
        ) -> UIViewController? {
            guard let window = controller.viewIfLoaded?.window else { return nil }
            var current = window.rootViewController ?? controller
            while let presented = current.presentedViewController, !presented.isBeingDismissed {
                current = presented
            }
            return current
        }

        private func scheduleRetryIfNeeded(from host: RemuxDocumentPickerAnchorViewController) {
            guard retryTask == nil else { return }
            guard retryCount < Self.maxRetries else {
                retryCount = 0
                if parent.isPresented {
                    parent.isPresented = false
                }
                return
            }
            retryCount += 1
            retryTask = Task { @MainActor [weak self, weak host] in
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                self.retryTask = nil
                guard let host, self.parent.isPresented else { return }
                self.presentIfNeeded(from: host)
            }
        }

        private func cancelScheduledRetry() {
            retryTask?.cancel()
            retryTask = nil
        }
    }
}

private final class RemuxDocumentPickerAnchorViewController: UIViewController {
    var onWindowReady: (() -> Void)?

    override func loadView() {
        let emptyView = UIView()
        emptyView.backgroundColor = .clear
        emptyView.isUserInteractionEnabled = false
        view = emptyView
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onWindowReady?()
    }
}
