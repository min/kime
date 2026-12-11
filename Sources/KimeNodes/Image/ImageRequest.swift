import CoreGraphics
import Foundation
import UIKit

/// How urgently an image is needed.
public enum ImageLoadPriority: Int, Sendable, Hashable, Comparable, CaseIterable {
    case preload = 0
    case imminent
    case visible

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// One image to load, as a network or multiplex image node describes it to an `ImageLoader` and an `ImageCache`.
public struct ImageRequest: Sendable, Hashable, CustomStringConvertible {
    public enum ContentMode: Sendable, Hashable {
        case fill
        case fit
    }

    public var url: URL
    public var targetSize: CGSize?
    public var scale: CGFloat
    public var contentMode: ContentMode
    public var priority: ImageLoadPriority
    public var allowsCaching: Bool
    public var options: ImageRequestOptions

    public init(
        url: URL,
        targetSize: CGSize? = nil,
        scale: CGFloat = 1,
        contentMode: ContentMode = .fill,
        priority: ImageLoadPriority = .imminent,
        allowsCaching: Bool = true,
        options: ImageRequestOptions = ImageRequestOptions()
    ) {
        self.url = url
        self.targetSize = targetSize
        self.scale = scale
        self.contentMode = contentMode
        self.priority = priority
        self.allowsCaching = allowsCaching
        self.options = options
    }

    public var targetPixelSize: CGSize? {
        guard let targetSize, targetSize.width > 0, targetSize.height > 0, scale > 0,
              targetSize.width.isFinite, targetSize.height.isFinite else { return nil }
        return CGSize(
            width: Self.bucket(pixels: targetSize.width * scale),
            height: Self.bucket(pixels: targetSize.height * scale)
        )
    }

    public var cacheKey: ImageCacheKey {
        ImageCacheKey(
            url: url,
            pixelSize: targetPixelSize,
            contentMode: targetPixelSize == nil ? nil : contentMode,
            options: options.cacheKeyComponents
        )
    }

    public func decodingMaxPixelSize(imagePixelSize: CGSize) -> Int? {
        guard let target = targetPixelSize, imagePixelSize.width > 0, imagePixelSize.height > 0 else { return nil }
        let widthScale = target.width / imagePixelSize.width
        let heightScale = target.height / imagePixelSize.height
        let factor = contentMode == .fill ? max(widthScale, heightScale) : min(widthScale, heightScale)
        guard factor < 1 else { return nil }
        return max(1, Int((max(imagePixelSize.width, imagePixelSize.height) * factor - 0.001).rounded(.up)))
    }

    public var description: String {
        var parts = [url.absoluteString]
        if let size = targetPixelSize {
            parts.append("\(Int(size.width))x\(Int(size.height))px \(contentMode)")
        }
        parts.append("\(priority)")
        return "ImageRequest(\(parts.joined(separator: ", ")))"
    }

    /// Rounds a pixel length up to the next 2^(n/4) size bucket (at least 16).
    public static func bucket(pixels: CGFloat) -> CGFloat {
        guard pixels > 16 else { return 16 }
        let step = (log2(Double(pixels)) * 4).rounded(.up)
        return CGFloat(max(pow(2, step / 4).rounded(.up), Double(pixels).rounded(.up)))
    }
}

/// The key an image is cached under.
public struct ImageCacheKey: Sendable, Hashable, CustomStringConvertible {
    public let url: URL
    public let pixelSize: CGSize?
    public let contentMode: ImageRequest.ContentMode?
    public let options: [String]

    public var stringValue: String {
        var key = url.absoluteString
        if let pixelSize, let contentMode {
            key += "#\(Int(pixelSize.width))x\(Int(pixelSize.height))-\(contentMode)"
        }
        for option in options {
            key += ";\(option)"
        }
        return key
    }

    public var description: String {
        stringValue
    }

    public var original: ImageCacheKey {
        ImageCacheKey(url: url, pixelSize: nil, contentMode: nil, options: options)
    }
}

// MARK: - Options

/// A key for a value in `ImageRequestOptions`.
public protocol ImageRequestOption {
    associatedtype Value: Hashable & Sendable
    static var affectsCacheKey: Bool { get }
}

public extension ImageRequestOption {
    static var affectsCacheKey: Bool {
        true
    }
}

/// Typed values an app attaches to an `ImageRequest` for its loader.
public struct ImageRequestOptions: Sendable, Hashable {
    private struct Entry: Sendable, Hashable {
        let name: String
        let value: any Hashable & Sendable
        let affectsCacheKey: Bool

        static func == (lhs: Entry, rhs: Entry) -> Bool {
            lhs.name == rhs.name && lhs.affectsCacheKey == rhs.affectsCacheKey
                && AnyHashable(lhs.value) == AnyHashable(rhs.value)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(name)
            hasher.combine(AnyHashable(value))
        }
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    public subscript<Key: ImageRequestOption>(_ key: Key.Type) -> Key.Value? {
        get { entries[String(reflecting: key)]?.value as? Key.Value }
        set {
            let name = String(reflecting: key)
            entries[name] = newValue.map { Entry(name: name, value: $0, affectsCacheKey: Key.affectsCacheKey) }
        }
    }

    public var isEmpty: Bool {
        entries.isEmpty
    }

    var cacheKeyComponents: [String] {
        entries.values
            .filter(\.affectsCacheKey)
            .map { "\($0.name)=\(String(describing: $0.value))" }
            .sorted()
    }
}
