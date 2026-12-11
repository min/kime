import Foundation
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASUICollectionViewTests.mm.
//
// These tests pin plain UIKit behaviour that the collection view implementation relies on; they
// use no KimeLists API. OCMock is replaced by hand-written fakes: upstream's partial mock of
// `UICollectionViewLayout` (stubbing `layoutAttributesForElementsInRect:`) becomes
// `UICollectionViewTestsLayout`, and the nice protocol mock of `UICollectionViewDataSource` becomes
// `UICollectionViewTestsDataSource`, which answers like a nice mock (zero counts) unless configured
// and records the calls upstream verified.
//
// Upstream's `_testThatIssuingAnUpdateBeforeInitialReloadIsUnacceptable` is not a test method (the
// leading underscore keeps XCTest from running it) and expects an Objective-C exception, which Swift
// cannot catch; it is not translated.

/// Upstream's partial mock of `UICollectionViewLayout`: returns `stubbedAttributes` from
/// `layoutAttributesForElements(in:)` (any rect, as `ignoringNonObjectArgs`) and counts the calls.
private final class UICollectionViewTestsLayout: UICollectionViewLayout {
    var stubbedAttributes: [UICollectionViewLayoutAttributes]?
    private(set) var layoutAttributesForElementsCallCount = 0

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        layoutAttributesForElementsCallCount += 1
        return stubbedAttributes ?? super.layoutAttributesForElements(in: rect)
    }
}

/// Upstream's nice mock of `UICollectionViewDataSource`.
private final class UICollectionViewTestsDataSource: NSObject, UICollectionViewDataSource {
    /// What `numberOfSections(in:)` returns (a nice mock returns 0).
    var sectionCount = 0
    private(set) var numberOfSectionsCallCount = 0
    /// Answers `viewForSupplementaryElementOfKind` (upstream `andDo:`).
    var supplementaryViewProvider: ((UICollectionView, String, IndexPath) -> UICollectionReusableView)?
    private(set) var supplementaryViewRequests: [(kind: String, indexPath: IndexPath)] = []

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        numberOfSectionsCallCount += 1
        return sectionCount
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        0
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        // Never called: every section is empty.
        UICollectionViewCell()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        supplementaryViewRequests.append((kind, indexPath))
        return supplementaryViewProvider?(collectionView, kind, indexPath) ?? UICollectionReusableView()
    }
}

@Suite @MainActor struct UICollectionViewTests {
    private static let supplementaryKind = "SuppKind"
    private static let reuseIdentifier = "ReuseID"

    // upstream: ASUICollectionViewTests.testNormalTwoIndexSupplementaryElement
    /// A normal item-affiliated supplementary view.
    @Test func normalTwoIndexSupplementaryElement() {
        testSupplementaryNode(at: IndexPath(item: 0, section: 1), sectionCount: 2)
    }

    // upstream: ASUICollectionViewTests.testThatSupplementariesWithItemIndexesMustBeWithinNormalSections
    /// A supplementary view at `IndexPath(item:section:)` must have its section in bounds; UIKit throws
    /// `NSInternalInconsistencyException` otherwise. Upstream silenced the body (catching the exception
    /// left UIKit in an undefined state); Swift cannot catch it at all, so the test stays disabled.
    @Test(
        .disabled("upstream silenced: expects an NSInternalInconsistencyException from UIKit, which cannot be caught")
    ) func thatSupplementariesWithItemIndexesMustBeWithinNormalSections() {
        // Upstream (commented out):
        // _testSupplementaryNodeAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:3] sectionCount:2 expectException:YES
    }

    // upstream: ASUICollectionViewTests.testThatSupplementariesWithOneIndexAreOKOutOfSectionBounds
    /// A supplementary view at a one-index path is fine even if that section is out of bounds.
    @Test func thatSupplementariesWithOneIndexAreOKOutOfSectionBounds() {
        testSupplementaryNode(at: IndexPath(index: 3), sectionCount: 2)
    }

    // upstream: ASUICollectionViewTests.testThatNestedBatchCompletionsAreCalledInOrder
    /// UIKit calls the outer completion first, then the inner ones in order (see the corresponding
    /// test in CollectionViewTests for the deviation the collection node makes).
    ///
    /// Async: on iOS 26 UIKit delivers batch completions through the main queue, which a synchronous
    /// test (itself a main-queue job) cannot drain by spinning the run loop.
    @Test func thatNestedBatchCompletionsAreCalledInOrder() async {
        let layout = UICollectionViewLayout()
        let cv = UICollectionView(frame: CGRect(x: 0, y: 0, width: 100, height: 100), collectionViewLayout: layout)
        let dataSource = UICollectionViewTestsDataSource()
        cv.dataSource = dataSource

        var completions: [String] = []
        cv.performBatchUpdates({
            cv.performBatchUpdates({}, completion: { _ in completions.append("inner0") })
            cv.performBatchUpdates({}, completion: { _ in completions.append("inner1") })
        }, completion: { _ in completions.append("outer") })

        #expect(await waitUntil(timeout: 5) { completions.count == 3 })
        #expect(completions == ["outer", "inner0", "inner1"], "Expected completion order to be correct")
        withExtendedLifetime(dataSource) {}
    }

    /// Upstream `_testSupplementaryNodeAtIndexPath:sectionCount:expectException:` with
    /// `expectException:NO` (the only form that can run).
    private func testSupplementaryNode(at indexPath: IndexPath, sectionCount: Int) {
        let attr = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.supplementaryKind, with: indexPath)
        attr.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        let layout = UICollectionViewTestsLayout()
        layout.stubbedAttributes = [attr]

        let cv = UICollectionView(frame: CGRect(x: 0, y: 0, width: 100, height: 100), collectionViewLayout: layout)
        cv.register(
            UICollectionReusableView.self,
            forSupplementaryViewOfKind: Self.supplementaryKind,
            withReuseIdentifier: Self.reuseIdentifier
        )

        let dataSource = UICollectionViewTestsDataSource()
        var view: UICollectionReusableView?
        dataSource.supplementaryViewProvider = { collectionView, kind, requestedIndexPath in
            let dequeued = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: Self.reuseIdentifier,
                for: requestedIndexPath
            )
            view = dequeued
            return dequeued
        }
        dataSource.sectionCount = sectionCount
        cv.dataSource = dataSource

        cv.layoutIfNeeded()
        #expect(cv.layoutAttributesForSupplementaryElement(ofKind: Self.supplementaryKind, at: indexPath) == attr)
        #expect(view != nil)
        #expect(view === cv.supplementaryView(forElementKind: Self.supplementaryKind, at: indexPath))

        // Upstream `[dataSource verify]` / `[layoutMock verify]`: each expected call happened.
        #expect(dataSource.supplementaryViewRequests
            .contains { $0.kind == Self.supplementaryKind && $0.indexPath == indexPath })
        #expect(dataSource.numberOfSectionsCallCount > 0)
        #expect(layout.layoutAttributesForElementsCallCount > 0)
    }
}
