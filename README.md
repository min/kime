<div align="center">

<img src="Docs/Assets/kime-logo.png" width="112" height="112" alt="Kime logo">

# Kime

**A pure-Swift 6 asynchronous UI framework for UIKit.**

*Named after the Japanese word for texture (肌理), Kime moves node creation, layout, text measurement, image decoding, and drawing off the main thread to help dense feeds meet a 120 Hz frame budget.*

[![Status: Beta](https://img.shields.io/badge/status-beta-d97706?style=flat-square)](#beta-status)
[![Swift 6.2+](https://img.shields.io/badge/Swift-6.2+-2b4c7e?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Platforms](https://img.shields.io/badge/platforms-iOS%2026%20%7C%20tvOS%2026%20%7C%20macOS%2026-334155?style=flat-square)](Package.swift)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-none-1f6f54?style=flat-square)](Package.swift)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-475569?style=flat-square)](LICENSE)

[Why Kime](#why-kime) · [Benchmarks](#benchmarks) · [Installation](#installation) · [Quick Start](#quick-start-build-a-reading-list) · [SwiftUI](#swiftui-interop) · [Streaming Markdown](#streaming-markdown) · [Modules](#modules--integrations) · [Guides](#guides)

</div>

---

> [!WARNING]
> ### Beta status
> Kime is currently in **beta**. Core modules, layout, lists, streaming Markdown, and on-device benchmarks are actively tested and working, but public APIs may still evolve before `1.0`. Kime targets **Swift 6.2+** and **iOS 26 / tvOS 26 / macOS 26** directly, with no compatibility shims for older OS releases.

## Why Kime?

On a 120 Hz ProMotion display, the main thread has **8.3 ms per frame** to handle touch input, scroll deceleration, cell preparation, text measurement, image decoding, and Core Animation commits. Standard UIKit views and SwiftUI hierarchies perform layout and text sizing on the main actor—which works well for simple screens, but quickly drops frames in heterogeneous feeds, media-heavy timelines, and streaming chat interfaces.

[Texture (AsyncDisplayKit)](https://github.com/TextureGroup/Texture) solved this architecture years ago with **nodes**: lightweight, thread-safe abstractions over `UIView` and `CALayer` that let you construct, lay out, measure, and render upcoming cells off the main thread before they ever enter the viewport.

Kime brings that model into modern Swift—rebuilt from scratch rather than bridged:

- **Pure Swift 6 with strict concurrency everywhere.** No Objective-C++, no method swizzling, no associated objects, and no `NSProxy`. Nodes are `Sendable` classes backed by `Synchronization` locks and atomics: creation, layout, text sizing, and drawing are `nonisolated`, while `view`/`layer` access and UIKit callbacks stay `@MainActor`.
- **Declarative layouts that run off the main thread.** Compose flexbox, grid, flow, and layered layouts with a `@LayoutBuilder` (`Row`, `Column`, `Layers`, `FlowRow`, `GridLayout`) inspired by Meta’s QuickLayout. Builders compile directly to Kime’s spec tree with zero intermediate overhead—or write spec trees manually when you prefer.
- **Range-driven lists with diffable snapshots.** `CollectionNode` and `TableNode` preload, measure, and display cells ahead of the scroll direction while cancelling offscreen work. Pair them with `ListSnapshot` for value-typed, identity-preserving updates.
- **Zero third-party dependencies & host-testable core.** Core utilities, layout, diffing, and Markdown parsing (`KimeCore`, `KimeLayout`, `KimeData`, `KimeMarkdown`) import no UIKit and build and test directly on macOS.
- **Built-in streaming Markdown.** `KimeMarkdown` and `KimeMarkdownUI` parse and render rich documents—and live-streaming LLM responses—block by block, diffing only changed blocks and drawing off the main thread.

## Benchmarks

**Historical results.** These measurements used a development snapshot (`967ea04`) that is unavailable in the public history. They predate the beta. [Run the suite](Benchmarks/README.md) on a tagged checkout to measure your version.

Measured in Release builds on an **iPhone Air** against **Texture 3.2.0** (`d8aa8c79`, compiled from source, 2 runs × 10 measured iterations per scenario):

| Scenario | Kime | Texture | Ratio (K / T) | Notes |
| --- | ---: | ---: | ---: | --- |
| **Node creation** *(1,000 feed trees)* | **2.4 ms** | 6.0 ms | **0.40×** | 2.5× faster, 14% less live heap |
| **Layout, serial** *(1,000 cold trees)* | **82.5 ms** | 92.1 ms | **0.90×** | 8.8 MB vs 29.7 MB live heap (0.30×) |
| **Layout, concurrent** *(8 slices)* | **63.9 ms** | 66.1 ms | **0.97×** | 0.92× process CPU, 0.29× live heap |
| **Text measurement** *(500 strings)* | **64.2 ms** | 64.8 ms | **0.99×** | Near raw UIKit `boundingRect` (~61 ms) |
| **Display** *(200 feed trees)* | **43.2 ms** | 60.0 ms | **0.72×** | 28% faster, 25% lower peak memory |
| **Collection batch update** | **102.5 ms** | 104.8 ms | **0.98×** | 0.89× process CPU |
| **Scrolling** | **4,107.1 ms** | 4,105.8 ms | **1.00×** | Fixed duration; 0.94× process CPU |

*Lower ratios mean Kime is faster.* See [Docs/Porting/BENCHMARKS.md](Docs/Porting/BENCHMARKS.md) for full methodology, memory tables, and per-run spread, or [Benchmarks/README.md](Benchmarks/README.md) to run them on your own device.

## Installation

The examples use the development API. See the [migration guide](Docs/Migration.md) for changes since 0.1.0.

Kime requires **Swift 6.2 or later** and has **no third-party dependencies**.

| Platform | Package products |
| --- | --- |
| **iOS 26+ & tvOS 26+** | `Kime` (umbrella product including all modules), or individual modules (`KimeNodes`, `KimeLists`, `KimeMarkdownUI`, etc.). |
| **macOS 26+** | `KimeCore`, `KimeLayout`, `KimeData`, and `KimeMarkdown` (UIKit-free utilities, layout engine, diffing, and Markdown parser). |

### Swift Package Manager

Add Kime to your `Package.swift` dependencies, then add `.product(name: "Kime", package: "kime")` to your UIKit target:

```swift
dependencies: [
    .package(url: "https://github.com/min/kime.git", branch: "main"),
]
```

### Xcode

Choose **File → Add Package Dependencies…**, enter `https://github.com/min/kime.git`, choose the `main` branch for the APIs demonstrated here, and add the product for your target.

## Quick start: build a reading list

The sample app displays a thumbnail, headline, and byline for each saved article; tapping an article moves it to the top while preserving identity.

To run it locally, open `Examples/LayoutSpecExamples/LayoutSpecExamples.xcodeproj`, pick an iOS 26+ simulator, and run. Open **Reading list** for the manual cell, or switch to **Builder** in the gallery’s navigation menu to try the `@NodeLayout` macro version. ([Full walkthrough](Docs/ReadingList.md))

<p align="center">
  <img src="Examples/LayoutSpecExamples/Screenshots/11-reading-list.png" alt="Reading list before and after tapping “Walking the ridge in autumn” to move it above “A field guide to the coast”">
</p>

### 1. Describe the article row

Both cell variants share the same `ArticleContent.body`: a 64 pt thumbnail beside a flexible column of headline and byline text, inset by 12 pt.

<details>
<summary>Show <code>Article</code> model and <code>ArticleContent</code> node storage</summary>

```swift
import Kime
import UIKit

struct Article: Identifiable, Equatable, Sendable {
    let id: Int
    let headline: String
    let byline: String
    let thumbnailURL: URL?
}

struct ArticleContent: Sendable {
    let thumbnail: AsyncImageNode
    let headline: TextNode
    let byline: TextNode

    init(article: Article) {
        headline = TextNode(article.headline, font: .headline, color: .label)
        byline = TextNode(article.byline, font: .subheadline, color: .secondaryLabel)
        thumbnail = AsyncImageNode(url: article.thumbnailURL)
            .contentMode(.scaleAspectFill)
            .frame(width: 64, height: 64)
    }
}
```

</details>

```swift
extension ArticleContent {
    var body: LayoutBody {
        Row(spacing: 12) {
            thumbnail
            Column(alignment: .leading, spacing: 4) {
                headline
                byline
            }
            .flex(shrink: 1)
        }
        .padding(12)
    }
}
```

### 2. Connect the layout to a cell

Choose whichever style fits your codebase—the built-in `LayoutCellNode` base class, or `@NodeLayout` from the optional `KimeMacros` package. *(The sample app uses `Manual` / `Macro` prefixes so both compile side by side.)*

<table>
<tr>
<th>Core package (<code>LayoutCellNode</code>)</th>
<th>With optional <code>@NodeLayout</code> macro</th>
</tr>
<tr>
<td>

```swift
import Kime

final class ManualArticleCellNode: LayoutCellNode {
    private let content: ArticleContent

    nonisolated init(article: Article) {
        content = ArticleContent(article: article)
        super.init()
    }

    nonisolated override var body: LayoutBody {
        content.body
    }
}
```

[Manual cell source](Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/ManualArticleCellNode.swift)

</td>
<td>

```swift
import Kime
import KimeMacros

@NodeLayout
final class MacroArticleCellNode: CellNode {
    private let content: ArticleContent

    nonisolated init(article: Article) {
        content = ArticleContent(article: article)
        super.init()
    }

    nonisolated var body: LayoutBody {
        content.body
    }
}
```

[Macro cell source](Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/MacroArticleCellNode.swift) · [Install macro](Integrations/KimeMacros/README.md#installation)

</td>
</tr>
</table>

### 3. Update order with a `ListSnapshot`

`TableDiffableDataSource` tracks stable article IDs. When a reader taps a row, moving its ID in a snapshot animates the reorder without recreating identity. ([Full controller](Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/ReadingListViewController.swift))

```swift
tableNode.onSelectRow = { [weak self] indexPath in
    guard let self else { return }
    tableNode.deselect(row: indexPath, animated: true)
    var snapshot = dataSource.snapshot()
    guard let selected = dataSource.itemIdentifier(at: indexPath),
          let first = snapshot.itemIdentifiers.first, selected != first else { return }
    snapshot.moveItem(selected, before: first)
    dataSource.apply(snapshot)
}
```

For single-section lists of identifiable values, [ListDataSource](Docs/Migration.md#single-section-lists) compares models and updates typed cells in place.

## SwiftUI interop

Use `KimeSwiftUI` (also re-exported by `import Kime`) to embed Kime’s off-main-thread layout, diffable collections, and streaming Markdown natively inside SwiftUI—with inline `@LayoutBuilder` cells, layout presets (`.list`, `.horizontal`, `.grid`), selection bindings, `.refreshable`, `.scrollDisabled`, `KimeScrollProxy`, and a fast path for unchanged array storage. This example uses the `Article` and `ArticleContent` types defined above.

```swift
import Kime
import SwiftUI

struct FeedScreen: View {
    let articles: [Article]
    let reply: String
    let isStreaming: Bool
    let loadNextPage: @MainActor @Sendable () async -> Void
    let reload: @MainActor @Sendable () async -> Void
    @State private var selectedID: Article.ID?

    var body: some View {
        VStack(spacing: 0) {
            KimeMarkdownView(reply, isStreaming: isStreaming)
                .imagePolicy(.disabled)

            KimeCollectionView(articles, layout: .list(spacing: 8)) { article in
                ArticleContent(article: article).body
            }
            .selection($selectedID)
            .onLoadMore { await loadNextPage() }
            .refreshable { await reload() }
        }
    }
}
```

Return a `CellNode` subclass from `KimeCollectionView` when you want stateful cell reuse, pass `sections: [KimeSection(...)]` or a `ListSnapshot` for multi-section feeds, or use `KimeView` to host any `Node` subclass directly.

## Streaming Markdown

`KimeMarkdown` (pure Swift, zero dependencies) and `KimeMarkdownUI` render both static documents and incrementally streaming text—such as LLM replies—by diffing block by block and re-laying out only what changed, off the main thread. ([Markdown guide](Docs/Markdown.md))

<p align="center">
  <img src="Docs/Assets/Markdown/document.png" width="240" alt="A Markdown document with headings, inline formatting, and links">
  <img src="Docs/Assets/Markdown/chat.png" width="240" alt="A chat reply streaming into a list cell">
  <img src="Docs/Assets/Markdown/highlighter.png" width="240" alt="Code blocks colored by a syntax highlighter">
</p>

For an async sequence of strings, pass the chunks directly to the node. In SwiftUI, use `KimeMarkdownView(stream: chunks, id: messageID)` and change the ID when starting another reply.

```swift
import Kime

func renderReply(_ chunks: AsyncStream<String>, in node: MarkdownNode) async throws {
    node.imagePolicy = .disabled
    try await node.stream(chunks)
}
```

For untrusted replies, set `imagePolicy` to `.disabled` before rendering. The default allows HTTPS images. See [Images and links](Docs/Markdown.md#images-and-links).

## Modules & integrations

### Core modules

| Module | Platforms | Responsibility |
| --- | --- | --- |
| `KimeCore` | iOS · tvOS · macOS | Locks, atomics, queues, screen scale, pixel snapping, configuration |
| `KimeLayout` | iOS · tvOS · macOS | Flexbox stack engine, `GridLayout`, `LayersLayout`, `@LayoutBuilder`, modifiers |
| `KimeData` | iOS · tvOS · macOS | `ListSnapshot`, keyed diffing, hierarchy change sets, range & batch-fetch math |
| `KimeMarkdown` | iOS · tvOS · macOS | Pure-Swift Markdown parser, `Sendable` document model, syntax highlighter |
| `KimeText` | iOS · tvOS | Background text measurement, rendering, and attributed-string utilities |
| `KimeDisplay` | iOS · tvOS | `Node`, view/layer lifecycle, async display transactions, layout transitions |
| `KimeNodes` | iOS · tvOS | `TextNode`, `ImageNode`, `AsyncImageNode`, `ButtonNode`, `ScrollNode`, `VideoNode`, `MapNode` |
| `KimeLists` | iOS · tvOS | `CollectionNode`, `TableNode`, `PagerNode`, range controller, diffable data sources |
| `KimeControllers` | iOS · tvOS | `NodeViewController`, navigation/tab containers, visibility management |
| `KimeMarkdownUI` | iOS · tvOS | `MarkdownNode` with incremental block updates, tables, lists, and code blocks |
| `KimeSwiftUI` | iOS · tvOS | `KimeView`, `KimeCollectionView`, `KimeMarkdownView`, and `KimeSizing` for SwiftUI |
| `Kime` | iOS · tvOS | Umbrella module re-exporting all of the above |

### Optional integrations

Each integration ships as a standalone package under `Integrations/` so the core stays dependency-free:

- **[`KimeMacros`](Integrations/KimeMacros)** — `@NodeLayout` macro to eliminate layout-override boilerplate.
- **[`KimeNuke`](Integrations/KimeNuke)** — Image loader and cache adapter for [Nuke](https://github.com/kean/Nuke).
- **[`KimeKingfisher`](Integrations/KimeKingfisher)** — Image loader and cache adapter for [Kingfisher](https://github.com/onevcat/Kingfisher).

## Guides

See [Contributing](CONTRIBUTING.md) for local builds and tests, and [Security](SECURITY.md) for private reports.

- **[Modern API & Layout Builder](Docs/ModernAPI.md)** — `Row`, `Column`, `Layers`, `FlowRow`, `GridLayout`, modifiers, and diffable data sources.
- **[Reading List Walkthrough](Docs/ReadingList.md)** — Step-by-step guide to thread boundaries, stable IDs, and cell construction.
- **[Image Loading](Docs/ImageLoading.md)** — Display-sized decoding, range-driven prefetching, and request cancellation.
- **[Markdown](Docs/Markdown.md)** — Static and streaming Markdown parsing, rendering, custom blocks, and syntax highlighting.
- **[Benchmarks](Docs/Porting/BENCHMARKS.md)** — Full on-device Kime vs. Texture benchmark report and methodology.
- **[Architecture & Conventions](Docs/Porting/CONVENTIONS.md)** — Module map, naming rules, and Swift 6 concurrency design.

## License

Kime is released under the [Apache License 2.0](LICENSE). See [NOTICE](NOTICE) for Texture and QuickLayout attribution.
