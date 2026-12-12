import Foundation
import KimeDisplay
import KimeMarkdown
import KimeNodes
import UIKit

protocol MarkdownRenderingHost: AnyObject, Sendable {
    nonisolated func replaceInput(_ text: String) -> Int
    nonisolated func appendInput(_ text: String, generation: Int?) -> Bool
    nonisolated func finishInput(generation: Int?)
    nonisolated func restyle()
    nonisolated func rebuildAll()
}

/// Shared content, styling, and interaction API for `MarkdownNode` and `MarkdownDocumentNode`.
public protocol MarkdownRendering: AnyObject, Sendable {
    nonisolated var environment: MarkdownEnvironment { get }
    nonisolated var document: MarkdownDocument { get set }
    nonisolated var options: MarkdownOptions { get set }
    nonisolated func set(markdown: String)
    nonisolated func append(markdown: String)
    nonisolated func finishStreaming()
}

public extension MarkdownRendering {
    nonisolated func append(_ chunk: String) {
        append(markdown: chunk)
    }

    /// Replaces content and renders chunks in order. Each batch contains at most `batchSize` chunks.
    /// On cancellation or source failure, finalize the last displayed batch and propagate the error.
    /// A newer document or stream supersedes this one even if its producer has not finished.
    @concurrent nonisolated func stream<Chunks: AsyncSequence & Sendable>(
        _ chunks: Chunks, batchSize: Int = 1
    ) async throws where Chunks.Element == String {
        try Task.checkCancellation()
        let generation = beginStream()
        try await consume(chunks, batchSize: batchSize, generation: generation)
    }

    /// SwiftUI reserves its generation during the synchronous view update. A delayed task
    /// must never replace a newer document when it starts running.
    package nonisolated func beginStream() -> Int? {
        if let host { return host.replaceInput("") }
        set(markdown: "")
        return nil
    }

    @concurrent package nonisolated func consume<Chunks: AsyncSequence & Sendable>(
        _ chunks: Chunks, batchSize: Int, generation: Int?
    ) async throws where Chunks.Element == String {
        precondition(batchSize > 0, "A Markdown batch needs at least one chunk")
        let target = host
        defer {
            if let target { target.finishInput(generation: generation) } else { finishStreaming() }
        }
        func emit(_ text: String) throws {
            if let target {
                guard target.appendInput(text, generation: generation) else { throw CancellationError() }
            } else {
                append(markdown: text)
            }
        }
        var pending = ""
        var count = 0
        for try await chunk in chunks {
            try Task.checkCancellation()
            pending += chunk
            count += 1
            if count == batchSize {
                try emit(pending)
                pending = ""
                count = 0
            }
        }
        try Task.checkCancellation()
        if count > 0 { try emit(pending) }
    }

    // swiftformat:sort:begin
    nonisolated var baseURL: URL? {
        get { environment.baseURL }
        set { environment.baseURL = newValue; host?.restyle() }
    }

    nonisolated var blockNodeProvider: (@Sendable (MarkdownBlock) -> Node?)? {
        get { environment.blockNodeProvider }
        set { environment.blockNodeProvider = newValue; host?.rebuildAll() }
    }

    nonisolated var highlighter: (any CodeHighlighter)? {
        get { environment.highlighter }
        set { environment.highlighter = newValue; host?.restyle() }
    }

    nonisolated var imageCache: (any ImageCache)? {
        get { environment.imageCache }
        set { environment.imageCache = newValue }
    }

    nonisolated var imageLoader: any ImageLoader {
        get { environment.imageLoader }
        set { environment.imageLoader = newValue }
    }

    nonisolated var imagePolicy: MarkdownImagePolicy {
        get { environment.imagePolicy }
        set {
            guard environment.imagePolicy != newValue else { return }
            environment.imagePolicy = newValue
            host?.rebuildAll()
        }
    }

    nonisolated var imageRequestModifier: (@Sendable (inout ImageRequest) -> Void)? {
        get { environment.imageRequestModifier }
        set { environment.imageRequestModifier = newValue }
    }

    nonisolated var markdownStyle: MarkdownStyle {
        get { environment.style }
        set {
            guard environment.style != newValue else { return }
            environment.style = newValue
            host?.restyle()
        }
    }

    nonisolated var mathRenderer: (any MarkdownMathRenderer)? {
        get { environment.mathRenderer }
        set { environment.mathRenderer = newValue; host?.restyle() }
    }

    nonisolated var onCopyCode: (@MainActor @Sendable (String, String?) -> Void)? {
        get { environment.onCopyCode }
        set { environment.onCopyCode = newValue; host?.restyle() }
    }

    nonisolated var onImageTap: (@MainActor @Sendable (MarkdownImage, URL?) -> Void)? {
        get { environment.onImageTap }
        set { environment.onImageTap = newValue }
    }

    nonisolated var onLinkTap: (@MainActor @Sendable (URL) -> Void)? {
        get { environment.onLinkTap }
        set { environment.onLinkTap = newValue }
    }

    nonisolated var onTaskToggle: (@MainActor @Sendable (MarkdownBlockID, Bool) -> Void)? {
        get { environment.onTaskToggle }
        set {
            let wasInteractive = environment.onTaskToggle != nil
            environment.onTaskToggle = newValue
            if wasInteractive != (newValue != nil) {
                host?.restyle()
            }
        }
    }

    // swiftformat:sort:end

    private nonisolated var host: (any MarkdownRenderingHost)? {
        self as? any MarkdownRenderingHost
    }
}
