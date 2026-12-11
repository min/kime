# KimeNuke

Use [Nuke](https://github.com/kean/Nuke) (14.x) to load and cache the images of Kime's
`NetworkImageNode` and `MultiplexImageNode`. It's a separate package so that Kime itself keeps no
third-party dependencies.

## Installation

Add the package next to Kime in your app's `Package.swift` (or in Xcode, as a local package):

```swift
dependencies: [
    .package(path: "Vendor/kime/Integrations/KimeNuke"),   // depends on Kime at ../.. and on Nuke 14
],
targets: [
    .target(name: "App", dependencies: [
        .product(name: "KimeNuke", package: "KimeNuke"),
    ]),
]
```

It requires iOS 26 or tvOS 26, Swift 6.2 or later (Nuke 14 needs Swift 6.4 / Xcode 27).

## Setup

Call this once at launch, before you create any image nodes:

```swift
import KimeNuke

NukeImageLoader.install()          // ImagePipeline.shared
```

This calls `ImageLoading.setProviders(loader:cache:)`, so every node created after it uses
Nuke. To use Nuke for only some nodes, pass the loader to them instead:
`NetworkImageNode(cache: loader, loader: loader)`.

Kime and Nuke both declare `ImageRequest`, `ImageResponse` and `ImageCache`. In a file that imports
both, qualify them (`KimeNodes.ImageRequest`, `Nuke.ImageRequest`).

## Customisation

Each node describes what it needs as a `KimeNodes.ImageRequest`: the URL, the size it draws the
image at (`targetSize`, `scale`, `contentMode`), the priority and your own options. By default
(`NukeImageLoader.defaultRequest(for:)`) the target size becomes Nuke thumbnail options in pixels,
so Image I/O decodes straight to the node's size and each size bucket has its own cache entry.

Pass your own pipeline, or a closure that builds the Nuke request for each Kime request. Start from
the default and add headers, processors or options; read your own request options there:

```swift
enum AuthToken: ImageRequestOption {          // declared once in your app
    typealias Value = String
    static var affectsCacheKey: Bool { false }
}

let pipeline = ImagePipeline {
    $0.dataCache = try? DataCache(name: "com.example.images")
    $0.isProgressiveDecodingEnabled = true           // previews for progressive JPEGs
}

NukeImageLoader.install(pipeline: pipeline) { request in
    let base = NukeImageLoader.defaultRequest(for: request)   // thumbnail, scale, image ID
    var urlRequest = URLRequest(url: request.url)
    if let token = request.options[AuthToken.self] {
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    var nukeRequest = Nuke.ImageRequest(urlRequest: urlRequest)
    nukeRequest.thumbnail = base.thumbnail
    nukeRequest.scale = base.scale
    nukeRequest.imageID = base.imageID
    return nukeRequest
}

// Per node:
node.requestModifier = { $0.options[AuthToken.self] = token }
```

The closure must return the same Nuke request for the same Kime request: it builds the cache
lookups too.

## What maps to what

| Kime | Nuke |
|---|---|
| `loadImage(for:context:)` | `pipeline.imageTask(with: makeRequest(request))`; its `events` go to the context |
| `targetSize` × `scale`, `contentMode` | `ImageRequest.thumbnail = ThumbnailOptions(size: targetPixelSize, unit: .pixels, contentMode: .aspectFill / .aspectFit)`, `ImageRequest.scale` |
| options with `affectsCacheKey` | `ImageRequest.imageID` = the URL and those options, so they get their own cache entries |
| `.progress` | `ImageTask.Event.progress` (`fraction`), when the response gives a length |
| `.preview` | `ImageTask.Event.preview`; the handle passes it on only while the node wants previews (visible) |
| `ImageResponse.source` | `cacheType` `.memory` → `.memoryCache`, `.disk` → `.diskCache`, none → `.network` (`.file` for `file:` URLs) |
| `ImageResponse.userInfo` | the `Nuke.ImageResponse` (`cacheType`, `urlResponse`, `container`) |
| errors thrown | `.cancelled` → `CancellationError`; `DataLoader.Error.statusCodeUnacceptable(n)` → `ImageLoadingError.httpStatus(n)`; `dataIsEmpty` / `decoderNotRegistered` / `decodingFailed` → `ImageLoadingError.undecodableData`; a `URLError` is passed through (so the retry policy sees it); anything else is the `ImagePipeline.Error` |
| cancelling the load (task or handle) | `ImageTask.cancel()` (Nuke cancels the download unless another task shares it) |
| `ImageLoadContext.onPriorityChange` | `ImageTask.priority`: `.preload` → `.low`, `.imminent` → `.normal`, `.visible` → `.high`. The current priority is applied as soon as the task exists, so a change made right after the load started is kept |
| `keepsResumeData` | nothing to do: Nuke keeps resumable data whenever a download is cancelled (`isResumableDataEnabled`) and resumes the next download of the URL |
| animated images | `NukeAnimatedImage` over the container's `AnimatedImageSource` (GIF, APNG, animated WebP, HEIC/AVIF sequences); frames come from Nuke's frame decoder at the request's size, off the main thread, and Kime's node buffers them ahead |
| `memoryCachedImage(for:)` | `pipeline.cache[request]`, the memory cache only (previews skipped); an animation plays |
| `cachedImage(for:)` | the memory cache, then an `ImageTask` with `.returnCacheDataDontLoad`: the disk cache, decoded and processed on Nuke's queues, never the network. Cancelling the caller cancels it |
| `store(_:for:)` | nothing: the pipeline stores what it loads |
| `clearFetchedImage(for:)` | `pipeline.cache.removeCachedImage(for:caches: .memory)`, as upstream's PINRemoteImage glue did. Pass `trimsMemoryCacheOnClear: false` to keep it |

## Limitations

- **Previews** need `isProgressiveDecodingEnabled` on the pipeline (it's off by default). Nuke makes
  them for progressive JPEGs and GIFs only.
- **Downsampled animations.** Nuke drops the animation of a thumbnail (and processing drops it
  too). For a downsampled request the loader looks at the original data: a GIF is loaded again
  through the pipeline's caches (usually a `URLCache` or data-cache hit); an APNG, animated WebP or
  HEIC/AVIF sequence keeps its animation only when the pipeline has a `DataCache`, and otherwise
  shows its first frame. A request with processors shows the processed first frame.
- **Disk-cache hits** are what Nuke's `DataCache` serves. `URLCache` hits (Nuke's default pipeline)
  are reported as `.network`, and `cachedImage(for:)` finds memory hits only without a `DataCache`.

## Tests

`scripts/verify-integrations.sh [sim-udid]` from the repository root builds and tests this package
and `KimeKingfisher` on an iOS simulator. The tests use a scripted Nuke `DataLoading` and a
`URLProtocol` stub, so they make no network requests.
