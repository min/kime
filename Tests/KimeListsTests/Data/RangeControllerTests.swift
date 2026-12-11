import Foundation
@testable import KimeCore
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New suite (no upstream test file): pins `RangeController` against upstream
// Details/ASRangeController.mm. The range controller runs against hand-written fakes:
// `RangeControllerTestsDataSource` (visible elements, owner state, element map, scroll direction),
// `RangeControllerTestsDelegate`, and `RangeControllerTestsLayoutSource`, a fake layout-attribute
// provider that decides the display and preload sets from the requested scroll direction, range
// mode and range type. Cells are real `CellNode`s allocated through `CellElement.make(...)` in a
// `CellElementMap` built with KimeData's package `MutableElementMap`.
//
// The memory-warning and background handlers act on every live range controller in the process
// (upstream's `allRangeControllersWeakSet`); the tests that call them restore foreground state.

// MARK: - Fakes

@MainActor private final class RangeControllerTestsDataSource: RangeControllerDataSource {
    var visible: Set<CellElement> = []
    var direction: ScrollDirection = []
    var ownerInterfaceState: InterfaceState = .inHierarchy
    var map = CellElementMap()

    func visibleElements(for rangeController: RangeController) -> Set<CellElement> {
        visible
    }

    func scrollDirection(for rangeController: RangeController) -> ScrollDirection {
        direction
    }

    func interfaceState(for rangeController: RangeController) -> InterfaceState {
        ownerInterfaceState
    }

    func elementMap(for rangeController: RangeController) -> CellElementMap {
        map
    }

    var nameForRangeControllerDataSource: String {
        "RangeControllerTestsDataSource"
    }
}

@MainActor private final class RangeControllerTestsDelegate: RangeControllerDelegate {
    var shouldUpdate = true
    var receivedChangeSets = 0

    func rangeController(
        _ rangeController: RangeController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    ) {
        receivedChangeSets += 1
        updates()
        var changeSet = changeSet
        changeSet.executeCompletionHandler(finished: true)
    }

    func rangeControllerShouldUpdateRanges(_ rangeController: RangeController) -> Bool {
        shouldUpdate
    }
}

/// One request the range controller made of the layout source.
private struct RangeRequest: Equatable {
    var direction: ScrollDirection
    var mode: LayoutRangeMode
    /// `nil` for `allElements` (both ranges at once).
    var type: LayoutRangeType?
}

/// Fake layout-attribute provider: `ranges` decides the elements for a direction, mode and type.
@MainActor private final class RangeControllerTestsLayoutSource: RangeLayoutSource {
    var tuningParameters: RangeTuningTable = .default
    var requests: [RangeRequest] = []
    var ranges: (ScrollDirection, LayoutRangeMode, LayoutRangeType) -> Set<CellElement> = { _, _, _ in [] }

    func elements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType,
        map: CellElementMap
    ) -> Set<CellElement> {
        requests.append(RangeRequest(direction: scrollDirection, mode: rangeMode, type: rangeType))
        return ranges(scrollDirection, rangeMode, rangeType)
    }

    func allElements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        map: CellElementMap
    ) -> RangeElements<CellElementPayload> {
        requests.append(RangeRequest(direction: scrollDirection, mode: rangeMode, type: nil))
        return RangeElements(
            display: ranges(scrollDirection, rangeMode, .display),
            preload: ranges(scrollDirection, rangeMode, .preload)
        )
    }
}

/// A data controller source that is never asked anything (the range controller only forwards the
/// data controller's delegate call).
@MainActor private final class RangeControllerTestsDataControllerSource: DataControllerSource {
    func dataController(
        _ dataController: DataController,
        nodeBlockAt indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool) {
        ({ CellNode() }, true)
    }

    func dataController(_ dataController: DataController, rowsInSection section: Int) -> Int {
        0
    }

    func numberOfSections(in dataController: DataController) -> Int {
        0
    }

    func dataController(
        _ dataController: DataController,
        presentedSizeFor element: CellElement,
        matches size: CGSize
    ) -> Bool {
        true
    }

    func dataController(
        _ dataController: DataController,
        nodeModelForItemAt indexPath: IndexPath
    ) -> (any Sendable)? {
        nil
    }

    func dataController(
        _ dataController: DataController,
        shouldSynchronouslyProcess changeSet: HierarchyChangeSet
    ) -> Bool {
        false
    }

