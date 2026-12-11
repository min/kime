# KimeKingfisher

Use [Kingfisher](https://github.com/onevcat/Kingfisher) (8.x) to load and cache the images of Kime's
`NetworkImageNode` and `MultiplexImageNode`. It's a separate package so that Kime itself keeps no
third-party dependencies.

## Installation

Add the package next to Kime in your app's `Package.swift` (or in Xcode, as a local package):

```swift
dependencies: [
    .package(path: "Vendor/kime/Integrations/KimeKingfisher"),   // depends on Kime at ../.. and on Kingfisher 8
],
targets: [
    .target(name: "App", dependencies: [
        .product(name: "KimeKingfisher", package: "KimeKingfisher"),
    ]),
]
```

It requires iOS 26 or tvOS 26 and Swift 6.2 or later.

## Setup

Call this once at launch, before you create any image nodes:

```swift
import KimeKingfisher

KingfisherImageLoader.install()          // KingfisherManager.shared
```

This calls `ImageLoading.setProviders(loader:cache:)`, so every node created after it uses
Kingfisher. To use Kingfisher for only some nodes, pass the loader to them instead:
`NetworkImageNode(cache: loader, loader: loader)`.

## What the node asks for

Each node sends an `ImageRequest` with its URL, its size in points, its screen scale and how it fits
the image (fill or fit), its priority, and any options its `requestModifier` added. The loader
decodes the image at the request's size bucket (`ImageRequest.targetPixelSize`) with Image I/O, on
Kingfisher's processing queue, so a 60-point avatar is not kept in memory at 4000 pixels. The size,
mode, scale and cache-relevant options are part of Kingfisher's cache key, so two nodes that show
one URL at different sizes get two cache entries. Without a size (no layout yet, or a content mode
such as `.center`) the whole image is decoded.

## Customisation

Pass your own manager, or a closure that builds the source and options for each request. The same
source and options are used for the cache lookups:

```swift
KingfisherImageLoader.install(manager: .shared) { request in
    .init(url: request.url, options: [
        .cacheOriginalImage,                       // other sizes are made from the cached original
        .requestModifier(AnyModifier { urlRequest in
            var urlRequest = urlRequest
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return urlRequest
        }),
    ])
}
```

A `.processor` you add runs before Kime's downsampling, and its identifier becomes part of the cache
key. A `.cacheSerializer` you add handles still images. Use `Request(source:options:)` with
`.network(KF.ImageResource(downloadURL:cacheKey:))` for a custom cache key. The closure must return
the same source and processor for the same request. To vary a request per node (a signed URL, a
variant), set the node's `requestModifier` and read `request.options` in the closure.

## What maps to what

| Kime | Kingfisher |
|---|---|
| `loadImage(for:context:)` | `manager.retrieveImage(with: source, options: options + [.processor(KimeImageProcessor), .cacheSerializer(KimeCacheSerializer), .downloadPriority, .callbackQueue(.untouch), .onDataReceived])`: memory, disk, then network, as Kingfisher always does |
| `request.targetSize`, `scale`, `contentMode` | `KimeImageProcessor`: `CGImageSourceCreateThumbnailAtIndex` at `request.decodingMaxPixelSize(forImagePixelSize:)` (fill or fit the size bucket, never enlarge), at the request's scale. Its identifier carries the bucket, mode, scale and options |
| `ImageResponse.source` | `RetrieveImageResult.cacheType`: `.memory` → `.memoryCache`, `.disk` → `.diskCache`, `.none` → `.network` (`.file` for a `file:` URL). `userInfo` is the `RetrieveImageResult` |
| `.progress` | `.onDataReceived`: bytes received ÷ expected, when the response gives a length |
| `.preview` | previews of a progressive JPEG, decoded by the loader with an incremental Image I/O source from `SessionDataTask.mutableData`, at most every 100 ms, only while `context.wantsPreviews` |
| errors thrown | cancelled → `CancellationError`; `.responseError(.invalidHTTPStatusCode)` → `ImageLoadingError.httpStatus(n)`; `.processorError(.processingFailed)` (undecodable data) → `ImageLoadingError.undecodableData`; anything else is the `KingfisherError` |
| cancelling the task (or the node's `ImageLoadHandle`) | `DownloadTask.cancel()` (Kingfisher cancels the session task once no other request shares it). A cancellation that arrives before `retrieveImage` returns its task is applied when it does |
| `context.priority`, `onPriorityChange` | `.downloadPriority` at the start, then `downloadTask.sessionTask?.task.priority` on every change: `.preload` → `URLSessionTask.lowPriority`, `.imminent` → `defaultPriority`, `.visible` → `highPriority`. A change made before the session task exists is applied when it does |
| `context.keepsResumeData` | ignored: Kingfisher can't resume a download |
| animated images | GIF, APNG, animated WebP and HEIC sequences become Kime's `ImageIOAnimatedImage`, at the request's size; the node decodes frames ahead of playback off the main thread. Kingfisher caches the first frame in memory (a memory hit plays again) and the animation's data on disk (`KimeCacheSerializer`) |
| `memoryCachedImage(for:)` | `cache.retrieveImageInMemoryCache(forKey:options:)` with the request's processor, on the `.targetCache` or the manager's cache |
| `cachedImage(for:)` | `manager.retrieveImage(with:options: options + [.onlyFromCache])`: memory, then disk, never the network |
| `store(_:for:)` | nothing: the loader fills Kingfisher's cache itself |
| `request.allowsCaching == false` | the downloaded image is removed from Kingfisher's caches after the load (Kingfisher has no option to skip caching) |
| `clearFetchedImage(for:)` | `cache.removeImage(forKey:processorIdentifier:fromMemory: true, fromDisk: false)`, as upstream's PINRemoteImage glue did. Pass `trimsMemoryCacheOnClear: false` to keep it |

## Limitations

These come from Kingfisher:

- **Previews** come from the loader, not from Kingfisher's `.progressiveJPEG` option. Kingfisher
  sends its progressive images only to its own view extensions, through internal API. The loader
  makes them for progressive JPEGs only, never for baseline JPEGs or other formats.
- **Priority** is set on the shared `URLSessionTask`. Kingfisher downloads a URL once for all the
  requests that want it at the same time, so the most recent priority change applies to all of them.
- **Cache lookups can't be cancelled.** Kingfisher has no way to cancel a disk read. When the caller
  is cancelled, `cachedImage(for:)` returns nil at once and drops the result when it arrives.
- **Each size is downloaded separately** unless you add `.cacheOriginalImage`: Kingfisher looks for a cached
  original only when that option is set.
- **No resumable downloads.** A node that leaves the preload range starts over when it comes back.
- **An app processor makes animations still.** With your own `.processor`, an animated image is
  processed as its first frame.

## Tests

`scripts/verify-integrations.sh [sim-udid]` from the repository root builds and tests this package
and `KimeNuke` on an iOS simulator. The tests send Kingfisher's downloader session through a
`URLProtocol` stub, so they make no network requests.
