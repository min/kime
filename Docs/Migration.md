# Migrating from 0.1.0 to main

The development branch keeps the earlier call spellings below. You can adopt the new forms one file at a time.

| Earlier call | Preferred call |
| --- | --- |
| `node.add(subnode: child)` | `node.addSubnode(child)` |
| `node.insert(subnode: child, index: 0)` | `node.insertSubnode(child, at: 0)` |
| `label.padding(edges: .horizontal, length: 12)` | `label.padding(.horizontal, 12)` |
| `node.measure(sizeRange: range)` | `node.measure(in: range)` |
| `await node.measureAsync(sizeRange: range)` | `await node.measure(in: range)` |
| `snapshot.append(sections: sections)` | `snapshot.appendSections(sections)` |
| `snapshot.append(items: ids, section: section)` | `snapshot.appendItems(ids, to: section)` |
| `snapshot.reload(items: ids)` | `snapshot.reloadItems(ids)` |
| `await source.apply(snapshot: snapshot)` | `try await source.apply(snapshot)` |
| `table.waitForUpdates()` | `table.flushPendingUpdates()` for a synchronous flush, or `try await table.waitUntilUpdated()` to suspend |

## Layout and identity

Store child nodes on a `LayoutNode` or `LayoutCellNode`. Each measurement can evaluate `body` again. Build fresh containers there and keep the same child instances. These base classes manage subnodes automatically.

Style modifiers such as `frame` and `flex` change their receiver. Use `label.scoped().frame(width: 120)` when a constraint belongs only to this layout pass. The wrapper owns the constraint and the label keeps its identity. Kime mirrors the final node layout for right-to-left content, so use `.leading` and `.trailing` without manually swapping them. An explicitly forced semantic direction takes priority over inherited traits.

**Method references need a change.** The fixed and bounded frame overloads now share one signature. Calls like `label.frame(width: 120)` still work. If you stored `label.frame(width:height:)` or `label.frame(minWidth:maxWidth:minHeight:maxHeight:)`, use a closure such as `{ width, height in label.frame(width: width, height: height) }` with the original function type.

## Single-section lists

Use stable IDs and include visible content in equality. Retain the returned data source for as long as the collection needs it.

```swift
import Kime

struct Post: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
}

final class PostCell: ModelCellNode<Post> {
    let label = TextNode("").font(.headline)

    nonisolated override func update(with model: Post) {
        label.text = model.title
    }

    nonisolated override var body: LayoutBody {
        label.padding(12)
    }
}

@MainActor
func makeSource(for collection: CollectionNode, posts: [Post]) async throws -> ListDataSource<Post> {
    let source = ListDataSource<Post>(collection) { post in PostCell(model: post) }
    try await source.apply(posts, animatingDifferences: false)
    return source
}
```

The same initializer accepts a `TableNode`. A model cell receives its first value during initialization and changed values during reconfiguration. Its update can run on any thread. Keep view and layer work on the main actor. Ordinary cells are recreated when their value changes. Duplicate IDs fail validation before the source replaces its models.

Use a [diffable source](ModernAPI.md#semantics) for multiple sections. Cancellation before submission prevents the update. Once submitted, the update can finish even if the waiting task is cancelled. In SwiftUI, pass a binding to an optional ID or a set of IDs through `.selection($selection)`.

## Markdown

Use `try await node.load(text)` on a `MarkdownDocumentNode` to parse a complete document asynchronously. A newer input supersedes the pending result. Use `try await node.stream(chunks)` for a sequence of strings. Each stream starts fresh. See [Markdown](Markdown.md) for batching and SwiftUI lifecycle details.
