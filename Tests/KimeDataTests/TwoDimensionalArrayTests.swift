import Foundation
@testable import KimeData
import Testing

/// Upstream has no tests for ASTwoDimensionalArrayUtils; expected values follow
/// Source/Private/ASTwoDimensionalArrayUtils.mm.
@Suite struct TwoDimensionalArrayTests {
    private let array = [["a", "b", "c"], [], ["d", "e"]]

    // new: ASDeleteElementsInTwoDimensionalArrayAtIndexPaths with descending index paths
    @Test func deleteElements() {
        var copy = array
        TwoDimensionalArray.deleteElements(&copy, at: [ip(2, 1), ip(0, 2), ip(0, 0)])
        #expect(copy == [["b"], [], ["d"]])
        TwoDimensionalArray.deleteElements(&copy, at: [])
        #expect(copy == [["b"], [], ["d"]])
    }

    // new: ASDeleteElementsInTwoDimensionalArrayAtIndexPaths skips out-of-bounds index paths
    @Test func deleteElementsSkipsOutOfBounds() {
        var copy = array
        TwoDimensionalArray.deleteElements(&copy, at: [ip(5, 0), ip(2, 7), ip(1, 0), ip(0, 1)])
        #expect(copy == [["a", "c"], [], ["d", "e"]])
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: ASDeleteElementsInTwoDimensionalArrayAtIndexPaths asserts descending order
        @Test func deleteElementsRequiresDescendingOrder() async {
            await #expect(processExitsWith: .failure) {
                var array = [["a", "b"]]
                TwoDimensionalArray.deleteElements(&array, at: [ip(0, 0), ip(0, 1)])
            }
        }
    #endif

    // new: ASIndexPathsForTwoDimensionalArray
    @Test func indexPaths() {
        #expect(TwoDimensionalArray.indexPaths(of: array) == [ip(0, 0), ip(0, 1), ip(0, 2), ip(2, 0), ip(2, 1)])
        #expect(TwoDimensionalArray.indexPaths(of: [[Int]]()).isEmpty)
    }

    // new: ASElementsInTwoDimensionalArray
    @Test func elements() {
        #expect(TwoDimensionalArray.elements(of: array) == ["a", "b", "c", "d", "e"])
        #expect(TwoDimensionalArray.elements(of: [[Int](), []]).isEmpty)
    }

    // new: ASGetElementInTwoDimensionalArray
    @Test func elementAtIndexPath() {
        #expect(TwoDimensionalArray.element(of: array, at: ip(2, 1)) == "e")
        #expect(TwoDimensionalArray.element(of: array, at: ip(1, 0)) == nil)
        #expect(TwoDimensionalArray.element(of: array, at: ip(3, 0)) == nil)
        #expect(TwoDimensionalArray.element(of: array, at: ip(0, 3)) == nil)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: ASGetElementInTwoDimensionalArray asserts an index path of length 2
        @Test func elementRequiresTwoIndexes() async {
            await #expect(processExitsWith: .failure) {
                _ = TwoDimensionalArray.element(of: [["a"]], at: IndexPath(index: 0))
            }
        }
    #endif
}
