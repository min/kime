# KimeNodes porting ledger

KimeNodes ports Texture's concrete nodes: control, button and scroll nodes; the image node family
(image, network image, multiplex image, the loader and cache protocols, the basic loader,
Photos requests); the text nodes (CoreText `ASTextNode2`, TextKit `ASTextNode`, editable text);
video and video player nodes; and the map node. The text engines are in KimeText and the node
kernel is in KimeDisplay.

The deployment target is iOS 26 (no availability checks). Photos, AVFoundation, AVKit and MapKit are
imported directly. Every group is implemented; no body calls `unimplemented()`.

## Design

### Subclassing contract and locking: a leaf `Mutex` per node

Every node follows the KimeDisplay subclassing contract (see KimeDisplay.md, "Isolation"):

- Subclass stored `var`s are main-actor state. Examples: `ImageNode.displayLink`, the text nodes'
  highlight layers and long-press recognizer, `VideoNode`'s AVFoundation objects and observers,
  `MapNode.mapView`.
- State that nonisolated hooks read (measurement, `drawParameters()`, the bridged-style setters that
  can be called from any task) is one `nonisolated let …Storage = Mutex(State())` per class. Examples:
  `ControlNode.controlStorage`, `ImageNode.imageStorage`, `TextNode.textStorage`,
  `VideoNode.videoStorage`. Public accessors are `nonisolated` and lock it.
- Custom designated initialisers are `nonisolated init`.
- Every open hook has a default, so subclasses override only what they need.

**Why a `Mutex` rather than the node's `instanceLock`.** Upstream guarded subclass ivars with the
node's recursive instance lock. A Swift box bound to that lock cannot be built: subclass stored
properties are initialised before `super.init()` creates `instanceLock`. A box with a late-bound lock
would need `@unchecked Sendable`. A `Mutex` (Synchronization) is checked `Sendable` and needs no
unsafe annotation.

**Locking rule.** Each node's `Mutex` is a leaf lock. Code holding it never calls DisplayNode API,
open members, delegates or closures; it copies values out and acts after unlocking. The DisplayNode
instance lock may be held outside it (for example `drawParameters()` runs under the instance lock and
reads the `Mutex`). The `Mutex` is not recursive, so re-entry deadlocks; the implementation must keep
`withLock` bodies trivial. The result is **zero unsafe annotations** in KimeNodes
(`Docs/Porting/unsafe/KimeNodes.proposed.txt` is comment-only).

### Non-Sendable SDK types

Probed against the iOS 26 SDK:

- **Sendable:** UIImage, UIColor, UIFont, CGImage, AVURLAsset, AVPlayerItem, AVPlayer,
  AVVideoComposition, PHAsset, PHImageManager, URLSession, MKCoordinateRegion, UIEvent, UITouch,
  UIGestureRecognizer.
- **Not Sendable:** AVAsset, AVAudioMix, MKMapSnapshotter.Options / .Snapshot, MKPointAnnotation,
  MKPointOfInterestFilter, PHImageRequestOptions, NSParagraphStyle, CALayer, CGPath, AnyHashable.

Consequences:

- `VideoNode.asset`, `audioMix`, `player`, `currentItem` and `playerLayer` are `@MainActor`.
  `assetURL`, the playback flags, `gravity` and `playerState` are lock-guarded and nonisolated.
- `MapNode` uses a Sendable `SnapshotOptions` value type. Annotations, `mapView` and `mapDelegate` are
  `@MainActor`.
- `PhotosImageRequest` is a value struct with its own Sendable `Options`. It builds
  `PHImageRequestOptions` on demand.
- Multiplex image identifiers are `ImageIdentifier`, a Sendable wrapper of `any Hashable & Sendable`
  (upstream `id<NSCopying, NSObject>`, AnyHashable is not Sendable).
- Link attribute values (`TextLinkHit.value`, delegate `value: Any`) are not Sendable. They are
  only handed out on main or returned to the caller.

### Delegates

Every delegate is a `@MainActor protocol …: AnyObject, Sendable` with default implementations in an
extension. They are stored weakly in the node's `Mutex` state, so they can be set from any task, and
are always called on main.

- Upstream `respondsToSelector:` checks and delegate flag bitfields are dropped. Where behaviour
  depended on whether a method was implemented (video tap handling), there is an explicit
  `handlesVideoNodeTaps` / `handlesVideoPlayerNodeTaps` property with a default of `false`.
- `useMainThreadDelegateCallbacks` (network image node) is dropped: callbacks are always on main.
- `VideoNodeDelegate` refines `NetworkImageNodeDelegate`. The video node uses the inherited
  `delegate` property and casts it with `as? any VideoNodeDelegate`, which replaces upstream's
  `id<ASVideoNodeDelegate, ASNetworkImageNodeDelegate>` redeclaration.
- `DisplayNode` cannot be an NSObject protocol delegate, so `EditableTextNode` forwards
  `UITextViewDelegate` through an internal `TextViewDelegateProxy`. `VideoPlayerNode` uses an
  internal `VideoNodeForwarder` as its video node's delegate.

### Control events: target-action plus a closure / typed API

`ControlNode` keeps upstream's target-action API: `addTarget(_:action:for:)`,
`removeTarget(_:action:for:)`, `actions(forTarget:for:)` and `allTargets()`. Targets are
`(any AnyObject & Sendable)?` because the dispatch table lives in the off-main `Mutex` state.
Main-actor objects such as view controllers are Sendable, so ordinary targets compile unchanged.
Targets are held weakly, and a `nil` target walks the responder chain from the node's view, as
upstream did.

Alongside it:

- `addAction(for:_:) -> ControlActionToken` registers a `@MainActor @Sendable (ControlNode, UIEvent?)
  -> Void` handler. `removeAction(_:)` removes it by token.
- `events(matching:) -> AsyncStream<ControlNodeEvent>` yields every matching event. The registration
  is removed when the stream terminates (consumer cancelled or the stream dropped).

**Why both, sharing one table.** Selectors are what upstream code and UIKit idioms use, and keeping
them makes ports mechanical. Closures avoid `@objc` and `NSObject` targets in Swift code, and the
stream lets async code await control events. All three share one dispatch table in registration
order, so upstream event semantics hold for every API: which events fire (touch down/drag/up
inside or outside using the expanded hit bounds, cancel on hierarchy exit, nothing while disabled),
their order, and the `UIEvent` delivered. `sendActions(for:with:)` is `@MainActor`, like delivery.

### Image loading: requests, loaders, load handles

Redesigned after the port (clean break; the user-facing guide is `Docs/ImageLoading.md`). Upstream
passed a bare URL to `ASImageDownloaderProtocol` and keyed caches by URL; the first port kept that
shape as an async stream. Real pipelines (Nuke, Kingfisher) need more, so:

- `ImageRequest` (value type): URL, `targetSize` in points, `scale`, `contentMode` (`.fill` /
  `.fit`), `priority`, `allowsCaching` (upstream `shouldCacheImage`) and typed `options`
  (`ImageRequestOption` keys). `targetPixelSize` rounds each side up to a size bucket (2^(n/4) px,
  at least 16), so nearly equal nodes share one decoded image. `cacheKey` (`ImageCacheKey`) is the
  URL, the bucket and content mode, and the options that affect the image; `stringValue` is stable.
  `decodingMaxPixelSize(forImagePixelSize:)` gives the Image I/O thumbnail size (never enlarging).
- `ImageLoader.loadImage(for:context:) async throws -> ImageResponse`. Task cancellation cancels the
  load. The `ImageLoadContext` carries the live priority (`onPriorityChange` calls the handler at
  once with the current priority, then on each change, serialised), whether previews are wanted,
  whether a cancellation should keep resume data, and `report(.progress / .preview)` (progress is
  clamped and never decreases; previews are dropped while unwanted).
- `ImageLoadHandle` (from `startLoading(_:onEvent:)`): the node's side of one attempt. It sets
  priority and preview wish, exposes progress and `response`, and `cancel(keepingResumeData:)` is
  idempotent: the loader sees exactly one cancellation. The handle runs the loader in a `Task` at a
  matching task priority. `image(for:)` awaits a handle.
- `ImageResponse`: `content` (`.still(UIImage)` or `.animated(any AnimatedImage)`), `source`
  (`.memoryCache` / `.diskCache` / `.network` / `.file`), data size, duration, user info.
  `NetworkImageLoadInfo` carries the source, the request, the attempt count and whether it was a
  synchronous memory hit (upstream `ASNetworkImageSourceType`, which had no disk/memory split).
- `ImageCache`: `cachedImage(for: ImageRequest) async`, optional `memoryCachedImage(for:)`,
  `store(_:for:)` and `clearFetchedImage(for:)`, all by request. Nodes store what a loader returns
  when `allowsCaching`.
- `ImageRetryPolicy` (`.none` default, `.exponentialBackoff`, or a closure over `ImageLoadFailure`)
  replaces `shouldRetry` (which was only a hint to PINRemoteImage). The node runs the attempts
  (`ImageLoadRunner`), one handle each.
- `AnimatedImage`: `coverImage`, `frameCount`, `loopCount`, `duration(at:)`, `frame(at:) async`
  (defaults: `totalDuration`, `bytesPerFrame`). The image node never asks for a frame on the main
  thread: `AnimatedImageFrameBuffer` decodes a window of frames (12 MB, at least 3) ahead of the play
  head in a detached task; the display link only reads decoded frames and holds the play head on a
  frame that is not ready. `ImageIOAnimatedImage` (public) parses GIF / APNG / WebP / HEICS with
  browser delay rules and decodes frames on its own actor, optionally downsampled.
- `DefaultImageLoading.setProviders(loader:cache:)`; defaults `BasicImageDownloader.shared`, no
  cache. Nodes take `init(cache:loader:)`.
- `BasicImageDownloader` is an `ImageLoader`: one `URLSession`, one session task per URL shared by
  every load of it (`BasicImageDownloaderContext` subscribers, at the highest subscriber priority);
  each subscriber decodes for its own request off the main thread (Image I/O thumbnail at the
  request's scale; GIF / APNG through `ImageIOAnimatedImage`). `URLCache` hits (task metrics
  `.localCache`) are `.diskCache`, `file:` URLs `.file`. No disk cache of its own.
- `NetworkImageNode`: the request is built when the load starts (preload): calculated size, else
  bounds; content modes other than fill / fit ask for the whole image. `requestModifier` (per node,
  `@Sendable (inout ImageRequest) -> Void`) runs last. The handle is stored under the node's lock
  and the priority and preview wish are re-applied after storing it, so a change made right after
  the load started is never lost. Cancellation (URL change, preload exit with resume data, deinit)
  cancels the handle and the task. `layout()` starts an upgrade load when the node grows past its
  image's bucket, keeping the image shown. A synchronous display asks `memoryCachedImage(for:)`.
- `MultiplexImageNode` builds requests the same way, with the identifier as
  `MultiplexImageIdentifierOption` (not part of the cache key), and has `requestModifier` and
  `retryPolicy`.

Deliberate behaviour changes from upstream:

- Loaders get the node's size, scale and content mode, and caches are keyed by request: one URL at
  two sizes is two cache entries (upstream: one entry per URL, full size).
- The source of every load is reported (`NetworkImageLoadInfo.source`), including disk vs memory.
- A failed load is retried only as `retryPolicy` says (default: never); upstream left retries to
  PINRemoteImage when `shouldRetryImageDownload` was set (default true). `shouldRetryImageDownload`
  is removed.
- Animated images: frames are decoded ahead off the main thread (upstream: the animated image
  decoded on demand and the node paused when a frame was missing); playback holds on a frame that
  is not decoded instead of pausing; the frame index at the end of the loop is the last frame
  (upstream returned `frameCount`, an index past the end); the delegate gets
  `imageNode(_:didLoadAnimatedImage:info:)` (upstream: no callback for animated images); a memory
  hit can be animated (upstream: memory hits were stills).
- A network image node that grows past its image's size bucket loads a larger image (upstream
  never reloaded).
- Multiplex image nodes show an animated response's cover image (upstream: still images only) and
  load `file:` URLs through the loader (`BasicImageDownloader` reads them; source `.file`).
- `BasicImageDownloader` downsamples to the request's target size and plays GIF / APNG (upstream:
  full-size `UIImage(data:)`, animated images only through PINRemoteImage).

### Text nodes: two classes, one protocol

Upstream had one public interface (`ASTextNode`) and swapped the implementation at allocation time
(`ASExperimentalTextNode` and class swizzling) between the TextKit node and `ASTextNode2`. Kime has
two classes:

- `TextNode` on KimeText's CoreText engine (upstream `ASTextNode2`), the default;
- `TextKitTextNode` on KimeText's `TextKitRenderer` (upstream `ASTextNode`).

Both conform to `TextDisplaying: ControlNode`, the shared public API, and the delegate receives
`any TextDisplaying`. The experiment switch is dropped.

