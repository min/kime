import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import KimeNodes
import KimeText
import UIKit

@MainActor package protocol RangeDebugSource: AnyObject {
    var rangeDebugName: String { get }
    var rangeDebugInterfaceState: InterfaceState { get }
}

extension RangeController: RangeDebugSource {
    package var rangeDebugName: String {
        dataSource?.nameForRangeControllerDataSource ?? ""
    }

    package var rangeDebugInterfaceState: InterfaceState {
        dataSource?.interfaceState(for: self) ?? []
    }
}

package struct RangeDebugUpdate: Sendable, Equatable {
    package var scrollableDirections: ScrollDirection
    package var scrollDirection: ScrollDirection
    package var rangeMode: LayoutRangeMode
    package var displayTuningParameters: RangeTuningParameters
    package var preloadTuningParameters: RangeTuningParameters
    package var interfaceState: InterfaceState

    package init(
        scrollableDirections: ScrollDirection,
        scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        displayTuningParameters: RangeTuningParameters,
        preloadTuningParameters: RangeTuningParameters,
        interfaceState: InterfaceState
    ) {
        self.scrollableDirections = scrollableDirections
        self.scrollDirection = scrollDirection
        self.rangeMode = rangeMode
        self.displayTuningParameters = displayTuningParameters
        self.preloadTuningParameters = preloadTuningParameters
        self.interfaceState = interfaceState
    }
}

package struct RangeDebugBarMetrics: Sendable, Equatable {
    package var visibleRatio: CGFloat
    package var displayRatio: CGFloat
    package var preloadRatio: CGFloat
    package var leadingDisplayRatio: CGFloat
    package var leadingPreloadRatio: CGFloat
    package var scrollDirection: ScrollDirection

    package init(
        visibleRatio: CGFloat,
        displayRatio: CGFloat,
        preloadRatio: CGFloat,
        leadingDisplayRatio: CGFloat,
        leadingPreloadRatio: CGFloat,
        scrollDirection: ScrollDirection
    ) {
        self.visibleRatio = visibleRatio
        self.displayRatio = displayRatio
        self.preloadRatio = preloadRatio
        self.leadingDisplayRatio = leadingDisplayRatio
        self.leadingPreloadRatio = leadingPreloadRatio
        self.scrollDirection = scrollDirection
    }

    package init(update: RangeDebugUpdate, bounds: CGRect) {
        let direction = update.scrollDirection
        let vertical = direction.containsVerticalDirection
        func expandedLength(_ tuning: RangeTuningParameters) -> CGFloat {
            let rect = bounds.expandedToRange(
                tuning,
                scrollableDirections: update.scrollableDirections,
                scrollDirection: direction
            )
            return vertical ? rect.height : rect.width
        }
        func leadingRatio(_ tuning: RangeTuningParameters) -> CGFloat {
            let total = tuning.leadingBufferScreenfuls + tuning.trailingBufferScreenfuls
            return total != 0 ? tuning.leadingBufferScreenfuls / total : 0
        }

        let visible = expandedLength(.zero)
        let display = expandedLength(update.displayTuningParameters)
        let preload = expandedLength(update.preloadTuningParameters)
        let displayLarger = display >= preload
        let maxLength = displayLarger ? display : preload
        self.init(
            visibleRatio: visible / maxLength,
            displayRatio: displayLarger ? 1 : display / maxLength,
            preloadRatio: displayLarger ? preload / maxLength : 1,
            leadingDisplayRatio: leadingRatio(update.displayTuningParameters),
            leadingPreloadRatio: leadingRatio(update.preloadTuningParameters),
            scrollDirection: direction
        )
    }

    package func rangeFrames(
        barWidth: CGFloat,
        originY: CGFloat,
        rectHeight: CGFloat = 9,
        horizontalInset: CGFloat = 10
    ) -> (visible: CGRect, display: CGRect, preload: CGRect) {
        let usableWidth = barWidth - 2 * horizontalInset
        let visibleDim = usableWidth * visibleRatio
        let displayDim = usableWidth * displayRatio
        let preloadDim = usableWidth * preloadRatio
        var visibleOrigin: CGFloat = 0
        var displayOrigin: CGFloat = 0
        var preloadOrigin: CGFloat = 0

        let leadsBackward = scrollDirection.contains(.left) || scrollDirection.contains(.up)
        let leadsForward = !leadsBackward && (scrollDirection.contains(.right) || scrollDirection.contains(.down))
        if leadsBackward || leadsForward {
            let displayFactor = leadsBackward ? leadingDisplayRatio : 1 - leadingDisplayRatio
            let preloadFactor = leadsBackward ? leadingPreloadRatio : 1 - leadingPreloadRatio
            if displayRatio == 1 {
                visibleOrigin = (displayDim - visibleDim) * displayFactor
                preloadOrigin = visibleOrigin - (preloadDim - visibleDim) * preloadFactor
            } else {
                visibleOrigin = (preloadDim - visibleDim) * preloadFactor
                displayOrigin = visibleOrigin - (displayDim - visibleDim) * displayFactor
            }
        }

        return (
            visible: CGRect(x: horizontalInset + visibleOrigin, y: originY, width: visibleDim, height: rectHeight),
            display: CGRect(x: horizontalInset + displayOrigin, y: originY, width: displayDim, height: rectHeight),
            preload: CGRect(x: horizontalInset + preloadOrigin, y: originY, width: preloadDim, height: rectHeight)
        )
    }
}

