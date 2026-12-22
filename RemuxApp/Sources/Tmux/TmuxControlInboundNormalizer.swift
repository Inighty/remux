import Foundation

/// Normalizes inbound tmux control-mode notifications before they reach
/// GhosttyKit's `ControlClient`.
///
/// Starting with tmux 3.8, closing a window in the attached session emits
/// `%window-close @<id>` instead of the historical `%unlinked-window-close @<id>`
/// that older tmux releases emitted. The pinned GhosttyKit control client
/// ignores `%window-close` and only removes windows on `%unlinked-window-close`,
/// which left closed windows stuck in Remux's topology.
///
/// This streaming normalizer tracks `%begin`/`%end`/`%error` block guards with
/// the same framing rules as GhosttyKit's parser so block payloads are never
/// rewritten, while rewriting valid top-level `%window-close @<id>` lines to
/// `%unlinked-window-close @<id>`.
struct TmuxControlInboundNormalizer: Sendable {
    private struct BlockMeta: Equatable, Sendable {
        let time: UInt64
        let number: UInt64
        let flags: UInt32
    }

    private enum BlockGuardKind {
        case begin
        case end
        case error
    }

    private struct BlockGuard {
        let kind: BlockGuardKind
        let meta: BlockMeta
    }

    private enum LineState {
        case topLevelStart
        case topLevelWindowCloseCandidate
        case topLevelOther
        case inBlock(BlockMeta)
        case broken
    }

    private static let windowClosePrefix: [UInt8] = Array("%window-close @".utf8)
    private static let unlinkedWindowClosePrefix: [UInt8] = Array("%unlinked-window-close @".utf8)
    private static let beginCommand: [UInt8] = Array("%begin".utf8)
    private static let endCommand: [UInt8] = Array("%end".utf8)
    private static let errorCommand: [UInt8] = Array("%error".utf8)
    /// Longest valid `%begin`/`%end`/`%error` guard line (`%error <u64> <u64> <u32>\r` = 60 bytes).
    private static let maxGuardLength = 64
    /// Longest valid `%window-close @<u64>\r` line (15 + 20 + 1 = 36 bytes).
    private static let maxWindowCloseLength = windowClosePrefix.count + 20 + 1

    private var lineState: LineState = .topLevelStart
    private var windowCloseBuffer: [UInt8] = []
    private var guardBuffer: [UInt8] = []

    mutating func reset() {
        lineState = .topLevelStart
        windowCloseBuffer.removeAll(keepingCapacity: false)
        guardBuffer.removeAll(keepingCapacity: false)
    }

    mutating func normalize(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }
        if case .broken = lineState { return data }

        return data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            guard let baseAddress = bytes.baseAddress, !bytes.isEmpty else { return data }

            var output: Data?
            var passthroughStart = 0
            var candidateStartInCurrentChunk: Int?

            if case .topLevelWindowCloseCandidate = lineState {
                var created = Data()
                created.reserveCapacity(bytes.count + windowCloseBuffer.count + 16)
                output = created
            }

            func appendRange(from start: Int, to end: Int) {
                guard end > start else { return }
                output?.append(baseAddress.advanced(by: start), count: end - start)
            }

            for index in 0..<bytes.count {
                let byte = bytes[index]
                switch lineState {
                case .broken:
                    break

                case .topLevelStart:
                    if byte == 0x25 { // '%'
                        if output != nil {
                            appendRange(from: passthroughStart, to: index)
                            passthroughStart = index
                        } else {
                            candidateStartInCurrentChunk = index
                        }
                        windowCloseBuffer.removeAll(keepingCapacity: true)
                        windowCloseBuffer.append(byte)
                        guardBuffer.removeAll(keepingCapacity: true)
                        guardBuffer.append(byte)
                        lineState = .topLevelWindowCloseCandidate
                    } else {
                        lineState = .broken
                    }

                case .topLevelWindowCloseCandidate:
                    if byte == 0x0A { // '\n'
                        if let parsed = Self.parseWindowCloseLine(windowCloseBuffer) {
                            if output == nil {
                                var created = Data()
                                created.reserveCapacity(bytes.count + 16)
                                let prefixEnd = candidateStartInCurrentChunk ?? 0
                                if prefixEnd > 0 {
                                    created.append(baseAddress, count: prefixEnd)
                                }
                                output = created
                            }
                            output?.append(contentsOf: Self.unlinkedWindowClosePrefix)
                            output?.append(contentsOf: parsed.digits)
                            if parsed.hadCR {
                                output?.append(0x0D)
                            }
                            output?.append(0x0A)
                            passthroughStart = index + 1
                        } else if output != nil {
                            output?.append(contentsOf: windowCloseBuffer)
                            output?.append(0x0A)
                            passthroughStart = index + 1
                        }
                        windowCloseBuffer.removeAll(keepingCapacity: true)
                        guardBuffer.removeAll(keepingCapacity: true)
                        candidateStartInCurrentChunk = nil
                        lineState = .topLevelStart
                    } else {
                        windowCloseBuffer.append(byte)
                        if guardBuffer.count <= Self.maxGuardLength {
                            guardBuffer.append(byte)
                        }
                        if !Self.couldBeWindowClosePrefix(windowCloseBuffer) {
                            if output != nil {
                                output?.append(contentsOf: windowCloseBuffer)
                                passthroughStart = index + 1
                            }
                            windowCloseBuffer.removeAll(keepingCapacity: true)
                            candidateStartInCurrentChunk = nil
                            lineState = .topLevelOther
                        }
                    }

                case .topLevelOther:
                    if byte == 0x0A { // '\n'
                        lineState = Self.nextStateAfterTopLevelLine(guardBuffer)
                        guardBuffer.removeAll(keepingCapacity: true)
                    } else if guardBuffer.count <= Self.maxGuardLength {
                        guardBuffer.append(byte)
                    }

                case .inBlock(let activeMeta):
                    if byte == 0x0A { // '\n'
                        if guardBuffer.count <= Self.maxGuardLength,
                           let guardLine = Self.parseBlockGuard(guardBuffer),
                           guardLine.kind != .begin,
                           guardLine.meta == activeMeta
                        {
                            lineState = .topLevelStart
                        }
                        guardBuffer.removeAll(keepingCapacity: true)
                    } else if guardBuffer.count <= Self.maxGuardLength {
                        guardBuffer.append(byte)
                    }
                }

                if case .broken = lineState {
                    break
                }
            }