- `attributedText` is `AttributedText?` (KimeText's Sendable wrapper); `exclusionPaths` is
  `[TextPath]`.
- `linkAttribute(at:) -> TextLinkHit?` replaces the out-parameter method.
- `setHighlightRange(_:animated:)` adds a KimeText `HighlightOverlayLayer` to the nearest
  `HighlightOverlayHost`. KimeNodes conforms `DisplayLayer` to `HighlightOverlayHost` (the KimeDisplay
  ledger leaves this to KimeNodes).
- Setting `attributedText` sets the style's ascender/descender for baseline stacks.
- `EditableTextNode` keeps text input traits in a Sendable `TextInputTraits` until its text view is
  created on main.

### Video

`VideoNode` replaces KVO with `NSKeyValueObservation` (item `status`, `playbackLikelyToKeepUp`,
`playbackBufferEmpty`, player `rate`). Notifications become `NotificationCenter.notifications(named:
object:)` loops, one main-actor task per notification name of the current item. Observers call internal `handle…` methods, which tests
call directly instead of upstream's `observeValueForKeyPath:` calls.

Async API (upstream had callbacks only):

- `playerStates` is an `AsyncStream` that starts with the current state;
- `playWhenReady() async throws` returns when playing; cancelling it pauses;
- `placeholderImage(at:) async throws` replaces `imageAtTime:completionHandler:`.

The OCMock partial mocks of `AVAsset` and the node become seams:

- the internal `assetPlayability` closure, which defaults to `asset.load(.isPlayable)`;
- the internal, overridable `prepareToPlay(asset:keys:)`.

`VideoPlayerNode` computes its control state machine as a pure function,
`controlStateTransition(from:to:) -> ControlUpdate`, so it is testable without playback.
`DefaultPlayButton` and `DefaultPlaybackButton` (upstream Private) are public, since custom control
layouts need them.

### Map

`MapNode` takes snapshots through an injectable `MapSnapshotting` (default `MKMapSnapshotterProvider`,
which awaits `MKMapSnapshotter.start()`). The snapshotter returns the image plus the points of the
annotation coordinates, so tests run without map tiles. The snapshot runs in a main-actor task. It is
cancelled on preload exit, on option changes and when switching to the live map.

## Group split

Four groups; no source file or test suite spans two.

| Group | Sources (`Sources/KimeNodes/`) | Tests (`Tests/KimeNodesTests/`) |
|---|---|---|
| C (controls) | `Control/ControlNode.swift`, `Control/ControlTargetAction.swift`, `Control/ButtonNode.swift`, `Control/ScrollNode.swift` | `Control/` |
| I (images) | `Image/ImageProtocols.swift`, `Image/ImageRequest.swift`, `Image/ImageIOAnimatedImage.swift`, `Image/AnimatedImageFrameBuffer.swift`, `Image/BasicImageDownloader.swift`, `Image/ImageNode.swift`, `Image/ImageNode+Drawing.swift`, `Image/ImageNode+AnimatedImage.swift`, `Image/ImageNode+CGExtras.swift`, `Image/ImageModification+Factories.swift`, `Image/UIImage+Convenience.swift`, `Image/NetworkImageLoadInfo.swift`, `Image/NetworkImageNode.swift`, `Image/MultiplexImageNode.swift`, `Image/PhotosImageRequest.swift` | `Image/` |
| T (text) | `Text/TextNodeCommon.swift`, `Text/TextNode.swift`, `Text/TextKitTextNode.swift`, `Text/EditableTextNode.swift` | `Text/` |
| V (video and map) | `Video/VideoNode.swift`, `Video/VideoPlayerNode.swift`, `Video/DefaultPlayButton.swift`, `Video/DefaultPlaybackButton.swift`, `Map/MapNode.swift` | `Video/`, `Map/` |

`Tests/KimeNodesTests/Support/NodesTestSupport.swift` is shared and holds no group-specific code.

Cross-group dependencies for the implementation pass:

- `ButtonNode` (C) contains a `TextNode` (T) and `ImageNode`s (I), so the button tests need T and I.
- `ImageNode` (I) subclasses `ControlNode` (C).
- `VideoNode` (V) subclasses `NetworkImageNode` (I).
- `VideoPlayerNode` (V) uses `ButtonNode` (C) and `TextNode` (T).
- `MapNode` (V) subclasses `ImageNode` (I).

Suggested order: C and T first, then I, then V.

`KIME_ONLY` suite lists (for `KIME_ONLY=… scripts/verify.sh KimeNodes test`):

- C: `ControlNodeTests,ControlNodeEventAPITests,ButtonNodeTests,ButtonNodeSnapshotTests,ScrollNodeTests`
- I: `ImageNodeTests,ImageNodeSnapshotTests,ImageNodeBackingSizeTests,ImageNodeConcurrentMeasurementTests,NetworkImageNodeTests,NetworkImageNodeCancellationTests,MultiplexImageNodeTests,MultiplexImageNodeCancellationTests,BasicImageDownloaderTests,BasicImageDownloaderContextTests,BasicImageDownloaderURLProtocolTests,ImageLoaderProtocolTests,NetworkImageNodeRequestTests,MultiplexImageNodeRequestTests,ImageNodeAnimatedPlaybackTests,PhotosFrameworkImageRequestTests,UIImageConvenienceTests`
- T: `TextNodeTests,TextNode2Tests,TextNodeSnapshotTests,TextNode2SnapshotTests,TextNodeLinkTests,TextNodeConcurrentMeasurementTests,EditableTextNodeTests,StackLayoutSpecBaselineSnapshotTests,TextNodePerformanceTests` (the performance suite runs only with `KIME_PERF=1`)
- V: `VideoNodeTests,VideoNodeAsyncTests,VideoPlayerNodeTests,MapNodeTests`

## Sources

| Upstream file | Swift file(s) | Status | Notes |
|---|---|---|---|
| ASControlNode.h / .mm, ASControlNode+Subclasses.h, ASControlNode+Private.h | Control/ControlNode.swift | ported | Target-action plus closure and `AsyncStream` APIs sharing one dispatch table (see Design). `ASControlNodeEvent` → `ControlNodeEvent`. The hit-test debug overlay is kept (`enableHitTestDebug`); its `layout` (upstream AsyncDisplayKit+Debug.mm) is a `layout()` override on ControlNode. |
| ASControlNode+tvOS.mm | Control/ControlNode.swift (`#if os(tvOS)`) | ported | `pressDown`, `setDefaultFocusAppearance`, focused/pressed states; the select-press recognizer targets an internal `ControlNodePressTarget` (NSObject, UIKit needs one). Focus callbacks (`canBecomeFocused`, `didUpdateFocusInContext:`) are not ported: DisplayNode has no focus hooks (see Open issues). |
| ASControlTargetAction.h / .mm | Control/ControlTargetAction.swift | ported | Value struct with a weak target box; handler and stream entries carry a `ControlActionToken`. |
| ASButtonNode.h / .mm, ASButtonNode+Private.h | Control/ButtonNode.swift | ported | Per-state titles and images keyed by `UIControl.State`. `titleNode`, `imageNode` and `backgroundImageNode` are nonisolated lets created in `init` (upstream: lazy). |
| ASButtonNode+Yoga.h / .mm | — | dropped | Yoga is not ported. |
| ASScrollNode.h / .mm | Control/ScrollNode.swift | ported | `ScrollNode.Directions` replaces `ASScrollDirection` (KimeData, where `ScrollDirection` lives, is not a KimeNodes dependency; see Open issues). |
| ASScrollDirection.h / .mm | — | moved to KimeData | Not used here except through `ScrollNode.Directions`. |
| ASImageProtocols.h | Image/ImageProtocols.swift, Image/ImageRequest.swift | redesigned | `ImageLoader` / `ImageLoadContext` / `ImageLoadHandle`, request-keyed `ImageCache`, `ImageResponse` with source, `ImageRetryPolicy`, async-frame `AnimatedImage` (see Design, Image loading). `image(for:)` throws `CancellationError` when the awaiting task is cancelled. |
| ASImageContainerProtocolCategories.h / .mm | — | dropped | `ImageContainer` is gone: a response's `ImageContent` is a still `UIImage` or an `AnimatedImage` (image loading redesign). |
| ASDefaultImageDownloader.h / .mm | Image/ImageProtocols.swift (`DefaultImageLoading`) | ported | Mutex-guarded providers (`setProviders(loader:cache:)`). |
| ASBasicImageDownloader.h / .mm, ASBasicImageDownloaderInternal.h | Image/BasicImageDownloader.swift, Image/ImageIOAnimatedImage.swift | ported | An `ImageLoader`. Change: decodes per request off the main thread, downsampled with Image I/O to the target size at the request's scale; GIF / APNG play through `ImageIOAnimatedImage`; reports the source (`URLCache` hit → `.diskCache`, `file:` → `.file`). One shared session task per URL; `BasicImageDownloaderContext` is package API for tests. A data task with a task-specific delegate (upstream: download task + KVO on progress) reports progress from bytes received; non-2xx → `.httpStatus`, undecodable → `.undecodableData` (upstream: nil image). A cancelled or completed context leaves the table and is replaced on the next request; the shared task runs at the highest subscriber priority. `file:` URLs are read in a detached task. |
| ASPINRemoteImageDownloader.h / .mm | — | dropped | Third-party dependency (PINRemoteImage). |
| ASImageNode.h / .mm, ASImageNode+Private.h | Image/ImageNode.swift, Image/ImageNode+Drawing.swift, Image/ResumeOnce.swift | ported | Drawing is a `.image` display function with a weak contents cache (`WeakMap`). Nodes with context modifiers bypass the cache. `imageModificationBlock` → `ImageModification` (Hashable by id, so it can be part of the cache key). Change: setting an image of a different size invalidates the calculated layout (the concurrent-measurement tests need the last image's size; upstream left it to callers). The debug-label `layout` (upstream ASImageNode (Debug)) and the dark-mode regeneration (`asyncTraitCollectionDidChange`) are overrides on ImageNode. `defaultAccessibilityLabel` reads the image's label on main only (UIKit accessibility is main-actor). |
| ASImageNode+AnimatedImage.mm, ASImageNode+AnimatedImagePrivate.h | Image/ImageNode+AnimatedImage.swift | ported | Main-actor `CADisplayLink` whose target holds the node weakly and invalidates the link once the node is gone (replaces dealloc's `invalidateAnimatedImage`). `animatedImageSet(_:previous:)` runs on main on a later turn (`DispatchQueue.main.async`; upstream `CFRunLoopPerformBlock`). Network image nodes make the cover image their default image, as upstream. Change (image loading redesign): frames come from `AnimatedImageFrameBuffer` (Image/AnimatedImageFrameBuffer.swift), decoded ahead off the main thread; the play head holds on an undecoded frame; the frame index at the end of the loop is the last frame (upstream: `frameCount`). |
| ASImageNode+CGExtras.h / .mm | Image/ImageNode+CGExtras.swift | ported | `croppedImageBackingSizeAndDrawRect` returns a tuple. `size_t` truncation of the bounds kept (negative / non-finite → 0). |
| ASImageNode+tvOS.mm | Image/ImageNode.swift (`#if os(tvOS)`) | partial | Only `isDefaultFocusAppearance` is kept. The touch-driven focus effects (shadow / transform animations) are not ported: like ControlNode's focus hooks they need DisplayNode focus hooks (see group C open issues). |
| ASNetworkImageNode.h / .mm | Image/NetworkImageNode.swift | ported | One load task per URL, cancellation on URL change, preload exit and deinit. Requests carry the node's size, scale and content mode; `requestModifier`, `retryPolicy` (replaces `shouldRetryImageDownload`), `currentRequest` / `loadedRequest`, the animated-image delegate callback and the grow-to-larger-image load are Kime additions (Design). `loadImage(from:)` async API. Delegate callbacks are made on main only when a delegate is set (upstream's delegate flags). `currentImageQuality` / `downloadProgress` are set under the node's lock instead of through `dispatch_async` to main. |
| ASNetworkImageLoadInfo.h / .mm, +Private.h | Image/NetworkImageLoadInfo.swift | ported | Value struct. Change: `source: ImageSource` (memory / disk / network / file) replaces `ASNetworkImageSourceType`; adds `request`, `isSynchronousCacheHit`, `attempts`, `dataSize`, `duration`. |
| ASMultiplexImageNode.h / .mm | Image/MultiplexImageNode.swift | ported | `ImageIdentifier`, `@MainActor` data source and delegate, `loadImages()` async API. Change: entering the preload range or starting display does not restart a load that is already running (upstream restarted it); changing the best identifier or `reloadImageIdentifierSources()` does. The visibility / display-state priority overrides and `clearContents` (upstream overrides) are added. AssetsLibrary is not ported (CONVENTIONS): upstream's `assets-library://` branch, which loaded such URLs through `ALAssetsLibrary`, is dropped, so those URLs now go to the loader and fail there. Change (image loading redesign): requests carry the node's size and the identifier (`MultiplexImageIdentifierOption`); `requestModifier` and `retryPolicy` replace `shouldRetryImageDownload`; an animated response shows its cover image. |
| ASPhotosFrameworkImageRequest.h / .mm | Image/PhotosImageRequest.swift | ported | Value type; `URL.photosAsset(…)` replaces the NSURL category. Numbers are formatted like `NSNumber.stringValue`. |
| UIImage+ASConvenience.h / .mm | Image/UIImage+Convenience.swift | ported | The name cache is a locked dictionary emptied on memory warnings (`NSCache` is not `Sendable`); the rounded-rect path cache is dropped (`UIBezierPath` is not `Sendable`, and building the path is cheap). |
| ASImageNode modification blocks (`ASImageNodeRoundBorderModificationBlock`, `ASImageNodeTintColorModificationBlock`) | Image/ImageModification+Factories.swift | ported | Static factories on `ImageModification`. |
| ASTextNodeCommon.h, ASTextNode+Beta.h | Text/TextNodeCommon.swift | ported | `TextNodeDelegate`, `TextNodeHighlightStyle`, `TextDisplaying`, `TextLinkHit`; `DisplayLayer: HighlightOverlayHost`. Also the code both nodes share (upstream duplicated it): ascender/descender, composed truncation text, highlight overlays (`TextNodeHighlighting`), the long-press target, and the accessibility update after a text change. |
| ASTextNode2.h / .mm | Text/TextNode.swift | ported | CoreText engine through `TextLayoutCache`. Upstream left `rects`, `highlightRects`, `frame(for:)`, `trailingRect`, `lineCount` and `placeholderImage` unimplemented; Kime computes them from the layout at the calculated size (the placeholder as ASTextNode does). `shadowPadding` stays zero and `pointSizeScaleFactors` is stored but unused, as upstream. |
| ASTextNode.h / .mm | Text/TextKitTextNode.swift | ported | TextKit engine through `TextKitRenderer`; the last renderer is cached (keyed by attributes and size) instead of upstream's global renderer cache. Upstream's `setNeedsDisplay` inside `calculateSizeThatFits` is dropped (every setter that changes drawing already calls it). |
| TextExperiment (`ASExperimentalTextNode` switching) | — | dropped | Two separate classes instead of class swizzling. |
| ASEditableTextNode.h / .mm | Text/EditableTextNode.swift | ported | `TextInputTraits` value type; `TextViewDelegateProxy`. Once the text views exist, measurement sizes a snapshot of the text on a temporary stack (KimeText open issue), and changes to the text, placeholder and traits go to the views on main. `ASPanningOverriddenUITextView` is not ported (see Open issues). |
| ASHighlightOverlayLayer.h / .mm, TextKit/* | — | moved to KimeText | Used through KimeText's API. |
| ASVideoNode.h / .mm | Video/VideoNode.swift | ported | See Design and Open issues, group V. The player item, player and player layer follow the preload/visible ranges as upstream. Playability comes from the `assetPlayability` seam (default `asset.load(.isPlayable)`). The placeholder comes from `AVAssetImageGenerator.image(at:)` in a cancellable task. Observations: `NSKeyValueObservation` plus one main-actor task per notification sequence. |
| ASVideoPlayerNode.h / .mm | Video/VideoPlayerNode.swift | ported | Pure control state machine; `VideoNodeForwarder`. Controls use closure actions; the scrubber is a `UISlider` view block with `UIAction`s. Off-main layout uses a snapshot of the controls and the last custom spec (Open issues, group V). |
| Private/ASDefaultPlayButton.h / .mm | Video/DefaultPlayButton.swift | ported | Public. Circle and triangle drawn with CGContext. |
| Private/ASDefaultPlaybackButton.h / .mm | Video/DefaultPlaybackButton.swift | ported | Public; `ButtonType` nested enum. Play triangle or two pause bars in the tint colour (white by default). |
| ASMapNode.h / .mm | Map/MapNode.swift | ported | `SnapshotOptions`, `MapSnapshotting` (see Design). The default pin is the SF Symbol "mappin" (`MKPinAnnotationView` is deprecated). |

## Tests

One row per upstream test method, including the `DISABLED_` ones (167 rows: 111 ported, 54 adapted,
2 dropped), then one row per new suite. "Adapted" keeps the assertion semantics and changes the mechanics:
OCMock → hand-written fakes, partial mocks → seams or `@testable` subclasses, direct KVO calls →
internal handlers. Suite names follow the upstream file names, so `TextNodeTests` (upstream
ASTextNodeTests) tests `TextKitTextNode` and `TextNode2Tests` tests `TextNode`.

### Group C (controls)

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASControlNodeTests.testActionWithoutParameters | ControlNodeTests.actionWithoutParameters | ported | Receivers are main-actor UIViewController subclasses with @objc methods (ControlTestSupport.swift). |
| ASControlNodeTests.testActionAndSender | ControlNodeTests.actionAndSender | ported | |
| ASControlNodeTests.testActionAndSenderAndEvent | ControlNodeTests.actionAndSenderAndEvent | ported | |
| ASControlNodeTests.testActionWithoutTarget | ControlNodeTests.actionWithoutTarget | ported | nil target walks the responder chain to the view controller. |
| ASControlNodeTests.testActionAndSenderWithoutTarget | ControlNodeTests.actionAndSenderWithoutTarget | ported | |
| ASControlNodeTests.testActionAndSenderAndEventWithoutTarget | ControlNodeTests.actionAndSenderAndEventWithoutTarget | ported | |
| ASControlNodeTests.testRemoveWithoutTargetRemovesTargetlessAction | ControlNodeTests.removeWithoutTargetRemovesTargetlessAction | ported | |
| ASControlNodeTests.testRemoveWithTarget | ControlNodeTests.removeWithTarget | ported | |
| ASControlNodeTests.testRemoveWithTargetRemovesAction | ControlNodeTests.removeWithTargetRemovesAction | ported | Identical to testRemoveWithTarget upstream. |
| ASControlNodeTests.testRemoveWithoutTargetRemovesTargetedAction | ControlNodeTests.removeWithoutTargetRemovesTargetedAction | ported | |
| ASControlNodeTests.testDuplicateEntriesWithoutTarget | ControlNodeTests.duplicateEntriesWithoutTarget | ported | |
| ASControlNodeTests.testDuplicateEntriesWithTarget | ControlNodeTests.duplicateEntriesWithTarget | ported | |
| ASControlNodeTests.testDuplicateEntriesWithAndWithoutTarget | ControlNodeTests.duplicateEntriesWithAndWithoutTarget | ported | |
| ASControlNodeTests.testDeeperHierarchyWithoutTarget | ControlNodeTests.deeperHierarchyWithoutTarget | ported | |
| ASControlNodeTests.testTouchesWorkWithGestures | ControlNodeTests.touchesWorkWithGestures | ported | |
| ASControlNodeTests.testActionsAreCalledInTheSameOrderAsTheyWereAdded | ControlNodeTests.actionsAreCalledInTheSameOrderAsTheyWereAdded | adapted | Ordered OCMock partial mock replaced by an order log on the controller. |
| ASButtonNodeTests.testAccessibility | ButtonNodeTests.accessibility | ported | |
| ASButtonNodeTests.testAccessibilityWithoutATitle | ButtonNodeTests.accessibilityWithoutATitle | ported | |
| ASButtonNodeTests.testUpdateTitle | ButtonNodeTests.updateTitle | ported | NSAttributedString → AttributedText equality. |
| ASButtonNodeSnapshotTests.testTintColor | ButtonNodeSnapshotTests.tintColor | ported | Upstream reference image. Needs TextNode (T) and ImageNode (I). |
| ASButtonNodeSnapshotTests.testChangingTintColor | ButtonNodeSnapshotTests.changingTintColor | ported | 2 images (default, modified_tint). |
| ASButtonNodeSnapshotTests.testTintColorWithForegroundColorSet | ButtonNodeSnapshotTests.tintColorWithForegroundColorSet | ported | |
| ASButtonNodeSnapshotTests.testTintColorWithInheritedTintColor | ButtonNodeSnapshotTests.tintColorWithInheritedTintColor | ported | 2 images (red_inherited_tint, green_inherited_tint). |
| ASScrollNodeTests.testSubnodeLayoutCalculatedWithUnconstrainedMaxSizeInScrollableDirection | ScrollNodeTests.subnodeLayoutCalculatedWithUnconstrainedMaxSizeInScrollableDirection | ported | ASScrollDirection*Directions → ScrollNode.Directions.vertical/.horizontal; CGFLOAT_MAX → CGFloat.greatestFiniteMagnitude. |
| ASScrollNodeTests.testAutomaticallyManagesContentSizeUnderflow | ScrollNodeTests.automaticallyManagesContentSizeUnderflow | ported | view.contentSize → scrollView.contentSize. |
| ASScrollNodeTests.testAutomaticallyManagesContentSizeOverflow | ScrollNodeTests.automaticallyManagesContentSizeOverflow | ported | |
| ASScrollNodeTests.testAutomaticallyManagesContentSizeWithSizeRangeSmallerThanParentSize | ScrollNodeTests.automaticallyManagesContentSizeWithSizeRangeSmallerThanParentSize | ported | |
| ASScrollNodeTests.testAutomaticallyManagesContentSizeWithSizeRangeSmallerThanParentSizeFillContainer | ScrollNodeTests.automaticallyManagesContentSizeWithSizeRangeSmallerThanParentSizeFillContainer | ported | |
| ASScrollNodeTests.disable_testAutomaticallyManagesContentSizeWithSizeRangeSmallerThanParentSizeKeepChildSize | ScrollNodeTests.automaticallyManagesContentSizeWithSizeRangeSmallerThanParentSizeKeepChildSize | ported | `.disabled` as upstream (passes with Yoga only, not layout specs). |
| ASScrollNodeTests.testAutomaticallyManagesContentSizeWithSizeRangeBiggerThanParentSize | ScrollNodeTests.automaticallyManagesContentSizeWithSizeRangeBiggerThanParentSize | ported | |
| ASScrollNodeTests.testAutomaticallyManagesContentSizeWithInvalidCalculatedSizeForLayout | ScrollNodeTests.automaticallyManagesContentSizeWithInvalidCalculatedSizeForLayout | ported | parentSize CGFLOAT_MAX → greatestFiniteMagnitude. |
| ASScrollNodeTests.testASScrollNodeAccessibility | ScrollNodeTests.scrollNodeAccessibility | ported | As upstream, uses a plain DisplayNode, not a ScrollNode. ASTextNode2 → TextNode. Upstream's commented-out assertions are not translated. |
| — | ControlNodeEventAPITests (21 tests) | new | Closure/typed API: handler gets sender + UIEvent for matching events only; multi-event registration; removal by token (single and multi-event); shared registration order with target-action; addAction enables user interaction; registration from a background task, called on main; events(matching:) yields matching events in order, several streams, finishes when the consuming task is cancelled; events from real touch tracking (touchDown/Repeat, drag inside/outside, touchUpInside/Outside, cancel, multi-touch cancel, double touchesEnded ignored, beginTracking=false, disabled ignores touches, leaving the hierarchy while tracking sends touchCancel, touch events reach the stream). |

### Group I (images)

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASImageNodeTests.testImage_didEnterHierarchy | ImageNodeTests.image_didEnterHierarchy | adapted | OCMock UIImage → real 1x1 image; layer delegate `actionForLayer:kCAOnOrderIn/Out` → `enterHierarchy()` / `exitHierarchy()` (package) |
| ASImageNodeTests.testTemplateImage_didEnterHierarchy | ImageNodeTests.templateImage_didEnterHierarchy | adapted | as above, with a real `.alwaysTemplate` image instead of the stubbed `renderingMode` |
| ASImageNodeTests.testImage_tintColorDidChange | ImageNodeTests.image_tintColorDidChange | adapted | OCMock UIImage → real image; counting subclass overrides `setNeedsDisplay()` without super |
| ASImageNodeTests.testTemplateImage_tintColorDidChange | ImageNodeTests.templateImage_tintColorDidChange | adapted | real template image instead of the stubbed mock |
| ASImageNodeSnapshotTests.testRenderLogoSquare | ImageNodeSnapshotTests.renderLogoSquare | ported | |
| ASImageNodeSnapshotTests.testForcedScaling | ImageNodeSnapshotTests.forcedScaling | ported | contents checked as CGImage of 100 x 100 × contentsScale |
| ASImageNodeSnapshotTests.testTintColorOnNodePropertyAlwaysTemplate | ImageNodeSnapshotTests.tintColorOnNodePropertyAlwaysTemplate | ported | |
| ASImageNodeSnapshotTests.testTintColorOnGrayscaleNodePropertyAlwaysTemplate | ImageNodeSnapshotTests.tintColorOnGrayscaleNodePropertyAlwaysTemplate | adapted | `ASConfiguration` / `ASExperimentalDrawingGlobal` dropped: Kime always draws with UIGraphicsImageRenderer |
| ASImageNodeSnapshotTests.testTintColorOnNodePropertyAutomatic | ImageNodeSnapshotTests.tintColorOnNodePropertyAutomatic | ported | |
| ASImageNodeSnapshotTests.testTintColorOnNodePropertyAlwaysOriginal | ImageNodeSnapshotTests.tintColorOnNodePropertyAlwaysOriginal | ported | |
| ASImageNodeSnapshotTests.testTintColorOnNodePropertyAlwaysTemplateLayerBackedNode | ImageNodeSnapshotTests.tintColorOnNodePropertyAlwaysTemplateLayerBackedNode | ported | |
| ASImageNodeSnapshotTests.testTintColorInheritsFromSupernodeLayerBacked | ImageNodeSnapshotTests.tintColorInheritsFromSupernodeLayerBacked | ported | |
| ASImageNodeSnapshotTests.testTintColorInheritsFromSupernodeViewBacked | ImageNodeSnapshotTests.tintColorInheritsFromSupernodeViewBacked | ported | |
| ASImageNodeSnapshotTests.testRoundedCornerBlock | ImageNodeSnapshotTests.roundedCornerBlock | adapted | `ASImageNodeRoundBorderModificationBlock(2, red)(image, traits)` → `ImageModification.roundBorder(width:color:).transform(image, traits)` |
| ASImageNodeSnapshotTests.testTintColorBlock | ImageNodeSnapshotTests.tintColorBlock | adapted | `ASImageNodeTintColorModificationBlock` → `ImageModification.tint(_:).transform` with `.default` traits |
| ASImageNodeSnapshotTests.testUIGraphicsRendererDrawingExperiment | ImageNodeSnapshotTests.uiGraphicsRendererDrawingExperiment | adapted | experimental-drawing configuration dropped (only drawing path in Kime) |
| ASImageNodeSnapshotTests.testDynamicAssetImage | ImageNodeSnapshotTests.dynamicAssetImage | adapted | `UIImage(named:"light-dark")` from TestAsset.xcassets → `UIImageAsset` built from the imageset's light.png / dark.png under `Fixtures.root/TestAsset.xcassets/light-dark.imageset/` |
| ASImageNodeSnapshotTests.testDynamicTintColor | ImageNodeSnapshotTests.dynamicTintColor | ported | `makeImageWithColor` scale 0 → `ScreenScale.current` |
| ASImageNodeBackingSizeTests.testScaleAspectFitModeBackingSizeCalculation | ImageNodeBackingSizeTests.scaleAspectFitModeBackingSizeCalculation | ported | `ImageNode.croppedImageBackingSizeAndDrawRect` |
| ASImageNodeBackingSizeTests.testScaleAspectFillModeBackingSizeCalculation | ImageNodeBackingSizeTests.scaleAspectFillModeBackingSizeCalculation | ported | |
| ASNetworkImageNodeTests.DISABLED_testThatProgressBlockIsSetAndClearedCorrectlyOnVisibility | NetworkImageNodeTests.progressBlockIsSetAndClearedCorrectlyOnVisibility | adapted | disabled as upstream (flaky, AsyncDisplayKit#2898); `setProgressImageBlock:` → the load context's `wantsPreviews` as `ImageFakeLoader` sees it |
| ASNetworkImageNodeTests.testThatProgressBlockIsSetAndClearedCorrectlyOnChangeURL | NetworkImageNodeTests.progressBlockIsSetAndClearedCorrectlyOnChangeURL | adapted | OCMock partial mocks → `ImageFakeCache` / `ImageFakeLoader`; `setProgressImageBlock:` → the load context's `wantsPreviews`; `cancelImageDownloadForIdentifier:@0` → cancellation of load #0's task; ids @0/@1 → first/second recorded load; `verifyWithDelay:` → polling |
| ASNetworkImageNodeTests.testThatAnimatedImageClearedCorrectlyOnChangeURL | NetworkImageNodeTests.animatedImageClearedCorrectlyOnChangeURL | ported | `ASTestAnimatedImage` → `ImageFakeAnimatedImage` |
| ASNetworkImageNodeTests.testThatSettingAnImageWillStayForEnteringAndExitingPreloadState | NetworkImageNodeTests.settingAnImageWillStayForEnteringAndExitingPreloadState | ported | |
| ASNetworkImageNodeTests.testThatSettingADefaultImageWillStayForEnteringAndExitingPreloadState | NetworkImageNodeTests.settingADefaultImageWillStayForEnteringAndExitingPreloadState | ported | |
| ASMultiplexImageNodeTests.testDataSourceImageMethod | MultiplexImageNodeTests.dataSourceImageMethod | adapted | strict OCMock mocks → recording fakes; "loaded immediately" → awaited (data source is @MainActor, loading runs in a task); strictness → asserts no URL/cache/download calls |
| ASMultiplexImageNodeTests.testDataSourceURLMethod | MultiplexImageNodeTests.dataSourceURLMethod | adapted | as above; upstream's BUG double `imageForImageIdentifier:` call tolerated, not required |
| ASMultiplexImageNodeTests.testAddLowerQualityImageIdentifier | MultiplexImageNodeTests.addLowerQualityImageIdentifier | adapted | awaited; BUG second high-res call tolerated; asserts low-res never asked, no URL/cache/download |
| ASMultiplexImageNodeTests.testAddHigherQualityImageIdentifier | MultiplexImageNodeTests.addHigherQualityImageIdentifier | adapted | awaited; data-source calls exactly [low, high] |
| ASMultiplexImageNodeTests.testIntermediateImageDownloading | MultiplexImageNodeTests.intermediateImageDownloading | adapted | ordered mock expectations → first five image calls == identifiers best-first (BUG extra call tolerated); waits for the worst identifier to load |
| ASMultiplexImageNodeTests.testUncachedDownload | MultiplexImageNodeTests.uncachedDownload | adapted | block-based cache/downloader mocks → `ImageFakeCache` miss + `ImageFakeLoader(.respond([.progress(0.5)], response))`; request checked for URL, identifier option (upstream: `shouldRetry: YES`, now the node's `retryPolicy`), `.preload` priority; ordered delegate expectations → recorded delegate events (display events filtered out) |
| ASMultiplexImageNodeTests.testThatSettingAnImageExternallyWillThrow | — | dropped | asserted an ObjC exception; Kime traps (programming error), which needs an exit test — unavailable on the simulator |
| ASBasicImageDownloaderTests.testAsynchronouslyDownloadTheSameURLTwice | BasicImageDownloaderTests.asynchronouslyDownloadTheSameURLTwice | adapted | two completion blocks + expectations → two concurrent `image(for:)` calls (file URL of logo-square.png) that must both complete; 30 s timeout → `.timeLimit(.minutes(1))` |
| ASBasicImageDownloaderContextTests.testContextCreation | BasicImageDownloaderContextTests.contextCreation | adapted | class-level `contextForURL:` → per-downloader `context(for:)` |
| ASBasicImageDownloaderContextTests.testContextInvalidation | BasicImageDownloaderContextTests.contextInvalidation | adapted | per-downloader context |
| ASBasicImageDownloaderContextTests.testAsyncContextInvalidation | BasicImageDownloaderContextTests.asyncContextInvalidation | adapted | commented out upstream (unreliable, AsyncDisplayKit#459): translated and `.disabled`; dispatch_async → `Task.detached` |
| ASBasicImageDownloaderContextTests.testContextSessionCanceled | BasicImageDownloaderContextTests.contextSessionCanceled | adapted | OCMock NSURLSessionTask → recording `DownloadTaskCancelling` fake (kept alive: the context holds it weakly) |
| ASPhotosFrameworkImageRequestTests.testThatConvertingToURLWorks | PhotosFrameworkImageRequestTests.convertingToURLWorks | ported | |
| ASPhotosFrameworkImageRequestTests.testThatParsingFromURLWorks | PhotosFrameworkImageRequestTests.parsingFromURLWorks | ported | |
| ASPhotosFrameworkImageRequestTests.testThatCopyingWorks | PhotosFrameworkImageRequestTests.copyingWorks | adapted | NSCopying → value copy |
| UIImage_ASConvenienceTests.testRoundedPartial | UIImageConvenienceTests.roundedPartial | ported | `UIImage.resizableRoundedImage(…)` |
| UIImage_ASConvenienceTests.testRoundedAllCorners | UIImageConvenienceTests.roundedAllCorners | ported | |
| UIImage_ASConvenienceTests.testRoundedBorderless | UIImageConvenienceTests.roundedBorderless | ported | |
| — | ImageLoaderProtocolTests (16 tests) | new | loader / cache / animated-image contract: `image(for:)` returns the response or rethrows, cancelling the awaiting task cancels the load, a handle cancels exactly once and keeps the first resume wish, a finished load is not cancelled, progress clamped and non-decreasing, previews only while wanted, priority handler gets the current priority then each change, a priority set before the loader registers is the one delivered, task priority per load priority, cache and animated-image defaults, retry policies (none, exponential backoff, transient errors), default providers |
| — | BasicImageDownloaderURLProtocolTests (18 tests) | new | `BasicImageDownloader` against `ImageStubURLProtocol` in `protocolClasses`: decoding of logo-square.png (source `.network`, data size), HTTP 404 → `.httpStatus(404)`, undecodable data → `.undecodableData`, progress through the handle, cancelling the handle or the awaiting task reaches `stopLoading` and removes the context, two loads share one session task, two sizes of one URL share one download and decode at their own buckets, cancelling one of two keeps the task, priority mapping, priority on the session task and changed through the handle (also right after start), fill / fit downsampling at the request's scale, no enlarging, `URLCache` hit → `.diskCache`, `file:` → `.file`, animated GIF → `ImageIOAnimatedImage` with frames at the target size |
| — | NetworkImageNodeCancellationTests (7 tests) | new | in-flight load cancelled exactly once on exiting preload (with resume data; the node is range-managed, see group I open issues), on URL change (exactly once, not resumable) and URL → nil, on deinit (load task must not retain the node); `loadImage(from:)` caller cancellation → CancellationError, returns the image, rethrows load errors |
| — | NetworkImageNodeRequestTests (19 tests) | new | the node's size, scale and content mode reach the loader and the cache key; `.center` asks for the whole image; two sizes of one URL are two cache entries and a third node is served at its size from memory; source per path (loader's own, asynchronous cache, synchronous memory hit, file); a priority change right after the load starts reaches the loader; priority follows the interface state; retry policy (transient failures retried, `.none` and 404 final, custom policy sees each attempt, cancelling during the wait stops); `requestModifier`; `shouldCacheImage` → `allowsCaching`, nothing stored; store and clear by request; growing node loads a larger bucket keeping the image; animated memory hit plays and is reported as animated; animated loader response plays |
| — | MultiplexImageNodeRequestTests (3 tests) | new | multiplex request carries size, scale, content mode, identifier (not in the cache key) and modifier options, stored by request; priority follows the interface state right after the load starts; retry policy |
| — | ImageNodeAnimatedPlaybackTests (9 tests) | new | playback never asks for a frame on the main thread and holds on an undecoded frame; frames decoded ahead in playback order and not again when they fit; bounded window (eviction, wrap-around); loops at the last frame (four 0.25 s frames); frame index at or past the end is the last frame (regression for upstream's `frameCount`); loop count stops on the last frame; failed frames skipped; a new animated image resets playback and the buffer; pausing stops decoding |
| — | MultiplexImageNodeCancellationTests (7 tests) | new | in-flight load cancelled on exiting preload (range-managed node), on identifier change (exactly once), on `reloadImageIdentifierSources()`, on deinit; `loadImages()` caller cancellation → CancellationError and returns the loaded identifier; `ImageIdentifier` equality/hashing |
| — | ImageNodeConcurrentMeasurementTests (4 tests) | new | detached tasks measure (`layoutThatFits` / `calculateSizeThatFits`) and read/write image properties of ImageNodes / NetworkImageNodes while main loads views/layers; sizes = `image.size` in points (upstream `calculateSizeThatFits:`), unloaded network node = `defaultImage` size |

### Group T (text)

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASTextNodeTests.testAllocASTextNode | TextNodeTests.allocTextKitTextNode | ported | Upstream ASTextNode (experiments reset in setUp) = Kime `TextKitTextNode`; checks the dynamic type. |
| ASTextNodeTests.testTruncation | TextNodeTests.truncation | ported | `shouldTruncate(for:)` + `isTruncated`. |
| ASTextNodeTests.testSettingTruncationMessage | TextNodeTests.settingTruncationMessage | ported | `AttributedText` equality = `isEqualToAttributedString:`. |
| ASTextNodeTests.testSettingAdditionalTruncationMessage | TextNodeTests.settingAdditionalTruncationMessage | ported | |
| ASTextNodeTests.testCalculatedSizeIsGreaterThanOrEqualToConstrainedSize | TextNodeTests.calculatedSizeIsLessThanOrEqualToConstrainedSize | ported | Renamed to what it asserts (≤). |
| ASTextNodeTests.testRecalculationOfSizeIsSameAsOriginallyCalculatedSize | TextNodeTests.recalculationOfSizeIsSameAsOriginallyCalculatedSize | ported | Tolerance 4. |
| ASTextNodeTests.testRecalculationOfSizeIsSameAsOriginallyCalculatedFloatingPointSize | TextNodeTests.recalculationOfSizeIsSameAsOriginallyCalculatedFloatingPointSize | ported | Tolerance 11. |
| ASTextNodeTests.testMeasureWithZeroSizeAndPlaceholder | TextNodeTests.measureWithZeroSizeAndPlaceholder | ported | XCTAssertNoThrow → plain calls (a trap fails the test). |
| ASTextNodeTests.testAccessibility | TextNodeTests.accessibility | ported | |
| ASTextNodeTests.testRespectingAccessibilitySetting | TextNodeTests.respectingAccessibilitySetting | ported | |
| ASTextNodeTests.testLinkAttribute | TextNodeTests.linkAttribute | ported | `linkAttribute(at:)` returns a `TextLinkHit` instead of out-parameters. |
| ASTextNodeTests.testTapNotOnALinkAttribute | TextNodeTests.tapNotOnALinkAttribute | adapted | Upstream checked nil name/value and a `{NSNotFound, 0}` range; Kime returns no hit (nil). OCMock-free recorder delegate. |
| ASTextNodeTests.testSettingExclusionPaths | TextNodeTests.settingExclusionPaths | adapted | `UIBezierPath` array → `[TextPath]` (Sendable value), compared with `==`. |
| ASTextNodeTests.testAddingExclusionPathsShouldInvalidateAndIncreaseTheSize | TextNodeTests.addingExclusionPathsShouldInvalidateAndIncreaseTheSize | ported | |
| ASTextNodeTests.testEmptyStringSize | TextNodeTests.emptyStringSize | ported | `ASIsCGSizeValidForSize` → KimeLayout's package `isValidForSize`. |
| ASTextNodeTests.testThatTheExperimentWorksCorrectly | — | dropped | Checked that `ASExperimentalTextNode` swizzled ASTextNode (and subclasses' superclass) to ASTextNode2 at allocation. Kime has two separate classes and no allocation-time class swap. |
| ASTextNodeTests.testTextNodeSwitchWorksInMultiThreadEnvironment | TextNodeTests.textNodeSubclassesCanBeCreatedConcurrently | adapted | No class switch: 20 concurrent child tasks create a second-level subclass of `TextNode` (what the experiment produced); all are created and are `TextNode`s. |
| ASTextNodeTests.testTextNodeSwitchWorksInMultiThreadEnvironment2 | TextNodeTests.textNodeSubclassesCanBeCreatedOnManyThreads | adapted | Same on 20 explicit threads (`runOnNewThreads`), collected in a `CallRecorder` instead of an NSLock-guarded array. |
| ASTextNode2Tests.testTruncation | TextNode2Tests.truncation | ported | Upstream ASTextNode2 = Kime `TextNode`. |
| ASTextNode2Tests.testAccessibility | TextNode2Tests.accessibility | ported | Includes `defaultAccessibilityTraits` / `defaultAccessibilityLabel`. |
| ASTextNode2Tests.testRespectingAccessibilitySetting | TextNode2Tests.respectingAccessibilitySetting | ported | |
| ASTextNode2Tests.testSupportsLayerBacking | TextNode2Tests.supportsLayerBacking | ported | |
| ASTextNode2Tests.testEmptyStringSize | TextNode2Tests.emptyStringSize | ported | |
| ASTextNodeSnapshotTests.testTextContainerInset | TextNodeSnapshotTests.textContainerInset | ported | `TextKitTextNode` (default config upstream = TextKit ASTextNode). |
| ASTextNodeSnapshotTests.testTextContainerInsetIsIncludedWithSmallerConstrainedSize | TextNodeSnapshotTests.textContainerInsetIsIncludedWithSmallerConstrainedSize | adapted | `layer.as_allowsHighlightDrawing = YES` on a plain UIView → `TextTestHighlightHostView` (layer adopts `HighlightOverlayHost`). |
| ASTextNodeSnapshotTests.testTextContainerInsetHighlight | TextNodeSnapshotTests.textContainerInsetHighlight | adapted | Same highlight-host substitution. |
| ASTextNodeSnapshotTests.DISABLED_testThatFastPathTruncationWorks | TextNodeSnapshotTests.thatFastPathTruncationWorks | ported | `.disabled` (upstream: fast path disabled; no reference image). |
| ASTextNodeSnapshotTests.testThatSlowPathTruncationWorks | TextNodeSnapshotTests.thatSlowPathTruncationWorks | ported | Empty `TextPath` exclusion path triggers the slow path. |
| ASTextNodeSnapshotTests.testShadowing | TextNodeSnapshotTests.shadowing | ported | The node overrides the four shadow properties (now open in KimeDisplay) and the renderer draws the shadow. |
| ASTextNodeSnapshotTests.DISABLED_testThatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode | TextNodeSnapshotTests.thatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode | ported | `.disabled` (upstream issue #822; no reference image). |
| ASTextNodeSnapshotTests.testFontPointSizeScaling | TextNodeSnapshotTests.fontPointSizeScaling | ported | |
| ASTextNodeSnapshotTests.testUIGraphicsRendererDrawingExperiment | TextNodeSnapshotTests.uiGraphicsRendererDrawingExperiment | adapted | `ASExperimentalDrawingGlobal` switch removed (Kime always draws with UIGraphicsImageRenderer); same body and reference image. |
| ASTextNodeSnapshotTests.testTintColorHierarchyChange | TextNodeSnapshotTests.tintColorHierarchyChange | ported | Identifiers green_/red_tint_from_parent. |
| ASTextNodeSnapshotTests.testUserInterfaceStyleSnapshotTesting | TextNodeSnapshotTests.userInterfaceStyleSnapshotTesting | ported | `primitiveTraitCollection` → `traitCollection`; restores `UITraitCollection.current` afterwards. |
| ASTextNodeSnapshotTests.testUserInterfaceStyleSnapshotTestingTintColor | TextNodeSnapshotTests.userInterfaceStyleSnapshotTestingTintColor | ported | |
| ASTextNode2SnapshotTests.testTextContainerInset_ASTextNode2 | TextNode2SnapshotTests.textContainerInset | ported | `TextNode` created directly instead of via the experiment switch. |
| ASTextNode2SnapshotTests.testTextTruncationModes_ASTextNode2 | TextNode2SnapshotTests.textTruncationModes | ported | 20 configs (0–3 lines × 5 modes); FBSnapshot overall tolerance 0.01, per-pixel 0. |
| ASTextNode2SnapshotTests.testTextContainerInsetIsIncludedWithSmallerConstrainedSize_ASTextNode2 | TextNode2SnapshotTests.textContainerInsetIsIncludedWithSmallerConstrainedSize | adapted | Highlight-host substitution as above. |
| ASTextNode2SnapshotTests.testTextContainerInsetHighlight_ASTextNode2 | TextNode2SnapshotTests.textContainerInsetHighlight | adapted | Highlight-host substitution as above. |
| ASTextNode2SnapshotTests.DISABLED_testThatFastPathTruncationWorks_ASTextNode2 | TextNode2SnapshotTests.thatFastPathTruncationWorks | ported | `.disabled` (upstream disabled; no reference image). |
| ASTextNode2SnapshotTests.testThatSlowPathTruncationWorks_ASTextNode2 | TextNode2SnapshotTests.thatSlowPathTruncationWorks | ported | |
| ASTextNode2SnapshotTests.testShadowing_ASTextNode2 | TextNode2SnapshotTests.shadowing | ported | The node overrides the four shadow properties and draws an `NSShadow`, as upstream. |
| ASTextNode2SnapshotTests.DISABLED_testThatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode_ASTextNode2 | TextNode2SnapshotTests.thatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode | ported | `.disabled` (upstream issue #822; no reference image). |
| ASTextNode2SnapshotTests.testThatDefaultTruncationTokenAttributesAreInheritedFromTextWhenTruncated_ASTextNode2 | TextNode2SnapshotTests.thatDefaultTruncationTokenAttributesAreInheritedFromTextWhenTruncated | ported | |
| ASTextNode2SnapshotTests.testTextTintColor_ASTextNode2 | TextNode2SnapshotTests.textTintColor | ported | |
| ASTextNode2SnapshotTests.testTintColorHierarchyChange | TextNode2SnapshotTests.tintColorHierarchyChange | ported | |
| ASEditableTextNodeTests.testAllocASEditableTextNode | EditableTextNodeTests.allocEditableTextNode | ported | |
| ASEditableTextNodeTests.testUITextInputTraitDefaults | EditableTextNodeTests.textInputTraitDefaults | ported | |
| ASEditableTextNodeTests.testUITextInputTraitsSetTraitsBeforeViewLoaded | EditableTextNodeTests.textInputTraitsSetBeforeViewLoaded | ported | |
| ASEditableTextNodeTests.testUITextInputTraitsChangeTraitAfterViewLoaded | EditableTextNodeTests.textInputTraitsChangedAfterViewLoaded | ported | |
| ASEditableTextNodeTests.testCalculatedSizeIsGreaterThanOrEqualToConstrainedSize | EditableTextNodeTests.calculatedSizeIsLessThanOrEqualToConstrainedSize | ported | |
| ASEditableTextNodeTests.testRecalculationOfSizeIsSameAsOriginallyCalculatedSize | EditableTextNodeTests.recalculationOfSizeIsSameAsOriginallyCalculatedSize | ported | |
| ASEditableTextNodeTests.testRecalculationOfSizeIsSameAsOriginallyCalculatedFloatingPointSize | EditableTextNodeTests.recalculationOfSizeIsSameAsOriginallyCalculatedFloatingPointSize | ported | |
| ASDisplayNodeTests.testResponderMethodsBehavior | EditableTextNodeTests.responderMethodsBehavior | adapted | moved from KimeDisplay (KimeDisplay.md § Tests). Upstream compared the window's private `firstResponder` with the text view and with nil; the test asks `textView.isFirstResponder`, `node.isFirstResponder` and the node view's own answer (`DisplayView.superIsFirstResponder`, bypassing the forwarding to the node) instead, then `node.view.isFirstResponder` after resigning |
| ASTextNodePerformanceTests.testPerformance_RealisticData | TextNodePerformanceTests.performanceRealisticData | adapted | Suite runs only when `KIME_PERF=1` (upstream did not run it in the test action; see Test changes). `ASPerformanceTestContext` → private `TextPerformanceContext` on `ContinuousClock`; `TextKitTextNode`. |
| ASTextNodePerformanceTests.testPerformance_TwoParagraphLatinNoTruncation | TextNodePerformanceTests.performanceTwoParagraphLatinNoTruncation | adapted | As above. |
| ASTextNodePerformanceTests.testPerformance_OneParagraphLatinWithTruncation | TextNodePerformanceTests.performanceOneParagraphLatinWithTruncation | adapted | As above. |
| ASTextNodePerformanceTests.testThatNotUsingAStringDrawingContextHasSimilarPerformanceToHavingOne | TextNodePerformanceTests.thatNotUsingAStringDrawingContextHasSimilarPerformanceToHavingOne | adapted | As above (UIKit-only cases). |
| ASTextNodePerformanceTests.testThatUIKitPrivateLayoutCachingIsAwesome | TextNodePerformanceTests.thatUIKitPrivateLayoutCachingIsAwesome | adapted | As above; keeps upstream's private `cachesLayout` KVC key. |
| ASStackLayoutSpecSnapshotTests.testBaselineAlignment | StackLayoutSpecBaselineSnapshotTests.baselineAlignment | adapted | Moved from KimeLayout. Upstream's helper built the baseline stack but then re-ran the horizontal/vertical alignment snapshots (copy-paste slip), so the baselineFirst/baselineLast references were never compared; this snapshots the baseline stack against them. `TextKitTextNode` (upstream ASTextNode); white background node as in upstream's `testStackLayoutSpec:` helper (Test changes). |
| ASStackLayoutSpecSnapshotTests.testNestedBaselineAlignments | StackLayoutSpecBaselineSnapshotTests.nestedBaselineAlignments | adapted | Moved from KimeLayout; rendered (not a frame tree) with `TextKitTextNode` (upstream ASTextNode); host node = upstream `ASTestNode`; white background node as in upstream's helper. |
| ASStackLayoutSpecSnapshotTests.testBaselineAlignmentWithSpaceBetween | StackLayoutSpecBaselineSnapshotTests.baselineAlignmentWithSpaceBetween | adapted | As above. |
| ASStackLayoutSpecSnapshotTests.testBaselineAlignmentWithStretchedItem | StackLayoutSpecBaselineSnapshotTests.baselineAlignmentWithStretchedItem | adapted | As above. |
| — | TextNodeLinkTests (9 tests × 2 engines) | new | `linkAttribute(at:)` inside/outside the link (points from `rects(for:)`), custom `linkAttributeNames`, `highlightRange` set/get and `highlightRects(for:)` within bounds (TextKit: within the cap-height padding, see Test changes), link tap → delegate `tappedLinkAttribute` (value, range, point) and highlight cleared, delegate `shouldHighlightLinkAttribute` = false suppresses highlight/tap/point(inside:) but not the public hit test, cancelled touch, truncation-token (additional message) tap, `passthroughNonlinkTouches` / `alwaysHandleTruncationTokenTap` point(inside:). Parameterized over `TextNode` and `TextKitTextNode`. |
| — | TextNodeConcurrentMeasurementTests (3 tests × 2 engines) | new | Detached tasks set text on and measure their own nodes while main loads/lays out/displays them (equal texts measure equally, and equal to a fresh node on main); 8 tasks measure one shared node (one size); a writer task sets text while readers measure and main displays (no crash, last text wins). Both engines. |

### Group V (video and map)

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASVideoNodeTests.testOnPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnode | VideoNodeTests.onPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnode | ported | No assertions upstream. `setInterfaceState(.preload)` + `waitForCATransactionQueue()`; asset is an `AVURLAsset` on a file URL that does not exist |
| ASVideoNodeTests.testOnPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnodeWithUrl | VideoNodeTests.onPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnodeWithUrl | ported | No assertions upstream. `AVAsset assetWithURL:` → `AVURLAsset(url:)` (file URL) |
| ASVideoNodeTests.testOnPauseSpinnerIsPausedIfPresent | VideoNodeTests.onPauseSpinnerIsPausedIfPresent | ported | No assertions upstream |
| ASVideoNodeTests.testOnPauseSpinnerIsPausedIfPresentWithURL | VideoNodeTests.onPauseSpinnerIsPausedIfPresentWithURL | ported | No assertions upstream |
| ASVideoNodeTests.testOnVideoReadySpinnerIsStoppedAndRemoved | VideoNodeTests.onVideoReadySpinnerIsStoppedAndRemoved | adapted | No assertions upstream. Direct `observeValueForKeyPath:@"status"` → `handleItemStatusChange(.readyToPlay)` |
| ASVideoNodeTests.testOnVideoReadySpinnerIsStoppedAndRemovedWithURL | VideoNodeTests.onVideoReadySpinnerIsStoppedAndRemovedWithURL | adapted | As above |
| ASVideoNodeTests.testPlayerDefaultsToNil | VideoNodeTests.playerDefaultsToNil | ported | |
| ASVideoNodeTests.testPlayerDefaultsToNilWithURL | VideoNodeTests.playerDefaultsToNilWithURL | ported | |
| ASVideoNodeTests.testPlayerIsCreatedAsynchronouslyInPreload | VideoNodeTests.playerIsCreatedAsynchronouslyInPreload | adapted | `isPlayable` stub → `assetPlayability = { _ in true }`; `expect … andForwardToRealObject prepareToPlayAsset:withKeys:` + `verifyWithDelay:1` → `VideoTestPrepareRecordingNode` (records then calls super) + `waitUntil(timeout: 1)` |
| ASVideoNodeTests.testPlayerIsCreatedAsynchronouslyInPreloadWithURL | VideoNodeTests.playerIsCreatedAsynchronouslyInPreloadWithURL | adapted | As above |
| ASVideoNodeTests.testPlayerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlaying | VideoNodeTests.playerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlaying | adapted | Upstream called `-didLoad` directly; here the node is loaded (`_ = layer`), which calls `didLoad()` |
| ASVideoNodeTests.testPlayerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlayingWithURL | VideoNodeTests.playerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlayingWithURL | adapted | As above |
| ASVideoNodeTests.testPlayerLayerNodeIsNotAddedIfVisibleButShouldNotBePlaying | VideoNodeTests.playerLayerNodeIsNotAddedIfVisibleButShouldNotBePlaying | ported | `setInterfaceState` + `waitForCATransactionQueue()` |
| ASVideoNodeTests.testPlayerLayerNodeIsNotAddedIfVisibleButShouldNotBePlayingWithUrl | VideoNodeTests.playerLayerNodeIsNotAddedIfVisibleButShouldNotBePlayingWithUrl | ported | |
| ASVideoNodeTests.testVideoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplay | VideoNodeTests.videoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplay | ported | `playerNode` set to `DisplayNode(layerBlock: { AVPlayerLayer() })` |
| ASVideoNodeTests.testVideoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplayWithURL | VideoNodeTests.videoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplayWithURL | ported | |
| ASVideoNodeTests.testVideoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLater | VideoNodeTests.videoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLater | ported | Calls `interfaceStateDidChange(_:from:)` directly, as upstream |
| ASVideoNodeTests.testVideoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLaterWithURL | VideoNodeTests.videoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLaterWithURL | ported | |
| ASVideoNodeTests.testVideoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBack | VideoNodeTests.videoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBack | ported | |
| ASVideoNodeTests.testVideoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBackWithURL | VideoNodeTests.videoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBackWithURL | ported | |
| ASVideoNodeTests.testMutingShouldMutePlayer | VideoNodeTests.mutingShouldMutePlayer | ported | `setPlayer:` → internal `setPlayer(_:)` |
| ASVideoNodeTests.testUnMutingShouldUnMutePlayer | VideoNodeTests.unMutingShouldUnMutePlayer | ported | |
| ASVideoNodeTests.testVideoThatDoesNotAutorepeatsShouldPauseOnPlaybackEnd | VideoNodeTests.videoThatDoesNotAutorepeatsShouldPauseOnPlaybackEnd | adapted | Notifications are observed by a main-actor task, so after posting the test waits for the delegate's `videoDidPlayToEnd` (a recording `VideoTestNodeDelegate`) before the upstream assertions |
| ASVideoNodeTests.testVideoThatAutorepeatsShouldRepeatOnPlaybackEnd | VideoNodeTests.videoThatAutorepeatsShouldRepeatOnPlaybackEnd | adapted | As above |
| ASVideoNodeTests.testVideoResumedWhenBufferIsLikelyToKeepUp | VideoNodeTests.videoResumedWhenBufferIsLikelyToKeepUp | adapted | `observeValueForKeyPath:@"playbackLikelyToKeepUp"` → `handlePlaybackLikelyToKeepUpChange(true)`; `ASCATransactionQueueWait` → `waitForCATransactionQueue()` |
| ASVideoNodeTests.testSettingVideoGravityChangesPlaceholderContentMode | VideoNodeTests.settingVideoGravityChangesPlaceholderContentMode | ported | `setVideoPlaceholderImage:` → internal `setVideoPlaceholderImage(_:)` |
| ASVideoNodeTests.testChangingAssetsChangesPlaceholderImage | VideoNodeTests.changingAssetsChangesPlaceholderImage | ported | |
| ASVideoNodeTests.testClearingPreloadedContentShouldClearAssetData | VideoNodeTests.clearingPreloadedContentShouldClearAssetData | adapted | Recording subclass + playability seam, as in playerIsCreatedAsynchronouslyInPreload |
| ASVideoNodeTests.testDelegateProperlySetForClassHierarchy | VideoNodeTests.delegateProperlySetForClassHierarchy | adapted | `conformsToProtocol:` → `is any VideoNodeDelegate` (the property is typed `any NetworkImageNodeDelegate`, so that check is implied by the type); identity checks through `VideoNode` and `NetworkImageNode` |
| — | VideoNodeAsyncTests (14 tests) | new | `playerStates` (current state first, changes in order, unchanged state skipped, independent streams, finishes on deinit, `.finished` on the end notification); `playWhenReady()` (returns on `.playing`, immediately if already playing, `CancellationError` on task cancellation and pauses, throws on failure); `AVPlayerItem.didPlayToEndTimeNotification` (pause vs autorepeat, other item ignored, ignored after exit from preload) |
| — | VideoPlayerNodeTests (24 tests) | new | `controlStateTransition(from:to:)` for all 64 state pairs (upstream `videoNode:willChangePlayerState:toState:`); control updates applied on video node state change; `defaultTimeString(for:type:)` (upstream format: "00:05", "1:02:03", no prefix, "00:00" when invalid); default/needed/custom controls and `controlsForLayoutSpec` order; `controlsDisabled` before/after load; default layout frames (video fills bounds, control bar at bottom) and applied frames; delegate custom layout; property forwarding to `videoNode`; pending asset applied on preload; `init(asset:videoComposition:audioMix:)`; delegate forwarding (willChange, shouldChange veto of `play()`, didPlayToEnd) |
| — | MapNodeTests (27 tests) | new | Fake `MapSnapshotting` (no tiles): defaults; snapshot on entering preload at the measured size; no snapshot at zero size or when live; exit from preload cancels and clears the image; region/option changes re-snapshot (and cancel the one in flight); `takeSnapshot()` result, coordinates and cancellation; static annotation image provider called per annotation; `region(fitting:)` (none, one, two, several coordinates); `.zoomed` / `.ignored` annotations; live map creation/removal before and after load, options and annotations applied, `mapDelegate`, `supportsLayerBacking`, map view sized in layout, removed on exit from preload |

### Test helpers

Each group keeps its helpers in its own test directory, because KimeUITestSupport and
KimeTestSupport are outside this pass's owned paths. Nothing was added to the shared support targets.

**Group C (controls)**

- `Tests/KimeNodesTests/Control/ControlTestSupport.swift` (group C only):
  - `ControlTestReceiverController` and subclasses `ControlTestActionController` (also logs first/second/third for ordering), `ControlTestActionSenderController`, `ControlTestActionSenderEventController`, `ControlTestGestureController`: upstream receiver controllers, as main-actor UIViewController subclasses with `@objc` methods (UIViewController rather than plain NSObject so nil-target actions find them on the responder chain, as upstream).
  - `ControlTestTouch`: a `UITouch` subclass with a fixed location and tap count. Faking UITouch works (overriding `location(in:)`, `previousLocation(in:)`, `tapCount`), so the touch-tracking tests call `touchesBegan/Moved/Ended/Cancelled` directly on the node.
  - `ControlTestTrackingNode`: ControlNode subclass recording `beginTracking`/`endTracking`, optionally refusing to begin.
  - `controlTestRecord`, `controlTestTouchEvents`, `controlTestLoadedNode`, `controlTestLogoImage`.
- No source changes.
- Upstream count note: ASScrollNodeTests has 9 methods including `disable_…KeepChildSize` (the brief's count of 8 excludes it); all 9 are translated.

**Group I (images)**

- `Tests/KimeNodesTests/Image/ImageTestSupport.swift` (group-local helpers):
  - `ImageTestImages` — logo-square / logo-square-black fixtures, PNG data, solid-colour images.
  - `imageEventually(timeout:_:)` — nonisolated async polling for conditions observed through fakes.
  - `ImageFakeLoader` — Sendable `ImageLoader` fake (Mutex state): behaviours `.hang` / `.respond(events, response)` / `.fail` (per request and index), an ordered log of starts, priorities delivered to the context's handler, cancellations (observed with `withTaskCancellationHandler`, with the resume wish) and finishes, and `report` / `finish` / `fail` to drive hanging loads.
  - `ImageMinimalLoader`, `ImageMinimalCache` — implement only required members (observe protocol defaults).
  - `ImageFakeCache` — recording `ImageCache` keyed by `ImageRequest.cacheKey`: asynchronous and memory responses, optional keeping of stored responses, optional "hang until cancelled" lookup.
  - `ImageFakeAnimatedImage` — upstream `ASTestAnimatedImage`, with distinct 1 x 1 frames decoded asynchronously, a record of every frame request and whether it ran on the main thread, and optional holding of frames until released.
  - `ImageFakeMultiplexDataSource`, `ImageFakeMultiplexDelegate` — @MainActor recorders.
  - `ImageStubURLProtocol` — `URLProtocol` subclass with NO stored state; responses and records live in a `private static let registry = Mutex<[URL: Entry]>` keyed by per-test unique URLs. No unsafe annotation was needed (URLProtocol is not Sendable in the SDK, so a plain subclass is fine; `startLoading` delivers synchronously; a "gate" makes `startLoading` poll the registry so concurrent requests can join one task).
  - `Data.imageTestChunks(_:)`.
- No source changes.

**Group T (text)**

- `Tests/KimeNodesTests/Text/TextTestSupport.swift` (group-local, internal): `TextTestEngine` (CoreText/TextKit node factory, used as test arguments), `textTestLoremIpsum(didotSmallCaps:)` (upstream setUp text), `textTestSizesEqual(_:_:within:)` (upstream `CGSizeEqualToSizeWithIn`), `textTestIsValidForSize` (uses KimeLayout's package `isValidForSize`), `textTestRange`, `TextTestHighlightHostLayer` / `TextTestHighlightHostView` (replace `as_allowsHighlightDrawing` on a plain UIView), `TextTestTouch` (UITouch subclass with a fixed `location(in:)`, to drive `touchesBegan/Ended` without synthesising events), `TextTestLinkDelegate` (recorder for `TextNodeDelegate`, replaces `ASTextNodeTestDelegate`), `expectTextSnapshot` overloads (node / comparison / node under a user-interface style).
- File-private helpers: `TextPerformanceContext` (ASPerformanceTestContext on ContinuousClock) in TextNodePerformanceTests.swift; `BaselineSnapshotHostNode` (upstream ASLayoutSpecSnapshotTestsHelper's `ASTestNode`) in StackLayoutSpecBaselineSnapshotTests.swift; `TextNode2LineBreakConfig` (upstream `LineBreakConfig`) in TextNode2SnapshotTests.swift; `TextNodeTestsSubclass` / `TextNodeTestsSecondSubclass` in TextNodeTests.swift.
- Naming: suites follow the upstream file names, so `TextNodeTests` / `TextNodeSnapshotTests` test `TextKitTextNode` (upstream ASTextNode) and `TextNode2Tests` / `TextNode2SnapshotTests` test Kime's `TextNode` (upstream ASTextNode2). Each file's header says so.
- Implementation pass: `verifyStackLayoutSpec` (upstream `testStackLayoutSpec:sizeRange:subnodes:identifier:`) added to StackLayoutSpecBaselineSnapshotTests.swift; see Test changes.

**Group V (video and map)**

- `Tests/KimeNodesTests/Video/VideoTestSupport.swift`: `VideoTestURLs` (file URLs that do not exist, standing in for upstream's "firstURL"/"secondURL"/"testURL"), `videoTestRequestedKeys`, `videoTestAllPlayerStates`, `VideoTestPrepareRecordingNode` (`@testable` subclass overriding `prepareToPlay(asset:keys:)`, replaces the OCMock partial mock), `VideoTestNodeDelegate`, `VideoTestDefaultsPlayerDelegate`, `VideoTestPlayerDelegate`, `videoTestFrame(of:in:)` (an element's frame in a layout tree), `videoTestSubnodes(of:contain:)`.
- `Tests/KimeNodesTests/Map/MapNodeTests.swift` defines `MapTestSnapshotter` (fake `MapSnapshotting`: records requests, can block until cancelled, counts cancellations and completions, returns a solid image of `options.size`), `MapTestCoordinate`, `MapTestMapDelegate`.
- No source changes.
- `setInterfaceState(_:)` (package) is followed by `waitForCATransactionQueue()`, as in the KimeDisplay tests. `@testable import KimeDisplay` was not needed.
- Implementation pass: `Tests/KimeNodesTests/Video/VideoTestInertAsset.swift` (`videoTestInertAsset(_:)`, `VideoTestInertResourceLoader`) and `Tests/KimeNodesTests/Map/MapTestMapKitKeepAlive.swift`; see Test changes.

## Test changes

**Benchmarks (on-device performance)**

- `TextNodePerformanceTests`: `@Suite(.disabled("upstream skipped: performance measurement"))` became
  `@Suite(.enabled(if: ProcessInfo.processInfo.environment["KIME_PERF"] == "1"))`, so the suite can be
  run on demand (xcodebuild forwards `TEST_RUNNER_KIME_PERF=1`). Assertions unchanged. SwiftPM test
  targets cannot run on a device, so `Benchmarks/` hosts the unchanged file in its `KimeNodesPerf`
  target (`BENCH_TEXT_PERF=2 scripts/bench.sh`). Results on an iPhone Air, iOS 27.2.1, Release with
  testability: `performanceTwoParagraphLatinNoTruncation`,
  `thatNotUsingAStringDrawingContextHasSimilarPerformanceToHavingOne` and
  `thatUIKitPrivateLayoutCachingIsAwesome` pass; `performanceOneParagraphLatinWithTruncation` fails
  its range: relative performance 0.49, expected 0.1...0.3 (the TextKit node is relatively faster
  than upstream measured); `performanceRealisticData` fails before measuring: `NSKeyedUnarchiver`
  rejects `AttributedStringsFixture0.plist` ("value for key (NSAttributes) contains too many nested
  (NSDictionary)s"). Ranges not loosened. Details in `Docs/Porting/BENCHMARKS.md`.
- Performance pass (perf-text), approved by the coordinator:
  - `performanceOneParagraphLatinWithTruncation`: the upper bound is widened from 0.3 to 0.7. The
    lower bound is unchanged. The relative performance is UIKit time / node time, so higher means
    faster. Kime's `TextKitTextNode` measures 0.49-0.50 on the device, i.e. about 2x UIKit, where
    upstream expected 3.3-10x. The test failed because the node is faster than upstream's
    expectation, not slower. `TextKitTailTruncater` is a faithful port.
  - `performanceRealisticData`: the fixture loads with a non-secure `NSKeyedUnarchiver`
    (`requiresSecureCoding = false`). On iOS 27 the secure decoder rejects the fixture's nesting
    depth. The test passes on the device.

**Group T (text)**

- `StackLayoutSpecBaselineSnapshotTests`: the translation skipped upstream's
  `testStackLayoutSpec:sizeRange:subnodes:identifier:`, which puts the stack in front of a white
  background node (`ASBackgroundLayoutSpec` with `ASDisplayNodeWithBackgroundColor(whiteColor)`).
  Evidence: the reference images are opaque white where no node draws, and the snapshots were
  transparent there (40307 of 64800 pixels differed in testBaselineAlignmentWithSpaceBetween). Added
  `verifyStackLayoutSpec`, which does the same.
- `StackLayoutSpecBaselineSnapshotTests.baselineDefaultTextNodes()` creates `TextKitTextNode`s
  (upstream's ASTextNode), as the spec pass planned if `TextNode` did not match. With `TextNode` the
  text measures 2 px (at 3x) shorter (size mismatches 450x107 vs 450x109, 450x90 vs 450x92, 450x390 vs
  450x392), and the two same-size images differ in 7451 and 7800 of 64800 pixels. All four match with
  `TextKitTextNode`.
- `TextNodeLinkTests.highlightRangeAndRects`: highlight rects of `TextKitTextNode` may extend
  1.3 × descent beyond the cap height (upstream `ASTextKitRendererTextCapHeightPadding`, ported
  unchanged in KimeText). For a 17 pt system font that is 22.6 pt for a 20.3 pt line, so the rect
  started at y = −1.12, past the test's −1 pt slack. The vertical slack is now
  `max(1, 1.3 × |descender|)` for TextKit, and still 1 pt for `TextNode`.

**Image loading redesign (group I)**

The old protocols were replaced (see Design, Image loading); the image suites were adapted without
weakening an assertion:

- `ImageFakeDownloader` (stream fake) → `ImageFakeLoader`; `ImageFakeCache` is keyed by request.
  Where a test checked `setWantsProgressImages(_:for:)`, it checks the load context's
  `wantsPreviews`; where it checked stream termination, it checks the load task's cancellation, now
  also that it happened exactly once.
- `MultiplexImageNodeTests.uncachedDownload`: `request.shouldRetry` became the check that the request
  carries the identifier (retrying is the node's `retryPolicy`, tested separately).
- `ImageDownloaderProtocolTests` → `ImageLoaderProtocolTests`: the `UIImage` / `Data` container and
  `downloadEndedWithoutImage` tests went with the types; the stream-termination tests became handle
  and task cancellation tests.
- `BasicImageDownloaderURLProtocolTests`: `setPriority(_:for:)` → the handle's `priority`.
- `ImageNodeConcurrentMeasurementTests`: `shouldRetryImageDownload` writes → `retryPolicy` writes.
- `BasicImageDownloaderTests`: `ImageDownloadRequest(url:shouldRetry:)` → `ImageRequest(url:)`.

**Group V (video and map)**

- `MapNodeTests.exitPreload` (helper for `exitingPreloadRemovesLiveMap`, `exitingPreloadClearsImage`,
  `exitingPreloadCancelsSnapshot`) now calls `enterHierarchyState(.rangeManaged)` first. Evidence:
  `DisplayNode.setInterfaceState` calls `didExitPreloadState` only for range-managed nodes (as
  upstream). Without it, the three tests failed because the node never heard that it left the preload
  range. Group I made the same change. The assertions are unchanged.
- `VideoNodeTests.prepareVisiblePlayableNode` and `VideoNodeAsyncTests.preparePlayableNode` use
  `videoTestInertAsset(VideoTestURLs.first)` instead of `AVURLAsset(url: VideoTestURLs.first)`. That
  is the same path on a custom scheme, whose resource-loader requests are never answered. Evidence: the
  item of a file that does not exist fails about 2 ms after `play()`, and AVPlayer then sets its rate
  to 0. Logged in the failing run: rate 1.0 right after `seek(to: .zero)` and `play()` in the end
  handler, then a rate change to 0.0 with item status `.failed`, then `isPlaying` read 0.0.
  Upstream asserted `isPlaying` synchronously right after posting the notification. Kime handles the
  notification on a main-actor task (Design), so the assertion can come after the failure.
  `videoThatAutorepeatsShouldRepeatOnPlaybackEnd` and `didPlayToEndNotificationRepeatsWithAutorepeat`
  failed on most runs. The inert asset never loads or fails, and never touches the network. The
  assertions are unchanged.
- `MapNodeTests` keeps one `MKMapView` alive for the whole test process (`init()` calls
  `MapTestMapKitKeepAlive.ensure()`). Evidence: in the whole-module TSan run, VectorKit's teardown of
  its shared resources (`-[VKSharedResources dealloc]` → `TileGroupNotificationManager` destructor →
  `CFRelease`), which runs on main after the last map view is released, crashed with SEGV in all three
  runs. The crash killed whichever suite was running (`TextNodeConcurrentMeasurementTests`).
  The crash is inside MapKit, not in Kime code. With the keep-alive the teardown never runs.

Integrator, after the group V merge:

- `MultiplexImageNodeTests.uncachedDownload` waits for the delegate's `didFinishDownloading` event
  before checking the event sequence. Evidence: it failed about 1 run in 3. Kime's delegate is
  main-actor, so its calls are delivered after `loadedImageIdentifier` is set; upstream called the
  delegate synchronously in `_finishedLoadingImage:`, so the identifier and the events were set
  together. The asserted sequence is unchanged.

## Open issues

### For other modules and the integrator

- **Fixed in the performance pass: text set off main retained the node until the main queue
  drained.** `updateAccessibilityAfterTextChange` used to queue one main-queue block per off-main
  `attributedText` set. Now the update is recorded in the node's text state and applied when:
  - accessibility is read or written through the node (`accessibilityLabel`,
    `isAccessibilityElement`), or
  - the node is measured before it loads (round 2: so that loading, on main, usually has nothing
    left to write; `TextNodeMeasuredAccessibilityTests`), or
  - the node loads, or
  - for a loaded node, by one main-queue flush per batch of changes.
  Tests: `TextNodeDeferredAccessibilityTests`. One remaining gap, for the kernel:
  `accessibilityAttributedLabel` cannot be overridden. Before load, reading it right after an off-main
  text change returns the previous label until one of the triggers above runs. A label written
  through it before the flush wins, as upstream; the check is by value.
- **Round 2 (perf2-text): `TextNode` draws its measured layout** (`lastLayout`, now set by
  `calculateSizeThatFits`) when it is the layout the shared cache would return for the draw; the
  cache keeps 1,000 texts, so in long lists the measured layout was often evicted before the draw
  and the text laid out again. Each text node keeps its last layout alive. Tests:
  `TextNodeDrawnLayoutTests`.
- **Fixed: `AttributedStringsFixture0.plist` did not decode on iOS 27.2.1** with the secure
  unarchiver. The test now decodes it non-securely (see Test changes).

- **KimeDisplay: layer-backed hierarchy callbacks.** `ImageNodeTests` call `enterHierarchy()` /
  `exitHierarchy()` directly. KimeDisplay must route a layer-backed node's `kCAOnOrderIn` /
  `kCAOnOrderOut` actions to them, as upstream did through the layer delegate.
- **Integrator: KimeData dependency.** `ScrollDirection` lives in KimeData, which KimeNodes does not
  depend on. `ScrollNode.Directions` duplicates its bits. If KimeNodes gains a KimeData dependency in
  Package.swift, replace `ScrollNode.Directions` with `ScrollDirection`.
- **Integrator: missing fixture.** Upstream `Tests/TestAsset.xcassets/light-dark.imageset` (light.png,
  dark.png) was not copied into `Tests/KimeTestSupport/Fixtures`. `ImageNodeSnapshotTests.dynamicAssetImage`
  fails until it is copied to `Fixtures/TestAsset.xcassets/light-dark.imageset/`.
- **KimeText: highlighting on plain views.** Upstream let any layer draw highlights
  (`as_allowsHighlightDrawing`). In Kime only `HighlightOverlayHost` layers can, so a client with a
  plain container view must subclass its view and layer. KimeText could offer a host for plain layers.
- **KimeText: `ASPanningOverriddenUITextView`.** `TextKitComponents.makeTextView(frame:)` decides the
  text view class, so `EditableTextNode` cannot block panning when scrolling is disabled. KimeText could
  take a view class or a configuration closure.

### Entry points for KimeLists and KimeControllers

- Cells (KimeLists): `TextNode` (CoreText, safe to create and measure off main), `ImageNode`,
  `NetworkImageNode` (loads in the preload range and cancels on exit, so range-managed interface states
  drive it), `ButtonNode`, `ControlNode`. Default image loading is set once with
  `DefaultImageLoading.setProviders(loader:cache:)`.
- Controllers (KimeControllers): `ScrollNode` (`scrollView`, `automaticallyManagesContentSize`,
  `scrollableDirections`), `ButtonNode` for bars, `EditableTextNode` for input.

### Decisions the implementation pass must keep

- **Leaf locks.** Never call DisplayNode API, open members, delegates or closures while holding a
  node's `Mutex`.
- **`cancelTracking(with:)` is called.** Upstream declared the hook but never called it. Kime calls it
  from `touchesCancelled` and on hierarchy exit, after sending `.touchCancel`.
- **`sendActions(for:with:)` does not check `isEnabled`,** as upstream. Only the touch methods do.
- **`ControlActionHandler` is `(ControlNode, UIEvent?)`,** like target-action. A closure registered for
  several events cannot tell which one fired; register one per event, or use `events(matching:)`.
- **Strong references.** Load tasks (network, multiplex, map, video notification loops) hold their node
  weakly, so deinit can cancel them.
- **Main-actor delegates in off-main hooks.** `VideoPlayerNodeDelegate.videoPlayerNodeLayoutSpec` is
  `@MainActor`, but `layoutSpecThatFits` may run off main. The implementation must build the control
  layout from state captured on main (for example when controls are created), not call the delegate
  during off-main measurement.
- **Resolved during this pass.** The test agents found skeleton doc comments that disagreed with
  upstream, and the docs now follow upstream: the `expandedBounds()` inset (25 pt on iPad, 70 pt
  elsewhere), `gestureRecognizerShouldBegin` (blocks single-tap recognizers of other views),
  the `VideoPlayerNode` control state machine, `defaultTimeString` ("00:05", "1:02:03", no prefix,
  "00:00" when invalid), `MapNode.region(fitting:)` (twice the spread, no padding) and
  `MapNode.didExitPreloadState` (also removes the live map).

### Group C (controls)

- ScrollNode: tests assume the unconstrained max is `CGFloat.greatestFiniteMagnitude` (upstream CGFLOAT_MAX), not `.infinity`; the implementation must match or the test must be changed with a ledger note.
- ButtonNode snapshot tests depend on TextNode (T) and ImageNode (I) implementations and on `UIView.addSubnode` / tint propagation in KimeDisplay.
- Test changes (group C impl pass): none.
- Impl pass status: ControlNodeTests (16), ControlNodeEventAPITests (21) and the enabled ScrollNodeTests pass under test and TSan. `ScrollNodeTests.scrollNodeAccessibility` and the ButtonNodeTests / ButtonNodeSnapshotTests suites need `TextNode` (group T) and `ImageNode` (group I); both are implemented and these tests run in the normal gate.
- `cancelTracking(with:)` is called from every cancellation path (`_cancelTrackingWithEvent:` upstream): `touchesCancelled`, a second touch while tracking (or several touches at once), and hierarchy exit. Always after `.touchCancel` is sent.
- `ButtonNode.attributedTitle(for:)`, `image(for:)` and `backgroundImage(for:)` return what is stored for normal, highlighted, selected, selected-highlighted or disabled, without falling back to normal (as upstream). Only other states map to normal. Setters ignore other states. The doc comments were corrected to say this; the signatures did not change.
- `ScrollNode.layout()` falls back to the calculated size for an invalid content size without logging (upstream used NSLog).
- tvOS: `canBecomeFocused`, `shouldUpdateFocusInContext:` and `didUpdateFocusInContext:withAnimationCoordinator:` are not ported. DisplayNode/DisplayView have no focus hooks, so `setDefaultFocusAppearance` and the focused state are not applied when focus changes. KimeDisplay would need open focus hooks forwarded from DisplayView. tvOS code is untested (the gate builds iOS only).

### Group I (images)

- Resolved: the `TestAsset.xcassets/light-dark.imageset` fixture is in `Tests/KimeTestSupport/Fixtures`; `ImageNodeSnapshotTests.dynamicAssetImage` passes.
- `ImageNodeTests` drive hierarchy entry with `DisplayNode.enterHierarchy()` / `exitHierarchy()` directly. Upstream reached `__enterHierarchy` for layer-backed nodes through the node-as-layer-delegate `actionForLayer:forKey:kCAOnOrderIn`; KimeDisplay must still route `kCAOnOrderIn` / `kCAOnOrderOut` of a layer-backed node's layer to these (not an ImageNode concern).
- Behaviour pinned by the new tests that the skeleton docs imply but do not spell out (impl pass should confirm): `MultiplexImageNode` downloads `file:` URLs through the downloader after a cache miss (as upstream's `testUncachedDownload`, unlike NetworkImageNode which reads files directly); a URL change on NetworkImageNode cancels without `prepareForResumption`; `reloadImageIdentifierSources()` cancels an in-flight download; the node load tasks hold the node weakly so deinit can cancel them; `BasicImageDownloader` decoding failure → `.undecodableData`, non-2xx → `.httpStatus`, and the downloader's `contexts` entry is removed when the last caller cancels.
- `BasicImageDownloaderTests` uses `BasicImageDownloader.shared` with a `file:` URL (as upstream); the skeleton documents that `file:` URLs are read directly.
- Impl pass status (group I): all 14 group I suites (83 tests; 2 disabled as upstream) pass under test and TSan. No `unimplemented()` is left in `Sources/KimeNodes/Image/`.
- The behaviour pinned by the new tests (item above) is implemented as described.
- Test changes (group I impl pass):
  - `NetworkImageNodeCancellationTests.exitingPreloadCancelsInFlightLoad` and `MultiplexImageNodeCancellationTests.exitingPreloadCancelsInFlightLoad` now call `enterHierarchyState(.rangeManaged)` first. Evidence: `DisplayNode.setInterfaceState` (KimeDisplay, as upstream `ASDisplayNode -setInterfaceState:`) calls `didExitPreloadState` only for range-managed nodes, so without it the node never hears that it left the preload range and nothing can cancel. Upstream's own `ASNetworkImageNodeTests` (ported in `NetworkImageNodeTests`) set `.rangeManaged` for the same reason. The assertions are unchanged.
  - `Tests/KimeUITestSupport/SnapshotSupport.swift` (separate "KimeDisplay fix:" commit): the pixel comparison skips identical rows with `memcmp` and reads the other rows through buffer pointers. Unoptimised, the per-pixel array subscripts took ~10 s of main-actor time per 3000 x 3000 comparison. The snapshot suites then starved the concurrently running main-actor suites, and the 1-minute time limits and 10 s waits of the image cancellation suites failed. Same tolerances and the same per-pixel formula.
- Loading notes: the load tasks look the node up through a `WeakReference` after every suspension and never hold it across one, so deinit (which cancels the task) runs at once. `loadImage(from:)` callers still waiting when the load is cancelled (URL change, preload exit) get `CancellationError`. A finished load is dropped when the node has left the preload range, unless a `loadImage(from:)` caller is waiting.
- Not ported: Photos requests use `PHImageManager` asynchronously and cancel by request id, without upstream's 10-wide `NSOperationQueue` or `synchronous = YES`. One Photos metadata fetch runs at a time (upstream's `phRequestLock`). The Photos path has no tests (it needs a photo library).
- API changes (group I impl pass): open overrides added on `ImageNode` (`layout()`, `asyncTraitCollectionDidChange(previous:)`) and on `MultiplexImageNode` (`didEnterVisibleState()`, `didExitVisibleState()`, `didExitDisplayState()`, `clearContents()`). The `MultiplexImageNode.displayWillStartAsynchronously(_:)` doc now says what it does (start loading, update the priority), as upstream; the skeleton said it consulted the synchronous cache. Internal only: `MultiplexImageNode.loadImage(for:)` / `loadPhotosImage(_:)` are static and take the node weakly, `loadImage(for:)` returns a `LoadOutcome`, `finishedLoading(…)` is async, and `BasicImageDownloaderContext.addSubscriber(_:)` returns whether the caller joined. There are no other public or package changes.

### Group T (text)

- Highlight host for plain views: upstream could mark any CALayer `as_allowsHighlightDrawing`. In Kime only layer classes that adopt `HighlightOverlayHost` qualify (DisplayLayer, when its `allowsHighlightDrawing` is set), so a client with a plain UIView container must subclass the view and its layer, as the test helper does. Consider a public opt-in for arbitrary layers if clients need it.
- Baseline snapshots render with `TextKitTextNode`, as the reference images (ASTextNode) were recorded; `TextNode` measured 2 px shorter (Test changes).
- Implementation pass, KimeDisplay fix: `DisplayLayer.allowsHighlightDrawing` defaulted to true, so a text node's own layer took the highlight overlay and clipped it to the node's bounds (testTextContainerInsetIsIncludedWithSmallerConstrainedSize). It now defaults to false, as upstream's `as_allowsHighlightDrawing`.
- Implementation pass: setting `attributedText` (both nodes) calls `invalidateCalculatedLayout()` before `setNeedsLayout()`. For a loaded node set off main, KimeDisplay's `setNeedsLayout()` defers the invalidation until main applies the pending state (as upstream), so a measurement right after the setter returned the old text's cached size (TextNodeConcurrentMeasurementTests). When the text is set off main, the accessibility label and element flag are updated on main asynchronously: they assert main-thread affinity once the node is loaded, and main can load it between a check and the write (a first version that checked `isNodeLoaded` crashed the gate once).
- Implementation pass: delegate checks. Upstream asked `shouldHighlightLinkAttribute` inside the hit test, under the node lock. Kime collects the candidates outside the lock and filters them on main, replaying upstream's order (CoreText: 9 offsets × attribute names; TextKit: nearest glyph first, truncation message sticky).
- Implementation pass: the long-press recognizer's target and delegate is `TextNodeLongPressTarget`, which forwards to the node (upstream used the node itself). `TextNode`'s long-press `gestureRecognizerShouldBegin` asks the delegate only when a link is pending (the Swift delegate API needs a link); otherwise it allows the press, as upstream's default.
- Implementation pass: `TextNode.enableDebugging()` stays `nonisolated`, but KimeText's `TextDebugOption.setShared` is main-actor, so called off main it takes effect asynchronously.
- EditableTextNode: setting `attributedText` off main before `didLoad()` edits the components under their lock. If `didLoad()` runs on main at the same moment, UIKit may use the stack unlocked during that edit. Set text on main once the node may load. After load, off-main sets update the snapshot at once and the text view on main.
- EditableTextNode: after load, the `textInputTraits` getters read the text view only on main. Off main they return the last traits set through the node, so changes made directly on the text view are not seen there.
- The text nodes need group C's `ControlNode`. The pass was developed against a minimal uncommitted stand-in, then main (with group C) was merged and the gate re-run against the real `ControlNode`.
- Upstream bug recorded: ASStackLayoutSpecSnapshotTests' `testStackLayoutSpecWithBaselineAlignment:identifier:` never snapshotted the baseline stack (it re-ran the alignment snapshots under testBaselineAlignment, and their reference images do not exist). The translation snapshots what the helper built.
- Touch tests rely on the nodes reading the touch position through `UITouch.location(in:)` / `previousLocation(in:)` (as upstream did). An implementation that reads touch positions another way would bypass `TextTestTouch`.
- Truncation-token tap test (`TextNodeLinkTests.truncationTokenTap`) taps 3 pt in from the trailing edge of a one-line truncated node, which should land in the " more" additional message for both engines; if an engine pads the truncated line, the point needs adjusting (there is no API to get the token's rect).
- `TextNodeSnapshotTests.userInterfaceStyle*` set `UITraitCollection.current` (as upstream did) and restore it on exit. The tests do not suspend, so other main-actor tests cannot see the change.

### Group V (video and map)

- The end-of-playback tests post `AVPlayerItem.didPlayToEndTimeNotification` right after the item is created. The implementation must start observing (create the `notifications(named:object:)` sequence) inside `setCurrentItem(_:)`, not later inside the task, or the notification can be missed.
- `VideoPlayerNodeDelegate.videoPlayerNodeLayoutSpec` and the other delegate methods are `@MainActor`, but `layoutSpecThatFits` is nonisolated. The impl must handle measurement off main (upstream called the delegate from whatever thread measured). The tests measure on main only.
- `VideoNodeAsyncTests.playerStatesFinishesOnDeinit` expects the node to deinitialise as soon as the test drops it. Tasks the node starts must not retain it strongly.
- Impl pass status (group V): all 4 group V suites (94 tests) pass under test and TSan. No `unimplemented()` is left in `Sources/KimeNodes/`.
- The items above are implemented as described:
  - the notification sequences are created synchronously in `setCurrentItem(_:)`;
  - the tasks hold the node through `WeakReference`;
  - deinit finishes the `playerStates` streams, fails the `playWhenReady` waiters with `CancellationError` and cancels the tasks.
- `VideoPlayerNode` off-main layout:
  - On main, `layoutSpecThatFits` asks the delegate (`MainActor.assumeIsolated`) and caches the spec in a lock-protected `layoutSnapshot`.
  - Off main, it uses the last cached custom spec, or the default layout built from the snapshotted controls.
  - A delegate whose layout depends on the constrained size is asked only on main.
- API changes (group V impl pass): no public or package declaration changed. Internal or doc-only changes:
  - `VideoNode`:
    - `timeObserver` is `Any?` (AVPlayer's token type);
    - `playerNode` is computed, backed by `videoStorage`, and its setter calls `setNeedsLayout()`;
    - the task handles (`notificationTasks`, `assetLoadTask`, `placeholderTask`, `applicationActiveTask`) moved into the locked `State`, so deinit can cancel them;
    - new `assetPlayabilityResult` cache.
  - `MapNode`:
    - `State` gained `hasSnapshotter`, `snapshotAfterLayout` and `measuredSize`;
    - new main-actor `snapshotGeneration`;
    - `compositeAnnotations(_:onto:)` takes the annotations.
  - `VideoPlayerNode`:
    - `State.neededDefaultControls` is optional (nil means not computed yet);
    - new `layoutSnapshot`;
    - the flex spacer (`flexGrowSpacerNode`) is a `DisplayNode` with `flexGrow = 1`.
  - Doc changes:
    - `VideoNode.calculateSizeThatFits` and `MapNode.calculateSizeThatFits` say they return the constrained size, or zero when it is unbounded, as upstream.
    - The `MapNode.init` doc no longer claims a 100×100 preferred size (upstream sets none).
- `VideoNode` behaviour notes:
  - `prepareToPlay(asset:keys:)` returns early when the current item already belongs to the asset (the preload task and the tests can both call it).
  - `.failed` item status fails pending `playWhenReady()` calls with `item.error` (or `AVError(.unknown)`).
  - `AVPlayerItem.newErrorLogEntryNotification` is not observed (upstream only logged it).
  - `@preconcurrency import AVFoundation` (allowed for Apple frameworks).
- `MapNode` snapshot rules:
  - A snapshot needs a measured, non-zero size.
  - Showing the snapshot image changes the image size, which invalidates the calculated layout. So `startSnapshot` falls back to the last size `calculateSizeThatFits` returned. Without the fallback, an option change right after a snapshot waited for a layout that never came (`optionsChangeReSnapshots` failed under TSan load).
  - The default `MKMapSnapshotterProvider` cancels `MKMapSnapshotter` on main when its task is cancelled.
  - `mapType` and `showsBuildings` are set on the live map as upstream; they are marked to-be-deprecated, which produces no warning.
- Outside group V: `MultiplexImageNodeTests.uncachedDownload` (group I) is flaky.
  - It failed in the whole-module run and in 1 of 3 runs of `KIME_ONLY=MultiplexImageNodeTests` alone; the recorded events stop after `didUpdateProgress`.
  - Cause: `MultiplexImageNode.finishedLoading` publishes `loadedImageIdentifier` before it awaits the main-actor `didUpdateImage` and `didFinishDownloading` delegate calls. The test checks the events as soon as `loadedImageIdentifier` is set.
  - Not fixed here (not group V code). Fix by notifying the delegate before publishing the identifier, or have the test wait for the events.
- Upstream custom controls were used only when the delegate implemented both `videoPlayerNodeCustomControls` and `videoPlayerNodeLayoutSpec`. With protocol defaults, Kime cannot tell whether a method is implemented. The test supplies both, so it does not pin down this rule.
