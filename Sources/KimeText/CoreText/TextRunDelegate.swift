import CoreText
import Foundation
import KimeCore
import Synchronization

/// Fixed glyph metrics for a run, used to reserve space for attachments.
///
/// Example: `TextRunDelegate(ascent: 20, descent: 4, width: 20).makeCTRunDelegate()`, then set the
/// result as `kCTRunDelegateAttributeName` on the attachment token.
public struct TextRunDelegate: Sendable, Hashable {
    /// The typographic ascent of glyphs in the run.
    public var ascent: CGFloat
    /// The typographic descent of glyphs in the run.
    public var descent: CGFloat
    /// The typographic width of glyphs in the run.
    public var width: CGFloat

    public init(ascent: CGFloat = 0, descent: CGFloat = 0, width: CGFloat = 0) {
        self.ascent = ascent
        self.descent = descent
        self.width = width
    }

    /// Creates a `CTRunDelegate` reporting these metrics. The delegate retains a copy of `self`,
    /// which `TextRunDelegate(_:)` recovers.
    public func makeCTRunDelegate() -> CTRunDelegate? {
        let refCon = Unmanaged.passRetained(RunDelegateBox(self)).toOpaque()
        RunDelegateBox.register(refCon)
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateCurrentVersion,
            dealloc: { refCon in
                RunDelegateBox.unregister(refCon)
                Unmanaged<RunDelegateBox>.fromOpaque(refCon).release()
            },
            getAscent: { refCon in Unmanaged<RunDelegateBox>.fromOpaque(refCon).takeUnretainedValue().metrics.ascent },
            getDescent: { refCon in
                Unmanaged<RunDelegateBox>.fromOpaque(refCon).takeUnretainedValue().metrics.descent
            },
            getWidth: { refCon in Unmanaged<RunDelegateBox>.fromOpaque(refCon).takeUnretainedValue().metrics.width }
        )
        guard let delegate = CTRunDelegateCreate(&callbacks, refCon) else {
            RunDelegateBox.unregister(refCon)
            Unmanaged<RunDelegateBox>.fromOpaque(refCon).release()
            return nil
        }
        return delegate
    }

    /// Recovers the metrics from a delegate created by `makeCTRunDelegate()`; `nil` for foreign delegates.
    public init?(runDelegate: CTRunDelegate) {
        let refCon = CTRunDelegateGetRefCon(runDelegate)
        guard let metrics = RunDelegateBox.metrics(at: refCon) else { return nil }
        self = metrics
    }
}

/// The `refCon` of delegates made by `makeCTRunDelegate()`. Live refCons are registered so that a
/// foreign delegate's refCon is never reinterpreted as a box.
private final class RunDelegateBox: Sendable {
    let metrics: TextRunDelegate

    init(_ metrics: TextRunDelegate) {
        self.metrics = metrics
    }

    private static let live = Mutex<Set<UInt>>([])

    static func register(_ refCon: UnsafeMutableRawPointer) {
        _ = live.withLock { $0.insert(UInt(bitPattern: refCon)) }
    }

    static func unregister(_ refCon: UnsafeMutableRawPointer) {
        _ = live.withLock { $0.remove(UInt(bitPattern: refCon)) }
    }

    /// The metrics of a registered box. The lock is held while reading, so the box cannot be
    /// released (dealloc unregisters first) in between.
    static func metrics(at refCon: UnsafeMutableRawPointer) -> TextRunDelegate? {
        live.withLock { live in
            guard live.contains(UInt(bitPattern: refCon)) else { return nil }
            return Unmanaged<RunDelegateBox>.fromOpaque(refCon).takeUnretainedValue().metrics
        }
    }
}