package enum RangeDebugOverlayLayout {
    package static let inset: CGFloat = 10
    package static let widthDivisor: CGFloat = 3
    package static let barThickness: CGFloat = 24
    package static let minimumVisibleInset: CGFloat = 40

    package static func initialFrame(windowSize: CGSize) -> CGRect {
        let width = windowSize.width / widthDivisor
        return CGRect(x: windowSize.width - width - inset, y: windowSize.height - inset, width: width, height: 0)
    }

    package static func overlayFrame(current: CGRect, visibleBarCount: Int) -> CGRect {
        let totalHeight = barThickness * CGFloat(visibleBarCount)
        return CGRect(
            x: current.origin.x,
            y: current.origin.y + current.size.height - totalHeight,
            width: current.size.width,
            height: totalHeight
        )
    }

    package static func clampedCenter(
        _ center: CGPoint,
        translation: CGPoint,
        overlaySize: CGSize,
        superviewSize: CGSize
    ) -> CGPoint {
        func clampAxis(_ value: CGFloat, extent: CGFloat, limit: CGFloat) -> CGFloat {
            min(max(value, -extent / 2 + minimumVisibleInset), limit + extent / 2 - minimumVisibleInset)
        }
        return CGPoint(
            x: clampAxis(center.x + translation.x, extent: overlaySize.width, limit: superviewSize.width),
            y: clampAxis(center.y + translation.y, extent: overlaySize.height, limit: superviewSize.height)
        )
    }
}