    var dataControllerShouldEagerlyLayoutNodes: Bool {
        true
    }

    var dataControllerShouldSerializeNodeCreation: Bool {
        false
    }

    func dataController(
        _ dataController: DataController,
        constrainedSizeForNodeAt indexPath: IndexPath
    ) -> SizeRange {
        .unconstrained
    }
}

// MARK: - Fixture

/// Ten allocated, range-managed cells in one section, wired to a range controller.
@MainActor private struct RangeFixture {
    let elements: [CellElement]
    let rangeController = RangeController()
    let dataSource = RangeControllerTestsDataSource()
    let delegate = RangeControllerTestsDelegate()
    let layoutSource = RangeControllerTestsLayoutSource()

    init(itemCount: Int = 10) {
        var mutable = MutableElementMap<CellElementPayload>(sections: [], items: [], supplementaryElements: [:])
        mutable.insertSection(Section(sectionID: 0), at: 0)
        mutable.insertEmptySectionsOfItems(at: IndexSet(integer: 0))
        var elements: [CellElement] = []
        for item in 0..<itemCount {
            let element = CellElement.make(
                nodeModel: nil,
                cellFactory: { CellNode() },
                supplementaryElementKind: nil,
                constrainedSize: .unconstrained,
                owningNode: nil,
                traitCollection: .default
            )
            mutable.insert(element, at: ip(0, item))
            element.node.enterHierarchyState(.rangeManaged)
            elements.append(element)
        }
        self.elements = elements
        dataSource.map = mutable.snapshot()
        rangeController.dataSource = dataSource
        rangeController.delegate = delegate
        rangeController.layoutSource = layoutSource
    }

    func node(_ item: Int) -> CellNode {
        elements[item].node
    }

    func set(_ items: Range<Int>) -> Set<CellElement> {
        Set(items.map { elements[$0] })
    }

    /// Display = items 0..<4 and preload = items 0..<6 for every direction and mode.
    func useDefaultRanges() {
        let display = set(0..<4)
        let preload = set(0..<6)
        layoutSource.ranges = { _, _, type in type == .display ? display : preload }
    }
}

/// Records non-fatal assertions for the duration of `body` (the handler is process-wide, so counts
/// are lower bounds).
@MainActor private func withNonFatalAssertionsRecorded(_ body: (CallRecorder<NonFatalError>) -> Void) {
    let reported = CallRecorder<NonFatalError>()
    let previous = NonFatalAssertion.handler
    NonFatalAssertion.handler = { reported.append($0) }
    defer { NonFatalAssertion.handler = previous }
    body(reported)
}

private let visibleState: InterfaceState = [.measureLayout, .visible, .display, .preload]
private let displayState: InterfaceState = [.measureLayout, .display, .preload]
private let preloadState: InterfaceState = [.measureLayout, .preload]

// Serialized: the memory-warning and app-lifecycle handlers reach every live range controller (as
// upstream's class methods did), so they must not run while another test of this suite is suspended.
@Suite(.serialized) @MainActor struct RangeControllerTests {
    // MARK: Range mode selection

    // new: `.minimum` when the owner is not visible or on the first update, `.full` otherwise
    // (upstream `+rangeModeForInterfaceState:currentRangeMode:`, `+isFirstRangeUpdateForRangeMode:`).
    @Test(arguments: [
        (InterfaceState.inHierarchy, LayoutRangeMode.unspecified, LayoutRangeMode.minimum),
        (InterfaceState.inHierarchy, LayoutRangeMode.minimum, LayoutRangeMode.full),
        (InterfaceState.inHierarchy, LayoutRangeMode.full, LayoutRangeMode.full),
        (InterfaceState.inHierarchy, LayoutRangeMode.visibleOnly, LayoutRangeMode.full),
        (InterfaceState.inHierarchy, LayoutRangeMode.lowMemory, LayoutRangeMode.full),
        (InterfaceState([.measureLayout, .preload, .display]), LayoutRangeMode.full, LayoutRangeMode.minimum),
        (InterfaceState([.measureLayout, .preload]), LayoutRangeMode.minimum, LayoutRangeMode.minimum),
        (InterfaceState(), LayoutRangeMode.full, LayoutRangeMode.minimum),
        (InterfaceState(), LayoutRangeMode.unspecified, LayoutRangeMode.minimum),
    ])
    func rangeModeSelection(ownerState: InterfaceState, current: LayoutRangeMode, expected: LayoutRangeMode) {
        #expect(RangeController.rangeMode(for: ownerState, currentRangeMode: current) == expected)
    }

