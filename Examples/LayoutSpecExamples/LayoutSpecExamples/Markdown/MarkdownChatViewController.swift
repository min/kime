import Kime
import UIKit

/// "Markdown: chat": a `CollectionNode` of messages whose last assistant reply streams in from a canned
/// text through `MarkdownNode.append(markdown:)`. The list follows the bottom while the reply grows,
/// unless the reader scrolls up; the toolbar restarts the stream and picks its speed.
///
/// The controller owns the reply's `MarkdownNode`; the last row's cell hosts it. Pieces are appended on
/// a display link, so each one is drawn in the frame it arrives in.
final class MarkdownChatViewController: UIViewController, CollectionDataSource {
    private let collectionNode: CollectionNode
    /// The finished messages share one environment: one style, highlighter and image cache.
    private let environment = MarkdownEnvironment()
    private let replyNode = MarkdownNode()
    private var messages: [ChatMessage]
    private var pacer = ReplyPacer(text: MarkdownSamples.chatReply)
    private var speed = ReplyPacer.Speed(rawValue: LaunchOptions.chatSpeed ?? 0) ?? .realistic
    private var displayLink: CADisplayLink?
    /// Whether the list follows the bottom. Cleared when the reader drags, set again when they come back.
    private var isFollowingBottom = true
    private let jumpButton = UIButton(configuration: .filled())
    private var diagnostics = ChatDiagnostics()

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        collectionNode = CollectionNode(layout: layout)
        var history = MarkdownSamples.chatHistory.enumerated().map { index, entry in
            ChatMessage(id: index, isFromUser: entry.0, markdown: entry.1)
        }
        history.append(ChatMessage(id: history.count, isFromUser: false, markdown: ""))
        messages = history
        super.init(nibName: nil, bundle: nil)
        title = "Chat"
        navigationItem.largeTitleDisplayMode = .never

        collectionNode.dataSource = self
        collectionNode.backgroundColor = .systemBackground
        collectionNode.itemSizeRange = { [weak self] _ in
            guard let self else { return nil }
            let width = collectionNode.bounds.width
            return SizeRange(min: CGSize(width: width, height: 0), max: CGSize(width: width, height: .infinity))
        }
        collectionNode.onWillBeginDragging = { [weak self] _ in
            self?.isFollowingBottom = false
            self?.updateJumpButton()
        }
        collectionNode.onDidEndDragging = { [weak self] _, decelerates in
            if !decelerates {
                self?.followBottomIfAtEnd()
            }
        }
        collectionNode.onDidEndDecelerating = { [weak self] _ in
            self?.followBottomIfAtEnd()
        }
        replyNode.onLinkTap = { url in
            UIApplication.shared.open(url)
        }
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(
                image: UIImage(systemName: "arrow.clockwise"),
                primaryAction: UIAction(title: "Restart") { [weak self] _ in self?.restart() }
            ),
            UIBarButtonItem(image: UIImage(systemName: "speedometer"), menu: makeSpeedMenu()),
        ]
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.addSubview(collectionNode.view)
        jumpButton.configuration?.image = UIImage(systemName: "arrow.down")
        jumpButton.configuration?.cornerStyle = .capsule
        jumpButton.accessibilityLabel = "Scroll to the end"
        jumpButton.addAction(UIAction { [weak self] _ in self?.jumpToBottom() }, for: .primaryActionTriggered)
        jumpButton.isHidden = true
        view.addSubview(jumpButton)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        collectionNode.frame = view.bounds
        let size = CGSize(width: 44, height: 44)
        jumpButton.frame = CGRect(
            x: (view.bounds.width - size.width) / 2,
            y: view.bounds.height - view.safeAreaInsets.bottom - size.height - 12,
            width: size.width,
            height: size.height
        )
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if displayLink == nil, pacer.nextIndex == 0 {
            restart()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopDisplayLink()
    }

    // MARK: Streaming

    private func restart() {
        stopDisplayLink()
        pacer.restart()
        diagnostics = ChatDiagnostics()
        replyNode.set(markdown: "")
        isFollowingBottom = true
        updateJumpButton()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        if LaunchOptions.chatDiagnostics {
            diagnostics.record(
                link: link,
                cell: replyCell,
                replyNode: replyNode,
                scrollView: collectionNode.collectionView,
                isFollowingBottom: isFollowingBottom
            )
        }
        var appended = false
        pacer.deliver(at: link.timestamp, speed: speed) { piece in
            replyNode.append(markdown: piece)
            appended = true
        }
        if appended, isFollowingBottom {
            // Lay the list out now, so the cell's new height reaches the collection view and the
            // offset below is for this frame's content rather than the previous frame's.
            collectionNode.collectionView.layoutIfNeeded()
            scrollToBottom()
        }
        if pacer.isFinished {
            // The reply is complete: show whatever the node held back as an unfinished last construct.
            replyNode.finishStreaming()
            if isFollowingBottom {
                collectionNode.collectionView.layoutIfNeeded()
                scrollToBottom()
            }
            stopDisplayLink()
            if LaunchOptions.chatDiagnostics {
                print(diagnostics.summary(speed: speed))
            }
        }
    }

    private var replyCell: CellNode? {
        collectionNode.node(indexPath: IndexPath(item: messages.count - 1, section: 0))
    }

    // MARK: Following the bottom

    private var bottomOffset: CGFloat {
        let scrollView = collectionNode.collectionView
        let insets = scrollView.adjustedContentInset
        return max(-insets.top, scrollView.contentSize.height + insets.bottom - scrollView.bounds.height)
    }

    private func scrollToBottom() {
        let scrollView = collectionNode.collectionView
        let target = bottomOffset
        if abs(scrollView.contentOffset.y - target) > 0.5 {
            scrollView.contentOffset.y = target
        }
    }

    private func followBottomIfAtEnd() {
        isFollowingBottom = collectionNode.collectionView.contentOffset.y >= bottomOffset - 24
        updateJumpButton()
    }

    private func jumpToBottom() {
        isFollowingBottom = true
        updateJumpButton()
        collectionNode.collectionView.setContentOffset(CGPoint(x: 0, y: bottomOffset), animated: true)
    }

    private func updateJumpButton() {
        jumpButton.isHidden = isFollowingBottom
    }

    private func makeSpeedMenu() -> UIMenu {
        let actions = ReplyPacer.Speed.allCases.map { speed in
            UIAction(title: speed.title, state: speed == self.speed ? .on : .off) { [weak self] _ in
                self?.speed = speed
            }
        }
        return UIMenu(title: "Streaming speed", options: .singleSelection, children: actions)
    }

    // MARK: CollectionDataSource

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        messages.count
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        let message = messages[indexPath.item]
        if indexPath.item == messages.count - 1 {
            let replyNode = replyNode
            return { ChatMessageCellNode(streaming: replyNode) }
        }
        let environment = environment
        return { ChatMessageCellNode(message: message, environment: environment) }
    }
}
