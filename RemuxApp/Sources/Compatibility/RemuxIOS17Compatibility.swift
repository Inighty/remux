import Foundation
import SwiftUI
import UIKit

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
}