    // MARK: Interface state table

    // new: per-node state for a visible owner (upstream `_updateVisibleNodeIndexPaths`, the
    // `ASInterfaceStateIncludesVisible(selfInterfaceState)` branch: always MeasureLayout; visible →
    // Visible | Display | Preload; otherwise Preload / Display from the ranges).
    @Test(arguments: [
        (true, true, true, visibleState),
        (true, false, false, visibleState),
        (true, false, true, visibleState),
        (false, true, true, displayState),
        (false, true, false, InterfaceState([.measureLayout, .display])),
        (false, false, true, preloadState),
        (false, false, false, InterfaceState.measureLayout),
    ])
    func interfaceStateForVisibleOwner(visible: Bool, inDisplay: Bool, inPreload: Bool, expected: InterfaceState) {
        let state = RangeController.interfaceState(
            forNodeVisible: visible,
            inDisplayRange: inDisplay,
            inPreloadRange: inPreload,
            ownerInterfaceState: .inHierarchy
        )
        #expect(state == expected)
    }

    // new: per-node state for an owner that is not visible (upstream `_updateVisibleNodeIndexPaths`,
    // the else branch: never Visible; visible-range nodes get Preload | Display, display-range nodes
    // Preload, everything else MeasureLayout only).
    @Test(arguments: [
        (true, true, true, InterfaceState([.measureLayout, .preload, .display])),
        (true, false, false, InterfaceState([.measureLayout, .preload, .display])),
        (false, true, true, preloadState),
        (false, true, false, preloadState),
        (false, false, true, InterfaceState.measureLayout),
        (false, false, false, InterfaceState.measureLayout),
    ])
    func interfaceStateForInvisibleOwner(visible: Bool, inDisplay: Bool, inPreload: Bool, expected: InterfaceState) {
        let state = RangeController.interfaceState(
            forNodeVisible: visible,
            inDisplayRange: inDisplay,
            inPreloadRange: inPreload,
            ownerInterfaceState: [.measureLayout, .preload, .display]
        )
        #expect(state == expected)
    }

    // MARK: Range updates

