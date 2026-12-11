@testable import KimeControllers
import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// New suite: trait propagation from the controller into the node tree (upstream ASDKViewController
// loadView / viewWillLayoutSubviews / traitCollectionDidChange: / propagateNewTraitCollection:,
// untested upstream).

@Suite("ControllerTraitsTests")
@MainActor struct ControllerTraitsTests {
    // new: traits are propagated before viewDidLoad, with the view's frame size as container size
    @Test func traitsPropagatedBeforeViewDidLoad() throws {
        let controller = RecordingNodeViewController()
        controller.loadViewIfNeeded()
        let traits = try #require(controller.traitsInViewDidLoad)
        #expect(traits.containerSize == controller.view.frame.size)
    }

    // new: the container size follows the view's bounds and reaches subnodes
    @Test func containerSizeFollowsBounds() {
        let controller = RecordingNodeViewController()
        let subnode = RecordingNode()
        controller.node.add(subnode: subnode)
        let window = host(controller, frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        defer { tearDown(window) }
        #expect(controller.node.traitCollection.containerSize == CGSize(width: 320, height: 480))
        #expect(subnode.traitCollection.containerSize == CGSize(width: 320, height: 480))

        window.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        window.layoutIfNeeded()
        #expect(controller.node.traitCollection.containerSize == CGSize(width: 400, height: 300))
        #expect(subnode.traitCollection.containerSize == CGSize(width: 400, height: 300))
        // Remeasured with the new traits (upstream: "Once we've propagated all the traits, layout this node").
        #expect(controller.node.measuredSize == CGSize(width: 400, height: 300))
    }

    // new: a UIKit trait change (user interface style) reaches the node tree
    @Test func uiKitTraitChangeIsPropagated() {
        let controller = RecordingNodeViewController()
        let subnode = RecordingNode()
        controller.node.add(subnode: subnode)
        let window = host(controller)
        defer { tearDown(window) }

        controller.traitOverrides.userInterfaceStyle = .dark
        controller.updateTraitsIfNeeded()
        controller.view.layoutIfNeeded()
        #expect(controller.node.traitCollection.userInterfaceStyle == .dark)
        #expect(subnode.traitCollection.userInterfaceStyle == .dark)

        controller.traitOverrides.userInterfaceStyle = .light
        controller.updateTraitsIfNeeded()
        controller.view.layoutIfNeeded()
        #expect(controller.node.traitCollection.userInterfaceStyle == .light)
    }

    // new: overrideDisplayTraits decides the propagated traits; the container size is still the bounds size
    @Test func overrideDisplayTraitsIsUsed() {
        let controller = RecordingNodeViewController()
        controller.overrideDisplayTraits = { _ in
            var traits = TraitCollection()
            traits.horizontalSizeClass = .compact
            traits.userInterfaceStyle = .dark
            return traits
        }
        let window = host(controller)
        defer { tearDown(window) }
        #expect(controller.node.traitCollection.horizontalSizeClass == .compact)
        #expect(controller.node.traitCollection.userInterfaceStyle == .dark)
        #expect(controller.node.traitCollection.containerSize == controller.view.bounds.size)
        #expect(controller.displayTraits(traitCollection: controller.traitCollection).horizontalSizeClass == .compact)
    }

    // new: displayTraits(traitCollection:) converts UIKit traits and uses the view's frame size
    @Test func displayTraitsConvertsUIKitTraits() {
        let controller = RecordingNodeViewController()
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 123, height: 456)
        let uiTraits = UITraitCollection(userInterfaceStyle: .dark)
        let traits = controller.displayTraits(traitCollection: uiTraits)
        #expect(traits.userInterfaceStyle == .dark)
        #expect(traits.containerSize == CGSize(width: 123, height: 456))
    }

    // new: unchanged traits are not propagated again on later layout passes
    @Test func unchangedTraitsAreNotRepropagated() {
        let controller = RecordingNodeViewController()
        let window = host(controller)
        defer { tearDown(window) }
        let changes = controller.node.traitChanges.count
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        #expect(controller.node.traitChanges.count == changes)
    }
}
