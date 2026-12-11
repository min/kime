# Build a reading list

This example puts a saved-article feed inside a UIKit navigation controller. It shows how a table constructs and measures cells before display and how a reader can change their order.

## Run the two layouts

Open `Examples/LayoutSpecExamples/LayoutSpecExamples.xcodeproj` in Xcode. Select the **LayoutSpecExamples** scheme and an iOS 26 or later simulator. Run the app, choose **Manual** from the gallery’s navigation menu, then open **Reading list** at the bottom of the gallery. Tap the second article. Its headline, byline, and thumbnail move together to the first row.

Return to the gallery, choose **Builder**, and reopen **Reading list**. The gallery opens `ManualArticleCellNode` for **Manual** and `MacroArticleCellNode` for **Builder**. Both cells measure the same `ArticleContent.body` and use the same controller. To explore offline, set the scheme’s launch arguments to `-offline YES`. The sample’s image loader supplies local illustrations. [Sample app and launch arguments](../Examples/LayoutSpecExamples/README.md)

## Give the article a stable identity

An `Article` has an ID, headline, byline, and optional thumbnail URL. The table’s snapshot stores the IDs in display order. The controller keeps an immutable dictionary of articles for the cell provider to look up by ID. Using an ID from your data store allows a headline to change or a cell to move without changing the identity of the article. [Article and sample data](../Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/Article.swift)

A snapshot requires each item ID to occur only once across all sections. The sample owns its two unique IDs. For an external feed, validate incoming IDs before constructing a dictionary with `uniqueKeysWithValues:`. The throwing `ListSnapshot(validating:)` initializer accepts ordered section and item IDs and reports duplicates. [Snapshot API](../Sources/KimeData/ListSnapshot.swift)

## Create the cell

Both cell types create an `ArticleContent` in a `nonisolated` initializer. It owns the three child nodes. The text nodes use the article’s strings and UIKit’s preferred headline and subheadline fonts. The image node has a 64 × 64 point preferred size, so the row can be measured while the download is in flight. [Shared content](../Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/ArticleContent.swift)

| When | Where | Work in this example |
| --- | --- | --- |
| A table needs a row | Main actor | The cell provider looks up the ID and returns a cell-building closure. |
| Kime executes that closure | Any thread | The closure constructs a cell from the captured article and the selected layout syntax. |
| Kime measures the cell | Any thread | The cell describes the arrangement of its existing child nodes for the available size. |
| UIKit presents the row or reports a tap | Main actor | Kime mounts the view hierarchy and the controller handles selection. |

Keep child nodes as stored properties. Layout can run several times for one cell, including after a size change. Recreating a text or image node during measurement would discard its identity and any image load already in progress.

## Connect the shared layout to a cell

`ArticleContent.body` describes the row once. Its `Row` centers the square thumbnail beside a `Column` of text. The column’s `.flex(shrink: 1)` lets long headlines wrap inside the available width. To change spacing, padding, or alignment for both implementations, edit this body. [Shared row layout](../Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/ArticleContent.swift)

Both cells expose `nonisolated init(article:)` and `nonisolated var body: LayoutBody`. Each creates its own child nodes and returns `content.body` during measurement.

| Cell | How Kime receives the body |
| --- | --- |
| `ManualArticleCellNode` | Conforms to `HasLayoutBody`, enables `managesSubnodes` after `super.init()`, and returns `bodyContainer` from `layout(sizeRange:)`. [Manual source](../Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/ManualArticleCellNode.swift) |
| `MacroArticleCellNode` | Declares `@NodeLayout`. The compiler generates the layout override and enables automatic subnode management in the initializer. [Macro source](../Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/MacroArticleCellNode.swift) |

The layout vocabulary belongs to the core Kime package. For a cell whose arrangement depends on width, the hand-written override receives a `SizeRange`. The macro accepts `func body(_ size: SizeRange) -> LayoutBody`. [Builder entry points](ModernAPI.md#using-it-from-a-node) · [Adaptive layout example](../Integrations/KimeMacros/README.md#adapt-to-the-available-width)

## Load the thumbnail

Assign the URL during cell initialization. When the image node enters the preload range, it can start the request ahead of display. With a measured size and `.scaleAspectFill`, the default loader uses the display scale and dimensions to request an appropriately sized decode. If measurement has yet to provide a target size, the request can load the original image. A wider layout can trigger a larger decode.

Leaving the preload range cancels outstanding work. A custom loader should propagate cancellation to the underlying fetch. If the sample’s network fetch throws, the fallback checks for cancellation before supplying a placeholder. [Request sizing, priorities, and cancellation](ImageLoading.md#what-the-node-passes-and-when) · [Sample loader](../Examples/LayoutSpecExamples/LayoutSpecExamples/FallbackImageDownloader.swift)

## Bind the table and apply updates

Keep the `TableDiffableDataSource` on the controller. The table node holds a weak reference to it. The cell provider runs on the main actor, so it can safely resolve the identifier against the current model. Capture the resolved article in the returned block. When Kime executes that block later, the cell has the data it needs even if the row’s index has changed. [Complete controller](../Examples/LayoutSpecExamples/LayoutSpecExamples/ReadingList/ReadingListViewController.swift)

The first snapshot creates one section and sets the initial row order.

```swift
var snapshot = ListSnapshot<Section, Article.ID>()
snapshot.append(sections: [.saved])
snapshot.append(items: Article.readingList.map(\.id), section: .saved)
dataSource.apply(snapshot: snapshot, animatingDifferences: false, completion: nil)
```

On selection, the controller translates the index path to the displayed item ID with `itemIdentifier(indexPath:)`. It takes the data source’s latest snapshot, moves the selected ID before the first ID, and applies the result. The selected row keeps its node as it moves. Selecting the first row already satisfies the requested order.

For a feed with editable article content, keep the model store up to date **before** applying the snapshot. To rebuild a row whose title changed, mark its ID with `reload(items:)`. For an in-place update, supply `nodeModelProvider` and implement `canUpdate(nodeModel:)` on the cell. Return `true` after updating the existing children. Returning `false` asks the provider to construct a replacement. When code needs to wait for display, use `await dataSource.apply(snapshot: snapshot)`. [Diffable data source semantics](ModernAPI.md#semantics)