@MainActor package final class RangeDebugOverlayView: UIView {
    package private(set) static var shared: RangeDebugOverlayView?
    package private(set) var bars: [RangeDebugBarNode] = []
    var isAnimating = false

    package static func sharedIfEnabled(in window: UIWindow? = nil) -> RangeDebugOverlayView? {
        if shared == nil, DebugOverlays.showsRangeOverlay {
            let overlay = RangeDebugOverlayView(frame: .zero)
            if let host = window ?? keyWindow {
                overlay.frame = RangeDebugOverlayLayout.initialFrame(windowSize: host.bounds.size)
                host.addSubview(overlay)
            }
            shared = overlay
        }
        return shared
    }

    package static func tearDown() {
        shared?.removeFromSuperview()
        shared = nil
    }

    package static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first?.keyWindow
    }

    package override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.4)
        layer.zPosition = 1000
        clipsToBounds = true
        if frame == .zero {
            self.frame = RangeDebugOverlayLayout.initialFrame(windowSize: Self.keyWindow?.bounds.size ?? .zero)
        }
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(overlayWasPanned(_:))))
    }

    @available(*, unavailable) package required init?(coder: NSCoder) {
        fatalError("not used")
    }

    package func addRangeController(_ source: any RangeDebugSource) {
        guard !bars.contains(where: { $0.source === source }) else { return }
        let bar = RangeDebugBarNode()
        bar.source = source
        bars.append(bar)
        addSubview(bar.view)

        if !isAnimating {
            layoutToFitAllBars(except: 1)
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: .beginFromCurrentState) {
            self.isAnimating = true
            self.layoutToFitAllBars(except: 0)
        } completion: { _ in
            self.isAnimating = false
        }
    }

    package func updateRangeController(_ source: any RangeDebugSource, with update: RangeDebugUpdate) {
        bar(for: source)?.update(with: RangeDebugBarMetrics(update: update, bounds: bounds))
        setNeedsLayout()
    }

    package func bar(for source: any RangeDebugSource) -> RangeDebugBarNode? {
        var result: RangeDebugBarNode?
        for bar in bars.reversed() {
            guard let barSource = bar.source else {
                bar.destroyOnLayout = true
                setNeedsLayout()
                continue
            }
            if barSource.rangeDebugInterfaceState.isDisjoint(with: [.visible, .display]) {
                setNeedsLayout()
            }
            if barSource === source {
                result = bar
            }
        }
        return result
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        UIView.animate(withDuration: 0.2, delay: 0, options: .beginFromCurrentState) {
            self.layoutToFitAllBars(except: 0)
        }
    }

    package func layoutToFitAllBars(except barsToClip: Int) {
        let thickness = RangeDebugOverlayLayout.barThickness
        var barRect = CGRect(x: 0, y: bounds.height - thickness, width: bounds.width, height: thickness)
        var displayedBars: [RangeDebugBarNode] = []

        for bar in bars {
            bar.frame = barRect
            if !(bar.source?.rangeDebugInterfaceState.contains(.visible) ?? false) {
                if bar.destroyOnLayout, bar.alpha == 0 {
                    bars.removeAll { $0 === bar }
                    bar.view.removeFromSuperview()
                } else {
                    bar.alpha = 0
                }
            } else {
                bar.alpha = 1
                barRect.origin.y -= thickness
                displayedBars.append(bar)
            }
        }

        guard barsToClip == 0 else { return }
        let newFrame = RangeDebugOverlayLayout.overlayFrame(current: frame, visibleBarCount: displayedBars.count)
        let heightChange = frame.height - newFrame.height
        frame = newFrame
        for bar in displayedBars {
            bar.frame.origin.y -= heightChange
        }
    }

    @objc func overlayWasPanned(_ recognizer: UIPanGestureRecognizer) {
        guard let view = recognizer.view, let superview = view.superview else { return }
        view.center = RangeDebugOverlayLayout.clampedCenter(
            view.center,
            translation: recognizer.translation(in: view),
            overlaySize: view.bounds.size,
            superviewSize: superview.bounds.size
        )
        recognizer.setTranslation(.zero, in: view)
    }

    @MainActor package enum Reporter {
        package static func rangeControllerDidStart(_ source: any RangeDebugSource) {
            RangeDebugOverlayView.sharedIfEnabled()?.addRangeController(source)
        }

        package static func rangeController(_ source: any RangeDebugSource, didUpdate update: RangeDebugUpdate) {
            RangeDebugOverlayView.sharedIfEnabled()?.updateRangeController(source, with: update)
        }

        package static func setNeedsLayout() {
            RangeDebugOverlayView.sharedIfEnabled()?.setNeedsLayout()
        }
    }

    package struct Observer: RangeControllerDebugObserving {
        package init() {}

        package func rangeControllerDidStart(_ rangeController: RangeController) {
            Reporter.rangeControllerDidStart(rangeController)
        }

        package func rangeController(
            _ rangeController: RangeController,
            didUpdateWithScrollableDirections scrollableDirections: ScrollDirection,
            scrollDirection: ScrollDirection,
            rangeMode: LayoutRangeMode,
            displayTuningParameters: RangeTuningParameters,
            preloadTuningParameters: RangeTuningParameters,
            interfaceState: InterfaceState
        ) {
            Reporter.rangeController(rangeController, didUpdate: RangeDebugUpdate(
                scrollableDirections: scrollableDirections,
                scrollDirection: scrollDirection,
                rangeMode: rangeMode,
                displayTuningParameters: displayTuningParameters,
                preloadTuningParameters: preloadTuningParameters,
                interfaceState: interfaceState
            ))
        }

        package func rangeControllerNeedsDebugLayout() {
            Reporter.setNeedsLayout()
        }
    }
}

