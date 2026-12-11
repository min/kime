import KimeDisplay
import Testing

// Group: Kernel. New tests for the interface/hierarchy state descriptions (upstream
// `NSStringFromASInterfaceState`, `NSStringFromASInterfaceStateChange`, `NSStringFromASHierarchyState`).

@Suite struct InterfaceStateTests {
    // new: interface/hierarchy state description (emptyStateDescription)
    @Test func emptyStateDescription() {
        #expect(InterfaceState().description == "{ No state }")
    }

    // new: interface/hierarchy state description (combinedStateDescription)
    @Test func combinedStateDescription() {
        #expect(InterfaceState([.measureLayout, .preload]).description == "{ MeasureLayout | Preload }")
    }

    // new: interface/hierarchy state description (inHierarchyContainsAllStates)
    @Test func inHierarchyContainsAllStates() {
        #expect(InterfaceState.inHierarchy == [.measureLayout, .preload, .display, .visible])
    }

    // new: interface/hierarchy state description (changeDescription)
    @Test func changeDescription() {
        #expect(InterfaceState.changeDescription(oldState: [.visible], newState: [.preload]) == "{ +Preload -Visible }")
    }

    // new: interface/hierarchy state description (hierarchyStateDescription)
    @Test func hierarchyStateDescription() {
        #expect(HierarchyState().description.contains("Normal"))
    }
}
