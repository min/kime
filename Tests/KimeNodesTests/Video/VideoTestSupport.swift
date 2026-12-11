import AVFoundation
import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeUITestSupport
import UIKit

// Group: V (video and map). Helpers shared by the video suites (VideoNodeTests, VideoNodeAsyncTests,
// VideoPlayerNodeTests).

/// Asset URLs that never touch the network. Upstream used relative URLs ("firstURL", "secondURL",
/// "testURL"); file URLs to paths that do not exist keep the assets inert (nothing loads until a key
/// is requested, and the tests replace the playability check).
enum VideoTestURLs {
    static let first = URL(filePath: "/kime-video-tests/firstURL.mp4")
    static let second = URL(filePath: "/kime-video-tests/secondURL.mp4")
    static let test = URL(filePath: "/kime-video-tests/testURL.mp4")
}

/// The asset keys the node loads before playback (upstream `_requestedKeys`).
let videoTestRequestedKeys = ["playable"]

/// Every player state, in declaration order (`VideoNode.PlayerState` is not `CaseIterable`).
let videoTestAllPlayerStates: [VideoNode.PlayerState] = [
    .unknown, .initialLoading, .readyToPlay, .playbackLikelyToKeepUpButNotPlaying,
    .playing, .loading, .paused, .finished,
]

/// A video node that records `prepareToPlay(asset:keys:)` and forwards to the real implementation
/// (upstream `[[videoNodeMock expect] andForwardToRealObject] prepareToPlayAsset:withKeys:`).
final class VideoTestPrepareRecordingNode: VideoNode {
    struct PrepareCall: Sendable, Equatable {
        let assetID: ObjectIdentifier
        let keys: [String]
    }

    let prepareCalls = CallRecorder<PrepareCall>()

    override func prepareToPlay(asset: AVAsset, keys: [String]) {
        prepareCalls.append(PrepareCall(assetID: ObjectIdentifier(asset), keys: keys))
        super.prepareToPlay(asset: asset, keys: keys)
    }
}

/// Records the video node closure callbacks the video suites wait on.
@MainActor final class VideoTestNodeObserver {
    struct StateChange: Equatable {
        let from: VideoNode.PlayerState
        let to: VideoNode.PlayerState
    }

    var didPlayToEndCount = 0
    var stateChanges: [StateChange] = []

    func attach(to videoNode: VideoNode) {
        videoNode.onPlaybackEnd = { [weak self] in
            self?.didPlayToEndCount += 1
        }
        videoNode.onStateChange = { [weak self] state, toState in
            self?.stateChanges.append(StateChange(from: state, to: toState))
        }
    }
}

/// Configurable video player observer that wires appearance & closure callbacks and records calls.
@MainActor final class VideoTestPlayerObserver {
    struct StateChange: Equatable {
        let from: VideoNode.PlayerState
        let to: VideoNode.PlayerState
    }

    struct LayoutSpecCall {
        let controlKeys: Set<String>
        let maximumSize: CGSize
    }

    var neededControls: [VideoPlayerNode.ControlType] = [.playbackButton, .elapsedText, .scrubber, .durationText]
    var customControls: [String: Node] = [:]
    var customLayout: (@MainActor @Sendable ([String: Node], CGSize) -> (any LayoutContainer)?)?
    var refusedStates: Set<VideoNode.PlayerState> = []

    var stateChanges: [StateChange] = []
    var layoutSpecCalls: [LayoutSpecCall] = []
    var didPlayToEndCount = 0

    func attach(to videoPlayer: VideoPlayerNode) {
        var appearance = videoPlayer.appearance
        appearance.controls = neededControls
        videoPlayer.appearance = appearance

        videoPlayer.customControls = { [weak self] _ in
            self?.customControls ?? [:]
        }
        videoPlayer.controlsLayout = { [weak self] controls, maximumSize in
            guard let self else { return nil }
            layoutSpecCalls.append(LayoutSpecCall(controlKeys: Set(controls.keys), maximumSize: maximumSize))
            return customLayout?(controls, maximumSize)
        }
        videoPlayer.onStateChange = { [weak self] state, toState in
            self?.stateChanges.append(StateChange(from: state, to: toState))
        }
        videoPlayer.shouldChangeState = { [weak self] state in
            !(self?.refusedStates.contains(state) ?? false)
        }
        videoPlayer.onPlaybackEnd = { [weak self] in
            self?.didPlayToEndCount += 1
        }
    }
}

/// The frame of `element` in the coordinate space of `layout`'s element, searching the whole
/// layout tree and accumulating sublayout positions; nil if it is not in the tree.
func videoTestFrame(of element: AnyObject, in layout: ComputedLayout) -> CGRect? {
    let target = ObjectIdentifier(element)
    func search(_ layout: ComputedLayout, origin: CGPoint) -> CGRect? {
        for sublayout in layout.sublayouts {
            let position = sublayout.position ?? .zero
            let subOrigin = CGPoint(x: origin.x + position.x, y: origin.y + position.y)
            if sublayout.elementID == target {
                return CGRect(origin: subOrigin, size: sublayout.size)
            }
            if let found = search(sublayout, origin: subOrigin) {
                return found
            }
        }
        return nil
    }
    return search(layout, origin: .zero)
}

/// Whether `node` is a direct subnode of `parent` (upstream `[parent.subnodes containsObject:node]`;
/// a nil node is never contained).
@MainActor func videoTestSubnodes(of parent: Node, contain node: Node?) -> Bool {
    guard let node else { return false }
    return parent.subnodes.contains { $0 === node }
}