    // new: first update with a visible owner uses `.minimum`, fetches both ranges in one pass (display
    // and preload tunings differ and are non-zero) and assigns Visible / Display / Preload
    // (upstream `_updateVisibleNodeIndexPaths`, `optimizedLoadingOfBothRanges`).
    @Test func firstUpdateAssignsStatesFromRanges() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)

        fixture.rangeController.updateRanges()

        #expect(fixture.rangeController.currentRangeMode == .minimum)
        #expect(fixture.layoutSource.requests.contains { $0.mode == .minimum && $0.type == nil })
        for item in 0..<2 {
            #expect(fixture.node(item).interfaceState == visibleState)
        }
        for item in 2..<4 {
            #expect(fixture.node(item).interfaceState == displayState)
        }
        for item in 4..<6 {
            #expect(fixture.node(item).interfaceState == preloadState)
        }
        for item in 6..<10 {
            #expect(!fixture.node(item).interfaceState.contains(.preload))
            #expect(!fixture.node(item).interfaceState.contains(.display))
            #expect(!fixture.node(item).isVisible)
        }
        #expect(fixture.rangeController.visibleNodes.count == 2)
        #expect(fixture.rangeController.rangeUpdateCount >= 1)
    }

    // new: with no scroll direction the ranges point down/right (upstream `_previousScrollDirection`
    // defaults to Down | Right); a reported direction is passed to the layout source and remembered.
    @Test func scrollDirectionPassedToLayoutSource() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)

        fixture.rangeController.updateRanges()
        #expect(fixture.layoutSource.requests.last?.direction == [.down, .right])

        fixture.dataSource.direction = .up
        fixture.rangeController.updateRanges()
        #expect(fixture.layoutSource.requests.last?.direction == .up)

        fixture.dataSource.direction = []
        fixture.rangeController.updateRanges()
        #expect(fixture.layoutSource.requests.last?.direction == .up)
    }

    // new: the fake provider decides the ranges per direction; scrolling up moves the display
    // range and nodes that left it drop Display (upstream: nodes from `_allPreviousIndexPaths` are
    // revisited and reset).
    @Test func rangesFollowScrollDirection() {
        let fixture = RangeFixture()
        let downDisplay = fixture.set(4..<8)
        let upDisplay = fixture.set(0..<6)
        fixture.layoutSource.ranges = { direction, _, _ in
            direction.contains(.up) ? upDisplay : downDisplay
        }
        // Equal display and preload tunings: the controller asks for the display range only.
        fixture.layoutSource.tuningParameters[.minimum, .preload] = fixture.layoutSource.tuningParameters[
            .minimum,
            .display
        ]
        fixture.dataSource.visible = fixture.set(4..<6)
        fixture.dataSource.direction = .down

        fixture.rangeController.updateRanges()
        #expect(fixture.node(7).interfaceState == displayState)
        #expect(!fixture.node(0).isDisplaying)

        fixture.dataSource.direction = .up
        fixture.rangeController.updateRanges()
        #expect(fixture.node(0).interfaceState == displayState)
        #expect(fixture.node(4).interfaceState == visibleState)
        #expect(fixture.node(7).interfaceState == .measureLayout)
    }

    // new: equal display and preload tunings ask the layout source for the display range only and
    // reuse it as the preload range (upstream `equalDisplayPreload`).
    @Test func equalTuningsFetchDisplayRangeOnly() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.layoutSource.tuningParameters[.minimum, .preload] = fixture.layoutSource.tuningParameters[
            .minimum,
            .display
        ]
        fixture.dataSource.visible = fixture.set(0..<2)

        fixture.rangeController.updateRanges()

        #expect(fixture.layoutSource.requests == [RangeRequest(
            direction: [.down, .right],
            mode: .minimum,
            type: .display
        )])
        // Preload == display (items 0..<4), so items 4 and 5 are not preloaded.
        #expect(fixture.node(3).interfaceState == displayState)
        #expect(!fixture.node(4).isPreloading)
    }

    // new: an owner that is not visible marks nothing Visible; visible-range nodes get Display |
    // Preload, display-range nodes Preload only (upstream `_updateVisibleNodeIndexPaths` else branch).
    @Test func invisibleOwnerMarksNothingVisible() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.ownerInterfaceState = [.measureLayout, .preload, .display]
        fixture.dataSource.visible = fixture.set(0..<2)

        fixture.rangeController.updateRanges()

        #expect(fixture.rangeController.currentRangeMode == .minimum)
        for item in 0..<2 {
            #expect(fixture.node(item).interfaceState == [.measureLayout, .preload, .display])
        }
        for item in 2..<4 {
            #expect(fixture.node(item).interfaceState == preloadState)
        }
        #expect(!fixture.node(4).isPreloading)
        #expect(fixture.rangeController.visibleNodes.isEmpty)
    }

    // new: with nothing visible the controller asks for the `.visibleOnly` display range, takes it as
    // the visible set and returns without touching other states; nodes no longer visible exit Visible
    // (upstream `_updateVisibleNodeIndexPaths` `visibleElements.count == 0` branch and `_setVisibleNodes:`).
    @Test func nothingVisibleUsesVisibleOnlyRange() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)
        fixture.rangeController.updateRanges()
        #expect(fixture.node(0).isVisible)

        fixture.dataSource.visible = []
        let visibleOnly = fixture.set(1..<2)
        fixture.layoutSource.ranges = { _, mode, type in
            mode == .visibleOnly && type == .display ? visibleOnly : []
        }
        fixture.layoutSource.requests = []
        fixture.rangeController.updateRanges()

        #expect(fixture.layoutSource.requests == [RangeRequest(
            direction: [.down, .right],
            mode: .visibleOnly,
            type: .display
        )])
        #expect(!fixture.node(0).isVisible)
        #expect(fixture.node(1).isVisible)
        #expect(fixture.rangeController.visibleNodes.count == 1)
        // Display/preload states are left alone by this early return.
        #expect(fixture.node(2).interfaceState == displayState)
        #expect(fixture.rangeController.currentRangeMode == .minimum)
    }

    // new: a delegate that refuses range updates makes `updateRanges()` a no-op (upstream
    // `rangeControllerShouldUpdateRanges:`).
    @Test func delegateCanRefuseRangeUpdates() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)
        fixture.delegate.shouldUpdate = false

        fixture.rangeController.updateRanges()

        #expect(fixture.layoutSource.requests.isEmpty)
        #expect(fixture.node(0).interfaceState == [])
        #expect(fixture.rangeController.currentRangeMode == .unspecified)
    }

    // MARK: Forced range mode

    // new: `update(rangeMode:)` sets the mode, schedules an update, and the next update uses
    // that mode even though the automatic rule would pick another (upstream
    // `updateCurrentRangeWithMode:` + `_preserveCurrentRangeMode`).
    @Test func updateCurrentRangeForcesMode() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)
        fixture.rangeController.updateRanges()
        #expect(fixture.rangeController.currentRangeMode == .minimum)

        fixture.rangeController.update(rangeMode: .full)
        #expect(fixture.rangeController.currentRangeMode == .full)
        #expect(fixture.rangeController.preservesCurrentRangeMode)
        #expect(fixture.rangeController.needsRangeUpdate)

        fixture.layoutSource.requests = []
        fixture.rangeController.updateIfNeeded()
        #expect(fixture.layoutSource.requests.allSatisfy { $0.mode == .full })
        #expect(!fixture.layoutSource.requests.isEmpty)
        #expect(fixture.rangeController.currentRangeMode == .full)
        #expect(!fixture.rangeController.preservesCurrentRangeMode)
        #expect(!fixture.rangeController.needsRangeUpdate)
    }

    // new: forcing the current mode again does not schedule another update (upstream only calls
    // `setNeedsUpdate` when `_currentRangeMode != rangeMode`).
    @Test func updateCurrentRangeWithSameModeDoesNotSchedule() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)
        fixture.rangeController.updateRanges()

        fixture.rangeController.update(rangeMode: .minimum)
        #expect(!fixture.rangeController.needsRangeUpdate)
        #expect(fixture.rangeController.preservesCurrentRangeMode)
    }

    // new: `setNeedsUpdate()` coalesces into one update on a later main-queue turn (upstream
    // `setNeedsUpdate` → `dispatch_async(main)` → `updateIfNeeded`).
    @Test func setNeedsUpdateRunsOnNextMainTurn() async {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)

        fixture.rangeController.setNeedsUpdate()
        fixture.rangeController.setNeedsUpdate()
        #expect(fixture.rangeController.needsRangeUpdate)
        #expect(fixture.node(0).interfaceState == [])

        #expect(await waitUntil { !fixture.rangeController.needsRangeUpdate })
        #expect(fixture.node(0).interfaceState == visibleState)
        #expect(fixture.rangeController.rangeUpdateCount == 1)
    }

    // MARK: Low memory

    // new: `.lowMemory` empties the display range: nodes leave Display, preload shrinks to the
    // visible set (zero lowMemory preload tuning) and the layout source is never asked for a
    // low-memory display range (upstream `emptyDisplayRange`, `equalPreloadVisible`).
    @Test func lowMemoryEmptiesDisplayRange() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)
        fixture.rangeController.updateRanges()
        #expect(fixture.node(3).isDisplaying)

        fixture.layoutSource.requests = []
        fixture.rangeController.update(rangeMode: .lowMemory)
        fixture.rangeController.updateIfNeeded()

        #expect(fixture.rangeController.currentRangeMode == .lowMemory)
        #expect(!fixture.layoutSource.requests.contains { $0.mode == .lowMemory && $0.type != .preload })
        for item in 0..<2 {
            #expect(fixture.node(item).interfaceState == visibleState)
        }
        for item in 2..<6 {
            #expect(fixture.node(item).interfaceState == .measureLayout)
        }
    }

    // new: with an owner that is not visible, `.lowMemory` keeps even the visible-range nodes out of
    // Display (upstream: `if (rangeMode != ASLayoutRangeModeLowMemory) interfaceState |= Display`).
    @Test func lowMemoryInvisibleOwnerKeepsVisibleRangeOutOfDisplay() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.ownerInterfaceState = [.measureLayout, .preload, .display]
        fixture.dataSource.visible = fixture.set(0..<2)
        fixture.rangeController.updateRanges()
        #expect(fixture.node(0).isDisplaying)

        fixture.rangeController.update(rangeMode: .lowMemory)
        fixture.rangeController.updateIfNeeded()

        for item in 0..<2 {
            #expect(fixture.node(item).interfaceState == preloadState)
        }
        #expect(!fixture.node(2).isDisplaying)
    }

    // MARK: Memory warnings and app lifecycle

    // new: a memory warning moves a displaying owner to `.visibleOnly` and a non-displaying one to
    // `rangeModeForMemoryWarnings` (`.lowMemory`), updating at once (upstream `+didReceiveMemoryWarning:`).
    @Test func memoryWarningAppliesReducedModes() {
        #expect(RangeController.rangeModeForMemoryWarnings == .lowMemory)

        let displaying = RangeFixture()
        displaying.useDefaultRanges()
        displaying.dataSource.visible = displaying.set(0..<2)
        displaying.rangeController.updateRanges()

        let offscreen = RangeFixture()
        offscreen.useDefaultRanges()
        offscreen.dataSource.ownerInterfaceState = [.measureLayout, .preload]
        offscreen.dataSource.visible = offscreen.set(0..<2)
        offscreen.rangeController.updateRanges()
        #expect(offscreen.node(0).isDisplaying)

        RangeController.handleMemoryWarning()

        #expect(displaying.rangeController.currentRangeMode == .visibleOnly)
        #expect(displaying.node(0).isVisible)
        #expect(offscreen.rangeController.currentRangeMode == .lowMemory)
        #expect(!offscreen.node(0).isDisplaying)
        #expect(!offscreen.rangeController.needsRangeUpdate)
    }

    // new: entering the background moves a visible owner to `.visibleOnly`, strips Visible from its
    // cells (the owner counts as invisible while backgrounded), and foregrounding restores
    // `.minimum` and Visible (upstream `+didEnterBackground:`, `+willEnterForeground:`, `-interfaceState`).
    @Test func backgroundAndForegroundHandlers() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.visible = fixture.set(0..<2)
        fixture.rangeController.updateRanges()
        #expect(fixture.node(0).isVisible)

        RangeController.handleApplicationDidEnterBackground()
        defer { RangeController.handleApplicationWillEnterForeground() }

        #expect(fixture.rangeController.currentRangeMode == .visibleOnly)
        #expect(!fixture.node(0).isVisible)
        #expect(fixture.node(0).interfaceState == [.measureLayout, .preload, .display])

        RangeController.handleApplicationWillEnterForeground()
        #expect(fixture.rangeController.currentRangeMode == .minimum)
        #expect(fixture.node(0).interfaceState == visibleState)
    }

    // new: a non-visible owner is culled to `.lowMemory` in the background and comes back as
    // `.visibleOnly` (upstream `+didEnterBackground:` / `+willEnterForeground:` non-visible branches).
    @Test func backgroundCullsInvisibleOwnerToLowMemory() {
        let fixture = RangeFixture()
        fixture.useDefaultRanges()
        fixture.dataSource.ownerInterfaceState = [.measureLayout, .preload, .display]
        fixture.dataSource.visible = fixture.set(0..<2)
        fixture.rangeController.updateRanges()

        RangeController.handleApplicationDidEnterBackground()
        defer { RangeController.handleApplicationWillEnterForeground() }
        #expect(fixture.rangeController.currentRangeMode == .lowMemory)
        #expect(!fixture.node(0).isDisplaying)

        RangeController.handleApplicationWillEnterForeground()
        #expect(fixture.rangeController.currentRangeMode == .visibleOnly)
    }

    // MARK: Tuning

    // new: tuning parameters are read from and written to the layout source (upstream
    // `-tuningParametersForRangeMode:rangeType:` / `-setTuningParameters:forRangeMode:rangeType:`).
    @Test func tuningGetAndSet() {
        let fixture = RangeFixture()
        #expect(fixture.rangeController.tuningParameters(for: .full, rangeType: .display)
            == RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 0.5))
        #expect(fixture.rangeController.tuningParameters(for: .minimum, rangeType: .preload)
            == RangeTuningParameters(leadingBufferScreenfuls: 0.5, trailingBufferScreenfuls: 0.25))

        let custom = RangeTuningParameters(leadingBufferScreenfuls: 3, trailingBufferScreenfuls: 2)
        fixture.rangeController.setTuningParameters(custom, for: .full, rangeType: .preload)
        #expect(fixture.rangeController.tuningParameters(for: .full, rangeType: .preload) == custom)
        #expect(fixture.layoutSource.tuningParameters[.full, .preload] == custom)
    }

    // new: `.unspecified` is rejected with a non-fatal assertion and changes nothing (upstream
    // `ASAbstractLayoutController` asserted "Setting a range that is OOB").
    @Test func setTuningForUnspecifiedModeIsRejected() {
        let fixture = RangeFixture()
        withNonFatalAssertionsRecorded { reported in
            fixture.rangeController.setTuningParameters(
                RangeTuningParameters(leadingBufferScreenfuls: 9, trailingBufferScreenfuls: 9),
                for: .unspecified,
                rangeType: .display
            )
            #expect(reported.count >= 1)
        }
        #expect(fixture.layoutSource.tuningParameters == .default)
    }

    // MARK: Data controller delegate

    // new: processed change sets are forwarded to the delegate, which runs the updates, and a range
    // update is scheduled (upstream `dataController:updateWithChangeSet:updates:` → delegate +
    // `setNeedsUpdate`).
    @Test func forwardsDataControllerUpdates() throws {
        let fixture = RangeFixture()
        let source = RangeControllerTestsDataControllerSource()
        let dataController = DataController(dataSource: source, node: nil)
        var changeSet = HierarchyChangeSet(oldItemCounts: [])
        changeSet.reloadData()
        let completed = CallRecorder<Bool>()
        changeSet.addCompletionHandler { completed.append($0) }
        try changeSet.markCompleted(newItemCounts: [])

        var updatesRan = false
        fixture.rangeController.dataController(dataController, update: changeSet) { updatesRan = true }

        #expect(updatesRan)
        #expect(fixture.delegate.receivedChangeSets == 1)
        #expect(completed.values == [true])
        #expect(fixture.rangeController.needsRangeUpdate)
        withExtendedLifetime(source) {}
    }

    // MARK: Content views

    // new: configuring a content view removes its old subviews and adds the cell node's view; doing
    // it again is a no-op (upstream `configureContentView:forCellNode:`).
    @Test func configureContentView() {
        let fixture = RangeFixture()
        let contentView = UIView()
        let stale = UIView()
        contentView.addSubview(stale)
        let node = fixture.node(0)

        fixture.rangeController.configureContentView(contentView, for: node)
        #expect(stale.superview == nil)
        #expect(node.view.superview === contentView)
        #expect(contentView.subviews.count == 1)

        fixture.rangeController.configureContentView(contentView, for: node)
        #expect(contentView.subviews.count == 1)
        #expect(node.view.superview === contentView)
    }

    // new: when scrolling up/left, offscreen display-range nodes are visited descending so cells
    // closest to the viewport enter display and enqueue on renderQueue before farther cells.
    @Test func displayRangeVisitsNearestToViewportFirstByScrollDirection() {
        // Scrolling up: visible [4], display buffer [0, 1, 2, 3, 4] → visible 4 first, then 3, 2, 1, 0.
        let upFixture = RangeFixture(itemCount: 5)
        let upLog = CallRecorder<Int>()
        let upTokens = (0..<5).map { index in
            upFixture.node(index).observe { newState, oldState in
                if newState.contains(.display), !oldState.contains(.display) {
                    upLog.append(index)
                }
            }
        }
        upFixture.dataSource.ownerInterfaceState = .visible
        upFixture.dataSource.direction = .up
        upFixture.dataSource.visible = upFixture.set(4..<5)
        upFixture.layoutSource.ranges = { _, _, _ in upFixture.set(0..<5) }
        upFixture.rangeController.updateRanges()
        #expect(upLog.values == [4, 3, 2, 1, 0])
        withExtendedLifetime(upTokens) {}

        // Scrolling down: visible [0], display buffer [0, 1, 2, 3, 4] → visible 0 first, then 1, 2, 3, 4.
        let downFixture = RangeFixture(itemCount: 5)
        let downLog = CallRecorder<Int>()
        let downTokens = (0..<5).map { index in
            downFixture.node(index).observe { newState, oldState in
                if newState.contains(.display), !oldState.contains(.display) {
                    downLog.append(index)
                }
            }
        }
        downFixture.dataSource.ownerInterfaceState = .visible
        downFixture.dataSource.direction = .down
        downFixture.dataSource.visible = downFixture.set(0..<1)
        downFixture.layoutSource.ranges = { _, _, _ in downFixture.set(0..<5) }
        downFixture.rangeController.updateRanges()
        #expect(downLog.values == [0, 1, 2, 3, 4])
        withExtendedLifetime(downTokens) {}
    }
}
