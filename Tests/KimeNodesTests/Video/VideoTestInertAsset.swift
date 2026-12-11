import AVFoundation
import Foundation

// Group: V (video and map). An asset whose player item never fails, for the end-of-playback tests.
//
// A player item of a file that does not exist fails within milliseconds of `play()`, and AVPlayer
// then resets its rate to 0. Upstream checked `isPlaying` synchronously after posting
// `AVPlayerItemDidPlayToEndTimeNotification`; Kime handles the notification on a main-actor task, so
// the check can come after the failure. An asset on a custom scheme whose resource-loader requests
// are never answered stays loading: its item keeps the `.unknown` status, the player keeps the rate
// `play()` set, and nothing touches the network.

/// Answers every resource-loading request with "wait", and then never loads anything.
final class VideoTestInertResourceLoader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    static let shared = VideoTestInertResourceLoader()
    static let queue = DispatchQueue(label: "kime.tests.video.inert-resource-loader")

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        true
    }
}

/// An asset for `url`'s path on the `kime-test-video` scheme that never finishes loading.
func videoTestInertAsset(_ url: URL) -> AVURLAsset {
    var components = URLComponents()
    components.scheme = "kime-test-video"
    components.host = "local"
    components.path = url.path
    let asset = AVURLAsset(url: components.url!)
    asset.resourceLoader.setDelegate(VideoTestInertResourceLoader.shared, queue: VideoTestInertResourceLoader.queue)
    return asset
}
