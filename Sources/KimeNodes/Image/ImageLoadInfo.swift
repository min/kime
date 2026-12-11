import Foundation

/// Details about a loaded image passed to `AsyncImageNode.onLoad` and `AsyncImageNode.onAnimatedImageLoad`.
public struct ImageLoadInfo: Sendable {
    /// Where the image came from.
    public let source: ImageSource
    /// The request that was loaded.
    public let request: ImageRequest
    /// Whether the image was found by the synchronous memory lookup during a synchronous display.
    public let isSynchronousCacheHit: Bool
    /// The number of attempts the load took (more than 1 after retries).
    public let attempts: Int
    /// The size of the encoded data, when the loader knows it.
    public let dataSize: Int?
    /// How long the load took, when the loader knows it.
    public let duration: Duration?
    /// The loader's `userInfo`.
    public let userInfo: (any Sendable)?

    /// The URL that was loaded.
    public var url: URL {
        request.url
    }

    public init(
        source: ImageSource,
        request: ImageRequest,
        isSynchronousCacheHit: Bool = false,
        attempts: Int = 1,
        dataSize: Int? = nil,
        duration: Duration? = nil,
        userInfo: (any Sendable)? = nil
    ) {
        self.source = source
        self.request = request
        self.isSynchronousCacheHit = isSynchronousCacheHit
        self.attempts = attempts
        self.dataSize = dataSize
        self.duration = duration
        self.userInfo = userInfo
    }

    init(response: ImageResponse, request: ImageRequest, isSynchronousCacheHit: Bool = false, attempts: Int = 1) {
        self.init(
            source: response.source,
            request: request,
            isSynchronousCacheHit: isSynchronousCacheHit,
            attempts: attempts,
            dataSize: response.dataSize,
            duration: response.duration,
            userInfo: response.userInfo
        )
    }
}