            if output != nil {
                if case .topLevelWindowCloseCandidate = lineState {
                    // Pending candidate bytes remain in `windowCloseBuffer`.
                } else {
                    appendRange(from: passthroughStart, to: bytes.count)
                }
                return output ?? Data()
            }

            if case .topLevelWindowCloseCandidate = lineState {
                let prefixEnd = candidateStartInCurrentChunk ?? 0
                return prefixEnd > 0 ? Data(bytes: baseAddress, count: prefixEnd) : Data()
            }

            return data
        }
    }

    private static func couldBeWindowClosePrefix(_ bytes: [UInt8]) -> Bool {
        let count = bytes.count
        guard count > 0, count <= maxWindowCloseLength else { return false }
        let prefixCount = windowClosePrefix.count
        if count <= prefixCount {
            return bytes[count - 1] == windowClosePrefix[count - 1]
        }

        let lastByte = bytes[count - 1]
        if count == prefixCount + 1 {
            return isASCIIDigit(lastByte)
        }
        // Once a trailing CR is seen, only LF (handled before this call) is valid.
        if bytes[count - 2] == 0x0D {
            return false
        }
        return isASCIIDigit(lastByte) || lastByte == 0x0D
    }

    private static func parseWindowCloseLine(
        _ bytes: [UInt8]
    ) -> (digits: ArraySlice<UInt8>, hadCR: Bool)? {
        var end = bytes.count
        var hadCR = false
        if end > 0, bytes[end - 1] == 0x0D {
            hadCR = true
            end -= 1
        }
        let prefixCount = windowClosePrefix.count
        guard end > prefixCount else { return nil }
        for index in 0..<prefixCount {
            guard bytes[index] == windowClosePrefix[index] else { return nil }
        }
        let digits = bytes[prefixCount..<end]
        guard parseUnsignedDecimal(digits, as: UInt64.self) != nil else { return nil }
        return (digits, hadCR)
    }

    private static func nextStateAfterTopLevelLine(_ bytes: [UInt8]) -> LineState {
        var end = bytes.count
        if end > 0, bytes[end - 1] == 0x0D {
            end -= 1
        }
        let line = bytes[0..<end]
        let cmdEnd = line.firstIndex(of: 0x20) ?? line.endIndex
        let cmd = line[line.startIndex..<cmdEnd]
        guard cmd.elementsEqual(beginCommand) else {
            return .topLevelStart
        }
        guard bytes.count <= maxGuardLength,
              let guardLine = parseBlockGuard(bytes),
              guardLine.kind == .begin
        else {
            return .broken
        }
        return .inBlock(guardLine.meta)
    }

    private static func parseBlockGuard(_ bytes: [UInt8]) -> BlockGuard? {
        var end = bytes.count
        if end > 0, bytes[end - 1] == 0x0D {
            end -= 1
        }
        let line = bytes[0..<end]

        var cursor = line.startIndex
        func nextField() -> ArraySlice<UInt8>? {
            guard cursor <= line.endIndex else { return nil }
            let start = cursor
            if let space = line[start..<line.endIndex].firstIndex(of: 0x20) {
                cursor = line.index(after: space)
                return line[start..<space]
            }
            cursor = line.endIndex + 1
            return line[start..<line.endIndex]
        }

        guard let cmd = nextField(),
              let timeField = nextField(),
              let numberField = nextField(),
              let flagsField = nextField(),
              nextField() == nil
        else {
            return nil
        }

        let kind: BlockGuardKind
        if cmd.elementsEqual(beginCommand) {
            kind = .begin
        } else if cmd.elementsEqual(endCommand) {
            kind = .end
        } else if cmd.elementsEqual(errorCommand) {
            kind = .error
        } else {
            return nil
        }

        guard let time = parseUnsignedDecimal(timeField, as: UInt64.self),
              let number = parseUnsignedDecimal(numberField, as: UInt64.self),
              let flags = parseUnsignedDecimal(flagsField, as: UInt32.self)
        else {
            return nil
        }

        return BlockGuard(kind: kind, meta: BlockMeta(time: time, number: number, flags: flags))
    }

    private static func parseUnsignedDecimal<T: FixedWidthInteger & UnsignedInteger>(
        _ bytes: ArraySlice<UInt8>,
        as type: T.Type
    ) -> T? {
        guard !bytes.isEmpty else { return nil }
        var value: T = 0
        for byte in bytes {
            guard isASCIIDigit(byte) else { return nil }
            let digit = T(byte - 0x30)
            let (multiplied, overflow1) = value.multipliedReportingOverflow(by: 10)
            guard !overflow1 else { return nil }
            let (added, overflow2) = multiplied.addingReportingOverflow(digit)
            guard !overflow2 else { return nil }
            value = added
        }
        return value
    }

    private static func isASCIIDigit(_ byte: UInt8) -> Bool {
        byte >= 0x30 && byte <= 0x39
    }
}
