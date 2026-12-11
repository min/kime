import KimeText
import UIKit

package extension TextNode {
    /// The layout of the text as it is drawn at the node's current bounds: the layout measured for that
    /// size when there is one (no new text layout), otherwise the shared layout cache's. For geometry
    /// that has to match the drawing exactly, such as a text selection spanning several text nodes.
    nonisolated func displayedTextLayout() -> TextLayout? {
        let bounds = threadSafeBounds
        let snapshot = preparedSnapshot { $0.size = bounds.size }
        guard let text = snapshot.text else { return nil }
        let (lastLayout, cachedPrepared) = textStorage.withLock { ($0.lastLayout, $0.lastPrepared) }
        return Self.drawnLayout(DrawParameters(
            rawText: text,
            truncationMode: snapshot.truncationMode,
            shadow: snapshot.shadow,
            tintColor: nil,
            container: snapshot.container,
            backgroundColor: nil,
            measuredLayout: lastLayout,
            cachedPrepared: cachedPrepared
        ))
    }
}