package final class RangeDebugBarNode: Node {
    package weak var source: (any RangeDebugSource)?
    package var destroyOnLayout = false
    package var debugString: String?
    package private(set) var metrics = RangeDebugBarMetrics(
        visibleRatio: 0, displayRatio: 0, preloadRatio: 0,
        leadingDisplayRatio: 0, leadingPreloadRatio: 0, scrollDirection: []
    )
    var isFirstLayoutOfRects = true

    let titleNode = TextNode()
    let leadingArrowNode = TextNode()
    let trailingArrowNode = TextNode()
    let visibleRectNode = ImageNode()
    let displayRectNode = ImageNode()
    let preloadRectNode = ImageNode()

    nonisolated override init() {
        super.init()
        for label in [titleNode, leadingArrowNode, trailingArrowNode] {
            add(subnode: label)
        }
        for (rangeNode, color) in [
            (preloadRectNode, UIColor.orange),
            (displayRectNode, .yellow),
            (visibleRectNode, .green),
        ] {
            rangeNode.image = UIImage.resizableRoundedImage(
                cornerRadius: 3,
                cornerColor: .clear,
                fillColor: color.withAlphaComponent(0.5),
                borderColor: UIColor.black.withAlphaComponent(0.9),
                borderWidth: 1,
                roundedCorners: .allCorners
            )
            add(subnode: rangeNode)
        }
    }

    package func update(with metrics: RangeDebugBarMetrics) {
        self.metrics = metrics
        setNeedsLayout()
    }

    package override func layout() {
        super.layout()

        let boundsSize = bounds.size
        let subCellHeight: CGFloat = 9
        let horizontalInset: CGFloat = 10
        updateLabels(size: subCellHeight)
        updateSubviewOrder()

        let unconstrained = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let titleSize = titleNode.measure(sizeRange: SizeRange(min: .zero, max: unconstrained)).size
        titleNode.frame = CGRect(
            x: (boundsSize.width - titleSize.width) / 2,
            y: 0,
            width: titleSize.width,
            height: titleSize.height
        )

        let arrowY = titleSize.height
        let arrowSize = CGSize(width: horizontalInset, height: boundsSize.height / 2)
        leadingArrowNode.frame = CGRect(origin: CGPoint(x: 0, y: arrowY), size: arrowSize)
        trailingArrowNode.frame = CGRect(
            origin: CGPoint(x: boundsSize.width - horizontalInset, y: arrowY),
            size: arrowSize
        )

        let frames = metrics.rangeFrames(
            barWidth: boundsSize.width,
            originY: arrowY,
            rectHeight: subCellHeight,
            horizontalInset: horizontalInset
        )
        let animate = !isFirstLayoutOfRects
        UIView.animate(withDuration: animate ? 0.3 : 0, delay: 0, options: .layoutSubviews) {
            self.visibleRectNode.frame = frames.visible
            self.displayRectNode.frame = frames.display
            self.preloadRectNode.frame = frames.preload
        }

        if !animate {
            let rangeNodes = [visibleRectNode, displayRectNode, preloadRectNode]
            for rangeNode in rangeNodes {
                rangeNode.alpha = 0
            }
            UIView.animate(withDuration: 0.3) {
                for rangeNode in rangeNodes {
                    rangeNode.alpha = 1
                }
            }
        }
        isFirstLayoutOfRects = false
    }

    private func updateLabels(size: CGFloat) {
        debugString = debugString ?? source?.rangeDebugName
        if let debugString {
            titleNode.attributedText = Self.whiteText(debugString, size: size)
        }

        let direction = metrics.scrollDirection
        if direction.containsVerticalDirection {
            leadingArrowNode.attributedText = Self.whiteText("▲", size: size)
            trailingArrowNode.attributedText = Self.whiteText("▼", size: size)
        } else if direction.containsHorizontalDirection {
            leadingArrowNode.attributedText = Self.whiteText("◀︎", size: size)
            trailingArrowNode.attributedText = Self.whiteText("▶︎", size: size)
        }
        leadingArrowNode.isHidden = direction != .left && direction != .up
        trailingArrowNode.isHidden = direction != .right && direction != .down
    }

    private func updateSubviewOrder() {
        guard isLoaded else { return }
        let backmost = metrics.preloadRatio == 1 ? preloadRectNode : displayRectNode
        if backmost.isLoaded {
            view.sendSubviewToBack(backmost.view)
        }
        if visibleRectNode.isLoaded {
            view.bringSubviewToFront(visibleRectNode.view)
        }
    }

    nonisolated static func whiteText(_ string: String, size: CGFloat) -> AttributedText {
        AttributedText(
            string: string,
            attributes: [.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: size)]
        )
    }
}
