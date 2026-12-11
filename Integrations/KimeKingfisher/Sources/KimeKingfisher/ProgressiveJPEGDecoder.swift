import Foundation
import ImageIO
import Synchronization
import UIKit

// Previews of a progressive JPEG while it downloads, decoded with an incremental Image I/O source.
// Kingfisher renders progressive JPEGs itself only for its view extensions (the setter it needs is
// internal to `KingfisherManager`), so the loader decodes previews from the shared session task's
// accumulated data. Baseline JPEGs and other formats produce no previews (upstream PINRemoteImage
// rendered progressive JPEGs only, too).

/// Decodes previews of one download's data. Thread-safe; meant to be fed from the session's
/// delegate queue.
final class ProgressiveJPEGDecoder: Sendable {
    /// The shortest time between two previews.
    static let minimumInterval: Duration = .milliseconds(100)

    private struct State {
        /// nil until the header shows whether the image is a progressive JPEG.
        var isProgressive: Bool?
        var source: CGImageSource?
        var lastPreview: ContinuousClock.Instant?
        var lastLength = 0
    }

    private let state = Mutex(State())

    /// A preview of the image in `data` (everything received so far), or nil if it is not a progressive
    /// JPEG, nothing new can be shown yet, or the last preview was too recent.
    func preview(for data: Data) -> UIImage? {
        let now = ContinuousClock.now
        let image = state.withLock { state -> CGImage? in
            if state.isProgressive == nil {
                state.isProgressive = Self.isProgressiveJPEG(data)
            }
            guard state.isProgressive == true, data.count > state.lastLength else { return nil }
            if let last = state.lastPreview, now - last < Self.minimumInterval {
                return nil
            }
            let source = state.source ?? CGImageSourceCreateIncremental(nil)
            state.source = source
            CGImageSourceUpdateData(source, data as CFData, false)
            guard let image = CGImageSourceCreateImageAtIndex(
                source,
                0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            ) else {
                return nil
            }
            state.lastPreview = now
            state.lastLength = data.count
            return image
        }
        return image.map { UIImage(cgImage: $0) }
    }

    /// Whether `data` starts a progressive JPEG (a SOF2 frame header before the first scan); nil while
    /// the header is incomplete.
    static func isProgressiveJPEG(_ data: Data) -> Bool? {
        let bytes = [UInt8](data.prefix(64 * 1024))
        guard bytes.count >= 4 else { return nil }
        guard bytes[0] == 0xFF, bytes[1] == 0xD8 else { return false }
        var index = 2
        while index + 4 <= bytes.count {
            guard bytes[index] == 0xFF else { return false }
            let marker = bytes[index + 1]
            switch marker {
            case 0xC2:
                return true
            case 0xC0, 0xC1, 0xC3, 0xDA:
                // A baseline / extended / lossless frame, or the first scan with no SOF2 before it.
                return false
            case 0xFF:
                // Fill byte.
                index += 1
                continue
            case 0x01, 0xD0...0xD7:
                // Markers without a length.
                index += 2
                continue
            default:
                let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
                index += 2 + length
            }
        }
        return bytes.count < data.count || bytes.count < 64 * 1024 ? nil : false
    }
}
