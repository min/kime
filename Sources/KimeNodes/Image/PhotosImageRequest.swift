import Foundation
import KimeCore
import Photos

/// Everything needed to request an image from the Photos framework, encodable as a `ph://` URL.
public struct PhotosImageRequest: Sendable, Hashable {
    public static let urlScheme = "ph"

    public struct Options: Sendable, Hashable {
        public var version: PHImageRequestOptionsVersion = .current
        public var deliveryMode: PHImageRequestOptionsDeliveryMode = .opportunistic
        public var resizeMode: PHImageRequestOptionsResizeMode = .fast
        public var normalizedCropRect: CGRect = .zero
        public var isNetworkAccessAllowed = false

        public init() {}

        public func makePHImageRequestOptions() -> PHImageRequestOptions {
            let options = PHImageRequestOptions()
            options.version = version
            options.deliveryMode = deliveryMode
            options.resizeMode = resizeMode
            options.normalizedCropRect = normalizedCropRect
            options.isNetworkAccessAllowed = isNetworkAccessAllowed
            return options
        }
    }

    public let assetIdentifier: String
    public var targetSize: CGSize = PHImageManagerMaximumSize
    public var contentMode: PHImageContentMode = .default
    public var options = Options()

    public init(assetIdentifier: String) {
        self.assetIdentifier = assetIdentifier
    }

    public init?(url: URL) {
        guard url.scheme == Self.urlScheme else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        self.init(assetIdentifier: url.host ?? "")

        var cropRect = CGRect.zero
        var targetSize = PHImageManagerMaximumSize
        for item in components?.queryItems ?? [] {
            let value = (item.value ?? "") as NSString
            switch item.name {
            case QueryKey.allowNetworkAccess: options.isNetworkAccessAllowed = value.boolValue
            case QueryKey.width: targetSize.width = value.doubleValue
            case QueryKey.height: targetSize.height = value.doubleValue
            case QueryKey.contentMode: contentMode = PHImageContentMode(rawValue: value.integerValue) ?? .default
            case QueryKey.version: options
                .version = PHImageRequestOptionsVersion(rawValue: value.integerValue) ?? .current
            case QueryKey.cropOriginX: cropRect.origin.x = value.doubleValue
            case QueryKey.cropOriginY: cropRect.origin.y = value.doubleValue
            case QueryKey.cropWidth: cropRect.size.width = value.doubleValue
            case QueryKey.cropHeight: cropRect.size.height = value.doubleValue
            case QueryKey.resizeMode:
                options.resizeMode = PHImageRequestOptionsResizeMode(rawValue: value.integerValue) ?? .fast
            case QueryKey.deliveryMode:
                options.deliveryMode = PHImageRequestOptionsDeliveryMode(rawValue: value.integerValue) ?? .opportunistic
            default: break
            }
        }
        self.targetSize = targetSize
        options.normalizedCropRect = cropRect
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.urlScheme
        components.host = assetIdentifier
        var queryItems = [
            URLQueryItem(name: QueryKey.width, value: Self.string(targetSize.width)),
            URLQueryItem(name: QueryKey.height, value: Self.string(targetSize.height)),
            URLQueryItem(name: QueryKey.version, value: String(options.version.rawValue)),
            URLQueryItem(name: QueryKey.contentMode, value: String(contentMode.rawValue)),
            URLQueryItem(name: QueryKey.allowNetworkAccess, value: options.isNetworkAccessAllowed ? "1" : "0"),
            URLQueryItem(name: QueryKey.resizeMode, value: String(options.resizeMode.rawValue)),
            URLQueryItem(name: QueryKey.deliveryMode, value: String(options.deliveryMode.rawValue)),
        ]
        let cropRect = options.normalizedCropRect
        if !cropRect.isEmpty {
            queryItems += [
                URLQueryItem(name: QueryKey.cropOriginX, value: Self.string(cropRect.origin.x)),
                URLQueryItem(name: QueryKey.cropOriginY, value: Self.string(cropRect.origin.y)),
                URLQueryItem(name: QueryKey.cropWidth, value: Self.string(cropRect.size.width)),
                URLQueryItem(name: QueryKey.cropHeight, value: Self.string(cropRect.size.height)),
            ]
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            preconditionFailure("PhotosImageRequest: cannot encode asset identifier \(assetIdentifier) as a URL host")
        }
        return url
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.assetIdentifier == rhs.assetIdentifier && lhs.contentMode == rhs.contentMode
            && lhs.targetSize == rhs.targetSize && lhs.options.normalizedCropRect == rhs.options.normalizedCropRect
            && lhs.options.resizeMode == rhs.options.resizeMode && lhs.options.version == rhs.options.version
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(assetIdentifier)
        hasher.combine(contentMode)
        hasher.combine(targetSize.width)
        hasher.combine(targetSize.height)
        hasher.combine(options.resizeMode)
        hasher.combine(options.version)
    }

    private enum QueryKey {
        static let width = "width"
        static let height = "height"
        static let contentMode = "contentmode"
        static let resizeMode = "resizemode"
        static let deliveryMode = "deliverymode"
        static let version = "version"
        static let allowNetworkAccess = "network"
        static let cropOriginX = "crop_x"
        static let cropOriginY = "crop_y"
        static let cropWidth = "crop_w"
        static let cropHeight = "crop_h"
    }

    private static func string(_ value: CGFloat) -> String {
        NSNumber(value: Double(value)).stringValue
    }
}

public extension URL {
    static func photosAsset(
        localIdentifier: String,
        targetSize: CGSize,
        contentMode: PHImageContentMode,
        options: PhotosImageRequest.Options
    ) -> URL {
        var request = PhotosImageRequest(assetIdentifier: localIdentifier)
        request.targetSize = targetSize
        request.contentMode = contentMode
        request.options = options
        return request.url
    }
}
