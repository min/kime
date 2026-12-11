# KimeLayout porting ledger

Spec pass: public API skeleton and translated tests. Impl pass: every body implemented from upstream; all tests pass, including under Thread Sanitizer.

## Sources

| Upstream file | Swift file(s) | Status | Notes |
|---|---|---|---|
| Source/Layout/ASDimension.h/.mm | Dimension.swift | ported | `ASDimension` → `LayoutDimension` (Foundation has `Dimension`). `ASLayoutSize` → `LayoutSize`, `ASSizeRange` → `SizeRange`. Value constructors, constants, `clamp`, validity helpers written; String parsing reads the leading number like `-[NSString doubleValue]`. Debug-only `assert`s as upstream (`ASDisplayNodeAssert`). `ASSizeRangeMake` overloads → `init(min:max:)` / `init(exactly:)`. `ASSizeRangeEqualToSizeRange` → `Equatable`. Literals: integer and float literals are points. |
| Source/Layout/ASDimensionInternal.h/.mm | LayoutElementSize.swift | ported | `ASLayoutElementSize` → `LayoutElementSize` (struct, defaults to auto). `ASLayoutElementSizeResolve(AutoSize)` → `resolve(parentSize:autoSizeRange:)` / `resolve(parentSize:)`. `ASLayoutElementSizeMake` / `MakeFromCGSize` → initialisers. |
| Source/Layout/ASLayout.h/.mm | Layout.swift | ported | Class → immutable `Sendable` struct. Element held weakly; flattened layouts hold a strong `retainedElement` (upstream `retainSublayoutElements`). `position` is `CGPoint?` (nil = `ASPointNull`). Init ceils size and position to the pixel grid (KimeCore `ceiledToPixel`), the position setter does not (upstream's synthesized setter). Equality by element identity, size, position, sublayouts. Flattening re-positions node layouts by copying them (keeps element identity even if the element was released) instead of re-running the initializer; positions are ceiled as upstream. `frame` of a root layout (nil position) is at the origin without asserting. `ASLayoutShouldRetainSublayoutElements` global → `Layout.shouldRetainSublayoutElements` (Atomic). `ASCalculateLayout` / `ASCalculateRootLayout` dropped: same as `layoutThatFits(_:parentSize:)`. `sublayoutElements` NSArray cache dropped. |
| Source/Layout/ASLayout+IGListDiffKit.h/.mm | — | dropped | IGListKit diffing not ported. |
| Source/Layout/ASLayoutElement.h/.mm | LayoutElement.swift, LayoutElementStyle.swift | ported | `ASLayoutElement` → `LayoutElement` protocol (`AnyObject, Sendable`), measuring methods `nonisolated`; default implementations mirror `ASLayoutElementLayoutCalculationDefaults`. `ASLayoutElementStyle` → `final class LayoutElementStyle: Sendable` guarded by `Mutex`; ASLocking conformance dropped. Delegate held weakly. `styledWithBlock:` → `styled(_:)`. `minSize`/`maxSize` gained getters (upstream: setters only). Yoga style properties dropped. `ASLayoutElementContext` (thread-local transition ID) moved to KimeDisplay. `ASThreadDictMaxConstraintSizeKey` moved to KimeLists (used by ASDataController). |
| Source/Layout/ASLayoutElementExtensibility.h | LayoutStyleKey.swift, LayoutElementStyle.swift | ported | Index-slot extensibility macros (`ASLayoutElementStyleExtensibilityForwarding`, `setLayoutOptionExtensionBool:atIndex:` etc.) replaced by typed `LayoutStyleKey` keys and `style[Key.self]`. |
| Source/Layout/ASLayoutElementPrivate.h | LayoutElement.swift | ported | Only the trait-propagation hook remains (`propagateTraitCollectionDown`). Node layout calculation context moved to KimeDisplay. |
| Source/Layout/ASLayoutSpec.h/.mm | LayoutContainer.swift, WrapperLayout.swift | ported | Class hierarchy → `LayoutContainer` protocol plus a `LayoutContainerCore` component (Mutex state), so every spec is a checked-Sendable final class. Plain `ASLayoutSpec` behaviour → `EmptyLayout`. `ASWrapperLayoutSpec` → `WrapperLayout`. `isKindOfClass:` checks become `is LayoutContainer`. `AS_DEDUPE_LAYOUT_SPEC_TREE` → package `findDuplicatedElementsInSubtree()` (always available). |
| Source/Layout/ASLayoutSpec+Subclasses.h/.mm | LayoutContainer.swift | ported | `setChild:atIndex:` / `childAtIndex:` storage written (gaps filled with an internal immutable `NullLayout`). |
| Source/Layout/ASAbsoluteLayoutElement.h | LayoutElementStyle.swift | ported | `layoutPosition` on the style. |
| Source/Layout/ASAbsoluteLayoutSpec.h/.mm | AbsoluteLayout.swift | ported | |
| Source/Layout/ASAsciiArtBoxCreator.h/.mm | AsciiArtBoxCreator.swift | ported | `ASLayoutElementAsciiArtProtocol` folded into `LayoutElement` (`asciiArtString`, `asciiArtName`). |
| Source/Layout/ASBackgroundLayoutSpec.h/.mm | BackgroundLayout.swift | ported | |
| Source/Layout/ASCenterLayoutSpec.h/.mm | CenterLayout.swift | ported | No longer a subclass of Relative; delegates to the shared `RelativeLayout.calculateLayout`. |
| Source/Layout/ASCornerLayoutSpec.h/.mm | CornerLayout.swift | ported | |
| Source/Layout/ASInsetLayoutSpec.h/.mm | InsetLayout.swift, EdgeInsets.swift | ported | `UIEdgeInsets` → UIKit-free `EdgeInsets` (+, -, scalar *, prefix -). |
| Source/Layout/ASOverlayLayoutSpec.h/.mm | OverlayLayout.swift | ported | |
| Source/Layout/ASRatioLayoutSpec.h/.mm | RatioLayout.swift | ported | |
| Source/Layout/ASRelativeLayoutSpec.h/.mm | RelativeLayout.swift | ported | |
| Source/Layout/ASStackLayoutDefines.h | StackLayoutDefines.swift | ported | Enums. `ASHorizontalAlignment` / `ASVerticalAlignment` → `StackHorizontalAlignment` / `StackVerticalAlignment` (SwiftUI collision). `ASStackLayoutAlignItemsNotSet` dropped (non-optional). |
| Source/Layout/ASStackLayoutElement.h | LayoutElementStyle.swift | ported | Stack options live on the style. |
| Source/Layout/ASStackLayoutSpec.h/.mm | StackLayout.swift | ported | Concurrent child measurement (`isConcurrent`) uses KimeCore's `ParallelDispatch.apply` with its default width (upstream `ASDispatchApply(count, globalQueue, 0, …)`) and re-establishes the caller's `ScreenScale` (task-local) in each worker, because `ParallelDispatch` does not carry task-locals to its worker threads; results are collected under a `Mutex` and applied serially. |
| Source/Layout/ASYogaUtilities.h/.mm | — | dropped | Yoga out of scope. |
| Source/Private/Layout/ASLayoutElementStylePrivate.h | LayoutElementStyle.swift | ported | `size` setter is `package`. |
| Source/Private/Layout/ASLayoutSpecPrivate.h | LayoutContainer.swift | ported | `isMutable`, `__ivar` locks → `LayoutContainerCore` Mutex. |
| Source/Private/Layout/ASLayoutSpecUtilities.h | LayoutGeometry.swift | ported | `AS::map` / `AS::filter` dropped (stdlib). CGPoint/CGSize operators written. |
| Source/Details/CoreGraphics+ASConvenience.h | — | dropped | Small helper header; its functions were inlined: `ASCGFloatFromString` is in `LayoutDimension` string parsing (Dimension.swift), `CGSizeEqualToSizeWithIn` is inlined in `CollectionView`'s presented-size check (KimeLists) and in the test helper `textTestSizesEqual` (KimeNodes tests), and `CGFLOAT_EPSILON` is the standard library's `ulpOfOne`. |
| Source/Private/Layout/ASStackLayoutSpecUtilities.h | StackLayoutUtilities.swift | ported | Direction helpers and alignment resolution written (trivial value code). |
| Source/Private/Layout/ASStackUnpositionedLayout.h/.mm | StackUnpositionedLayout.swift | ported | Value-typed engine ported statement by statement. Upstream's per-item adjustment closures become a precomputed array (same values: each depends only on its own item and sums taken before re-layout). File header records upstream's rounding points (flex-grow adjustment floored per item with the remainder to the first flexible item, centered cross offsets floored to pixels, sizes and positions ceiled in `Layout.init`, violation epsilon). |
| Source/Private/Layout/ASStackPositionedLayout.h/.mm | StackPositionedLayout.swift | ported | |
| Source/Details/ASTraitCollection.h/.mm (`ASPrimitiveTraitCollection`) | TraitCollection.swift | ported | `Sendable`, `Equatable` struct with no UIKit import; enums carry UIKit raw values so KimeDisplay can bridge by raw value. The `ASTraitCollection` object, `ASTraitEnvironment`, `asyncTraitCollection` and the UITraitCollection bridging functions moved to KimeDisplay. iOS 26: upstream's `@available` branches for `userInterfaceLevel`, `accessibilityContrast`, `legibilityWeight`, `displayGamut` are unconditional fields here; no behaviour change on supported OSes. |

## Tests

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASDimensionTests.testCreatingDimensionUnitAutos | DimensionTests.creatingDimensionUnitAutos | adapted | Assert on auto-with-value is an exit test. |
| ASDimensionTests.testCreatingDimensionUnitFraction | DimensionTests.creatingDimensionUnitFraction | ported | |
| ASDimensionTests.testCreatingDimensionUnitPoints | DimensionTests.creatingDimensionUnitPoints | ported | |
| ASDimensionTests.testIntersectingOverlappingSizeRangesReturnsTheirIntersection | DimensionTests.intersectingOverlappingSizeRangesReturnsTheirIntersection | ported | |
| ASDimensionTests.testIntersectingSizeRangeWithRangeThatContainsItReturnsSameRange | DimensionTests.intersectingSizeRangeWithRangeThatContainsItReturnsSameRange | ported | |
| ASDimensionTests.testIntersectingSizeRangeWithRangeContainedWithinItReturnsContainedRange | DimensionTests.intersectingSizeRangeWithRangeContainedWithinItReturnsContainedRange | ported | |
| ASDimensionTests.testIntersectingSizeRangeWithNonOverlappingRangeToRightReturnsSinglePointNearestOtherRange | DimensionTests.intersectingSizeRangeWithNonOverlappingRangeToRightReturnsSinglePointNearestOtherRange | ported | |
| ASDimensionTests.testIntersectingSizeRangeWithNonOverlappingRangeToLeftReturnsSinglePointNearestOtherRange | DimensionTests.intersectingSizeRangeWithNonOverlappingRangeToLeftReturnsSinglePointNearestOtherRange | ported | |
| ASLayoutSpecUtilitiesTests.testMapVectorPrimitive | — | dropped | `AS::map` replaced by `Sequence.map`. |
| ASLayoutSpecUtilitiesTests.testMapVectorNSObject | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testMapVectorStruct | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testMapVectorClass | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testMapVectorEmpty | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testMapNSFastEnumeration | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testMapNSFastEnumerationEmpty | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testFilterVectorPrimitive | — | dropped | `AS::filter` replaced by `Sequence.filter`. |
| ASLayoutSpecUtilitiesTests.testFilterVectorNSObject | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testFilterVectorStruct | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testFilterVectorClass | — | dropped | Same. |
| ASLayoutSpecUtilitiesTests.testFilterVectorEmpty | — | dropped | Same. |
| ASLayoutElementStyleTests.testSettingSize | LayoutElementStyleTests.settingSize | ported | |
| ASLayoutElementStyleTests.testSettingSizeViaCGSize | LayoutElementStyleTests.settingSizeViaCGSize | ported | |
| ASLayoutElementStyleTests.testReadingInvalidSizeForPreferredSize | LayoutElementStyleTests.readingInvalidSizeForPreferredSize | adapted | `XCTAssertThrows` → exit test (debug assert). |
| ASLayoutElementStyleTests.testSettingSizeViaLayoutSize | LayoutElementStyleTests.settingSizeViaLayoutSize | ported | |
| ASLayoutElementStyleTests.testSettingPropertiesWillCallDelegate | LayoutElementStyleTests.settingPropertiesWillCallDelegate | adapted | Delegate receives a `Property` enum instead of a property-name string. |
| ASLayoutSpecTests.testSetPrimitiveToExtendedStyle | LayoutSpecTests.setPrimitiveToExtendedStyle | adapted | Index slots → `LayoutStyleKey`. |
| ASLayoutSpecTests.testSetStructToExtendedStyle | LayoutSpecTests.setStructToExtendedStyle | adapted | Same. |
| ASLayoutSpecTests.testSetObjectToExtendedStyle | LayoutSpecTests.setObjectToExtendedStyle | adapted | Same. |
| ASLayoutSpecTests.testUseOfExtendedStyleProperties | LayoutSpecTests.useOfExtendedStyleProperties | adapted | Same; uses `TestNode` instead of ASDisplayNode. |
| ASLayoutFlatteningTests.testThatFlattenedLayoutContainsOnlyDirectSubnodesInValidOrder | LayoutFlatteningTests.flattenedLayoutContainsOnlyDirectSubnodesInValidOrder | adapted | Test elements instead of display nodes. |
| ASLayoutFlatteningTests.testThatLayoutWithNonNullPositionIsNotReused | LayoutFlatteningTests.layoutWithNonNullPositionIsNotReused | adapted | Same. Reuse checked by value equality plus `isFlattened`, not pointer identity. |
| ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndNoSublayoutIsReused | LayoutFlatteningTests.layoutWithNullPositionAndNoSublayoutIsReused | adapted | Same. |
| ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndFlattenedNodeSublayoutsIsReused | LayoutFlatteningTests.layoutWithNullPositionAndFlattenedNodeSublayoutsIsReused | adapted | Same. |
| ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndUnflattenedSublayoutsIsNotReused | LayoutFlatteningTests.layoutWithNullPositionAndUnflattenedSublayoutsIsNotReused | adapted | Same. |
| ASAbsoluteLayoutSpecSnapshotTests.testSizingBehaviour | AbsoluteLayoutSpecSnapshotTests.sizingBehaviour | adapted | Frame tree from 3 images (underflowChildren, overflowChildren, wrappedChildren). Unconfirmed: overflow white (covered), overflow blue size (50x50 vs clipped 100x100). |
| ASAbsoluteLayoutSpecSnapshotTests.testChildrenMeasuredWithAutoMaxSize | AbsoluteLayoutSpecSnapshotTests.childrenMeasuredWithAutoMaxSize | adapted | Frame tree. |
| ASBackgroundLayoutSpecSnapshotTests.testBackground | BackgroundLayoutSpecSnapshotTests.background | adapted | Frame tree. |
| ASCenterLayoutSpecSnapshotTests.testWithOptions | CenterLayoutSpecSnapshotTests.withOptions | adapted | Frame tree, 4 images. |
| ASCenterLayoutSpecSnapshotTests.testWithSizingOptions | CenterLayoutSpecSnapshotTests.withSizingOptions | adapted | Frame tree, 4 images. Unconfirmed: red in SizingMinimumXSizingMinimumY (covered). |
| ASCenterLayoutSpecSnapshotTests.testMinimumSizeRangeIsGivenToChildWhenNotCentering | CenterLayoutSpecSnapshotTests.minimumSizeRangeIsGivenToChildWhenNotCentering | adapted | Unconfirmed: foreground (same colour as background). |
| ASCornerLayoutSpecSnapshotTests.testCornerSpecForAllLocations | CornerLayoutSpecSnapshotTests.cornerSpecForAllLocations | adapted | 8 images. childSize variants: corner partly outside the host, full frame from spec semantics. Green debug box unconfirmed where covered. |
| ASCornerLayoutSpecSnapshotTests.testCornerSpecForAllLocationsWithInnerOffset | CornerLayoutSpecSnapshotTests.cornerSpecForAllLocationsWithInnerOffset | adapted | 8 images. Green unconfirmed (covered). |
| ASCornerLayoutSpecSnapshotTests.testCornerSpecForAllLocationsWithOuterOffset | CornerLayoutSpecSnapshotTests.cornerSpecForAllLocationsWithOuterOffset | adapted | 8 images. Unconfirmed: corner in the 4 childSize images (entirely clipped). |
| ASInsetLayoutSpecSnapshotTests.testInsetsWithVariableSize | InsetLayoutSpecSnapshotTests.insetsWithVariableSize | adapted | 16 images. |
| ASInsetLayoutSpecSnapshotTests.testInsetsWithFixedSize | InsetLayoutSpecSnapshotTests.insetsWithFixedSize | adapted | 16 images. |
| ASInsetLayoutSpecSnapshotTests.testInsetsWithInfinityAndZeroInsetValue | InsetLayoutSpecSnapshotTests.insetsWithInfinityAndZeroInsetValue | adapted | 16 images. Unconfirmed: gray in 0_0_0_0 (covered). |
| ASOverlayLayoutSpecSnapshotTests.testOverlay | OverlayLayoutSpecSnapshotTests.overlay | adapted | Frame tree. |
| ASRatioLayoutSpecSnapshotTests.testRatioLayout | RatioLayoutSpecSnapshotTests.ratioLayout | adapted | 4 images. |
| ASRelativeLayoutSpecSnapshotTests.testWithOptions | RelativeLayoutSpecSnapshotTests.withOptions | adapted | 9 images. |
| ASRelativeLayoutSpecSnapshotTests.testWithSizingOptions | RelativeLayoutSpecSnapshotTests.withSizingOptions | adapted | 4 images. |
| ASRelativeLayoutSpecSnapshotTests.testMinimumSizeRangeIsGivenToChildWhenNotPositioning | RelativeLayoutSpecSnapshotTests.minimumSizeRangeIsGivenToChildWhenNotPositioning | adapted | Unconfirmed: foreground (same colour as background). |
| ASWrapperSpecSnapshotTests.testWrapperSpecWithOneElementShouldSizeToElement | WrapperSpecSnapshotTests.wrapperSpecWithOneElementShouldSizeToElement | adapted | Unconfirmed: white (covered). |
| ASWrapperSpecSnapshotTests.testWrapperSpecWithMultipleElementsShouldSizeToLargestElement | WrapperSpecSnapshotTests.wrapperSpecWithMultipleElementsShouldSizeToLargestElement | adapted | Unconfirmed: white (covered). |
| ASStackLayoutSpecSnapshotTests.testDefaultStackLayoutElementFlexProperties | StackLayoutSpecSnapshotTests.defaultStackLayoutElementFlexProperties | ported | Plain assertions. |
| ASStackLayoutSpecSnapshotTests.testUnderflowBehaviors | StackLayoutSpecSnapshotTests.underflowBehaviors | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testOverflowBehaviors | StackLayoutSpecSnapshotTests.overflowBehaviors | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testOverflowBehaviorsWhenAllFlexShrinkChildrenHaveBeenClampedToZeroButViolationStillExists | StackLayoutSpecSnapshotTests.overflowBehaviorsWhenAllFlexShrinkChildrenHaveBeenClampedToZeroButViolationStillExists | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testFlexWithUnequalIntrinsicSizes | StackLayoutSpecSnapshotTests.flexWithUnequalIntrinsicSizes | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testCrossAxisSizeBehaviors | StackLayoutSpecSnapshotTests.crossAxisSizeBehaviors | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testStackSpacing | StackLayoutSpecSnapshotTests.stackSpacing | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testStackSpacingWithChildrenHavingNilObjects | StackLayoutSpecSnapshotTests.stackSpacingWithChildrenHavingNilObjects | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testChildSpacing | StackLayoutSpecSnapshotTests.childSpacing | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testJustifiedCenterWithChildSpacing | StackLayoutSpecSnapshotTests.justifiedCenterWithChildSpacing | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testJustifiedSpaceBetweenWithOneChild | StackLayoutSpecSnapshotTests.justifiedSpaceBetweenWithOneChild | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testJustifiedSpaceAroundWithOneChild | StackLayoutSpecSnapshotTests.justifiedSpaceAroundWithOneChild | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testJustifiedSpaceBetweenWithRemainingSpace | StackLayoutSpecSnapshotTests.justifiedSpaceBetweenWithRemainingSpace | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testJustifiedSpaceAroundWithRemainingSpace | StackLayoutSpecSnapshotTests.justifiedSpaceAroundWithRemainingSpace | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testChildThatChangesCrossSizeWhenMainSizeIsFlexed | StackLayoutSpecSnapshotTests.childThatChangesCrossSizeWhenMainSizeIsFlexed | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignCenterWithFlexedMainDimension | StackLayoutSpecSnapshotTests.alignCenterWithFlexedMainDimension | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignCenterWithIndefiniteCrossDimension | StackLayoutSpecSnapshotTests.alignCenterWithIndefiniteCrossDimension | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignedStart | StackLayoutSpecSnapshotTests.alignedStart | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignedEnd | StackLayoutSpecSnapshotTests.alignedEnd | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignedCenter | StackLayoutSpecSnapshotTests.alignedCenter | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignedStretchNoChildExceedsMin | StackLayoutSpecSnapshotTests.alignedStretchNoChildExceedsMin | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignedStretchOneChildExceedsMin | StackLayoutSpecSnapshotTests.alignedStretchOneChildExceedsMin | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testEmptyStack | StackLayoutSpecSnapshotTests.emptyStack | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testFixedFlexBasisAppliedWhenFlexingItems | StackLayoutSpecSnapshotTests.fixedFlexBasisAppliedWhenFlexingItems | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testFractionalFlexBasisResolvesAgainstParentSize | StackLayoutSpecSnapshotTests.fractionalFlexBasisResolvesAgainstParentSize | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testFixedFlexBasisOverridesIntrinsicSizeForNonFlexingChildren | StackLayoutSpecSnapshotTests.fixedFlexBasisOverridesIntrinsicSizeForNonFlexingChildren | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testCrossAxisStretchingOccursAfterStackAxisFlexing | StackLayoutSpecSnapshotTests.crossAxisStretchingOccursAfterStackAxisFlexing | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testPositiveViolationIsDistributedEqually | StackLayoutSpecSnapshotTests.positiveViolationIsDistributedEqually | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testPositiveViolationIsDistributedEquallyWithArbitraryFloats | StackLayoutSpecSnapshotTests.positiveViolationIsDistributedEquallyWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testPositiveViolationIsDistributedProportionally | StackLayoutSpecSnapshotTests.positiveViolationIsDistributedProportionally | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testPositiveViolationIsDistributedProportionallyWithArbitraryFloats | StackLayoutSpecSnapshotTests.positiveViolationIsDistributedProportionallyWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testPositiveViolationIsDistributedEquallyAmongMixedChildren | StackLayoutSpecSnapshotTests.positiveViolationIsDistributedEquallyAmongMixedChildren | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testPositiveViolationIsDistributedEquallyAmongMixedChildrenWithArbitraryFloats | StackLayoutSpecSnapshotTests.positiveViolationIsDistributedEquallyAmongMixedChildrenWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testPositiveViolationIsDistributedProportionallyAmongMixedChildren | StackLayoutSpecSnapshotTests.positiveViolationIsDistributedProportionallyAmongMixedChildren | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testPositiveViolationIsDistributedProportionallyAmongMixedChildrenWithArbitraryFloats | StackLayoutSpecSnapshotTests.positiveViolationIsDistributedProportionallyAmongMixedChildrenWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testRemainingViolationIsAppliedProperlyToFirstFlexibleChild | StackLayoutSpecSnapshotTests.remainingViolationIsAppliedProperlyToFirstFlexibleChild | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testRemainingViolationIsAppliedProperlyToFirstFlexibleChildWithArbitraryFloats | StackLayoutSpecSnapshotTests.remainingViolationIsAppliedProperlyToFirstFlexibleChildWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSize | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSize | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeWithArbitraryFloats | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactor | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeAndFlexFactor | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorWithArbitraryFloats | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeAndFlexFactorWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAmongMixedChildrenChildren | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeAmongMixedChildrenChildren | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAmongMixedChildrenWithArbitraryFloats | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeAmongMixedChildrenWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildren | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildren | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildrenArbitraryFloats | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildrenArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZero | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZero | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZeroWithArbitraryFloats | StackLayoutSpecSnapshotTests.negativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZeroWithArbitraryFloats | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNegativeViolationAndFlexFactorIsNotRespected | StackLayoutSpecSnapshotTests.negativeViolationAndFlexFactorIsNotRespected | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testNestedStackLayoutStretchDoesNotViolateWidth | StackLayoutSpecSnapshotTests.nestedStackLayoutStretchDoesNotViolateWidth | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testHorizontalAndVerticalAlignments | StackLayoutSpecSnapshotTests.horizontalAndVerticalAlignments | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testDirectionChangeAfterSettingHorizontalAndVerticalAlignments | StackLayoutSpecSnapshotTests.directionChangeAfterSettingHorizontalAndVerticalAlignments | ported | Plain assertions. |
| ASStackLayoutSpecSnapshotTests.testAlignItemsAndJustifyContentRestrictionsIfHorizontalAndVerticalAlignmentsAreUsed | StackLayoutSpecSnapshotTests.alignItemsAndJustifyContentRestrictionsIfHorizontalAndVerticalAlignmentsAreUsed | adapted | XCTAssertThrows → exit test. |
| ASStackLayoutSpecSnapshotTests.testFlexWrapWithItemSpacings | StackLayoutSpecSnapshotTests.flexWrapWithItemSpacings | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testFlexWrapWithItemSpacingsBeingResetOnNewLines | StackLayoutSpecSnapshotTests.flexWrapWithItemSpacingsBeingResetOnNewLines | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignContentUnderflow | StackLayoutSpecSnapshotTests.alignContentUnderflow | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignContentOverflow | StackLayoutSpecSnapshotTests.alignContentOverflow | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignContentWithUnconstrainedCrossSize | StackLayoutSpecSnapshotTests.alignContentWithUnconstrainedCrossSize | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignContentStretchAndOtherAlignments | StackLayoutSpecSnapshotTests.alignContentStretchAndOtherAlignments | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignContentAndLineSpacingUnderflow | StackLayoutSpecSnapshotTests.alignContentAndLineSpacingUnderflow | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testAlignContentAndLineSpacingOverflow | StackLayoutSpecSnapshotTests.alignContentAndLineSpacingOverflow | adapted | Frame tree from reference images; see unconfirmed comments in the file. |
| ASStackLayoutSpecSnapshotTests.testBaselineAlignment | — | dropped | Uses ASTextNode baselines; moved to KimeNodes. |
| ASStackLayoutSpecSnapshotTests.testNestedBaselineAlignments | — | dropped | Uses ASTextNode baselines; moved to KimeNodes. |
| ASStackLayoutSpecSnapshotTests.testBaselineAlignmentWithSpaceBetween | — | dropped | Uses ASTextNode baselines; moved to KimeNodes. |
| ASStackLayoutSpecSnapshotTests.testBaselineAlignmentWithStretchedItem | — | dropped | Uses ASTextNode baselines; moved to KimeNodes. |
| (new) | DimensionTests.invalidPointsAndFractionsAssert | new | ASDimensionMake asserts. |
| (new) | DimensionTests.parsingStrings | new | `ASDimensionMake(NSString *)`. |
| (new) | DimensionTests.literalsArePoints | new | Swift literals. |
| (new) | DimensionTests.resolvingDimensions | new | `ASDimensionResolve`. |
| (new) | DimensionTests.dimensionDescriptions | new | `NSStringFromASDimension`. |
| (new) | DimensionTests.resolvingLayoutSize | new | `ASLayoutSizeResolveSize`. |
| (new) | DimensionTests.sizeRangeConstants | new | Zero / unconstrained. |
| (new) | DimensionTests.significantArea | new | `ASSizeRangeHasSignificantArea`. |
| (new) | DimensionTests.clamping | new | `ASSizeRangeClamp`. |
| (new) | DimensionTests.sizeRangeDescriptions | new | `NSStringFromASSizeRange`. |
| (new) | DimensionTests.invalidSizeRangeAsserts | new | `ASSizeRangeMake` asserts. |
| (new) | DimensionTests.resolvingElementSize | new | `ASLayoutElementSizeResolveAutoSize`. |
| (new) | DimensionTests.elementSizeDescription | new | `NSStringFromASLayoutElementSize`. |
| (new) | DimensionTests.validityHelpers | new | `ASPointsValidForLayout` etc. |
| (new) | LayoutElementStyleTests.defaults | new | Style defaults. |
| (new) | LayoutElementStyleTests.everyPropertyNotifiesOnChangeOnly | new | Delegate per property. |
| (new) | LayoutElementStyleTests.compoundSettersReportBothAxes | new | `setPreferredSize:` etc. |
| (new) | LayoutElementStyleTests.delegateIsWeak | new | |
| (new) | LayoutElementStyleTests.concurrentAccess | new | Thread-safe style. |
| (new) | LayoutElementStyleTests.descriptionMentionsNonDefaultProperties | new | `propertiesForDescription`. |
| (new) | LayoutElementStyleTests.descriptionFormat | new | Exact `ASObjectDescriptionMake` format (consolidation pass). |
| (new) | LayoutSpecTests.unsetExtensionReadsDefault | new | `LayoutStyleKey.defaultValue`. |
| (new) | LayoutSpecTests.childAndChildren | new | Child storage. |
| (new) | LayoutSpecTests.setChildAtIndexFillsGaps | new | ASLayoutSpec+Subclasses. |
| (new) | LayoutSpecTests.mutatingImmutableSpecAsserts | new | Exit test. |
| (new) | LayoutSpecTests.emptySpecUsesMinimumSize | new | Base `calculateLayoutThatFits:`. |
| (new) | LayoutSpecTests.styledReturnsSelf | new | `styledWithBlock:`. |
| (new) | LayoutSpecTests.defaultChainResolvesStyleSize | new | ASLayoutElementLayoutCalculationDefaults. |
| (new) | LayoutSpecTests.traitCollectionPropagatesDown | new | `ASTraitCollectionPropagateDown`. |
| (new) | LayoutSpecTests.findsDuplicatedElements | new | `AS_DEDUPE_LAYOUT_SPEC_TREE`. |
| (new) | LayoutSpecTests.measuringSpecsConcurrently | new | Sendable specs measured from many tasks. |
| (new) | LayoutSpecTests.concurrentStackMatchesSerialStack | new | `isConcurrent` stack equals the serial layout (impl pass). |
| (new) | LayoutFlatteningTests.initializerCeilsToPixels | new | `ASCeilPixelValue` in the initialiser. |
| (new) | LayoutFlatteningTests.assignedPositionIsNotCeiled | new | Synthesized setter. |
| (new) | LayoutFlatteningTests.frames | new | `frame`, `frameForElement:`. |
| (new) | LayoutFlatteningTests.elementIsWeak | new | Weak element / retained flattened elements. |
| (new) | LayoutFlatteningTests.recursiveDescriptionIndents | new | `recursiveDescription`. |
| (new) | TraitCollectionTests.defaults | new | `ASPrimitiveTraitCollectionMakeDefault`. |
| (new) | TraitCollectionTests.equality | new | |
| (new) | TraitCollectionTests.rawValuesMatchUIKit | new | |
| (new) | TraitCollectionTests.descriptionMentionsTraits | new | `NSStringFromASPrimitiveTraitCollection`. |

## Test changes

- Snapshot suites become frame-tree tests. `TestHost` (KimeTestSupport) mirrors upstream's
  `ASTestNode` + `calculateLayoutLayoutSpec`: marks the spec immutable, propagates traits, lays it
  out, wraps it in a host layout and calls `filteredNodeLayoutTree()`. `TestNode` mirrors
  `ASDisplayNodeWithBackgroundColor` (style width/height set to points, even when zero) and measures
  like a default `ASDisplayNode` (`max` if valid for a size, else zero, clamped).
- Expected frames come only from the reference PNGs (`Fixtures/ReferenceImages_64/<Suite>/<test>[_<identifier>]@3x.png`),
  read with `Docs/Porting/tools/extract-boxes.swift` (pixels ÷ 3), plus z-order (subnode order) and
  spec semantics for occluded or clipped boxes. These are commented `unconfirmed` in the tests.
  Each assertion runs inside `ScreenScale.withValue(3)`. The `SnapshotReference(suite:test:identifier:)`
  mapping is explicit at every call site; `expectSnapshotLayout` fails if the image is missing.
- Pixel comparison is not done here (no rendering on the macOS host); KimeDisplay can render the
  same `TestNode` trees and compare against the same images.
- Upstream `XCTAssertThrows` on debug assertions → Swift Testing exit tests.
- Style delegate callbacks carry `LayoutElementStyle.Property` instead of property-name strings.

### Impl pass

- Six confirmed frames in `StackLayoutSpecSnapshotTests` had been read from boxes that the image clips
  at the host edge. In each, the last child overflows the 400pt host by one pixel. Evidence:
  `extract-boxes.swift` shows the box ending exactly at the 1200px image edge, and upstream's shrink
  arithmetic, ceiled at 3x by `ASLayout`'s initializer, gives a box one pixel longer:
  - `negativeViolationIsDistributedBasedOnSizeAndFlexFactor` and `…WithArbitraryFloats`: red height
    127 → 382/3. Sizes 300/100/200, shrink 2:1:2, violation −200: red = 200 − 200·80/220 = 127.27,
    which ceils to 127.333 at y = 273, so it ends at 400.333.
  - `negativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildren` and `…ArbitraryFloats`:
    yellow height 85/3 → 86/3. Yellow = 200 − 200·150/175 = 28.57, which ceils to 28.667 at
    y = 1115/3, so it ends at 400.333.
  - `negativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZero` and `…WithArbitraryFloats`:
    red width 428/3 → 143. Red = 200 − 200·50/175 = 142.86, which ceils to 143 at x = 772/3, so it
    ends at 400.333.
- All 24 `unconfirmed` frames match the upstream algorithm as implemented; none needed a correction.
- Added `LayoutSpecTests.concurrentStackMatchesSerialStack` (new): `isConcurrent` gives the serial result.

### Consolidation pass (KimeCore / KimeLayout / KimeData seams)

- Added `LayoutElementStyleTests.descriptionFormat` (new): pins the exact `LayoutElementStyle.description`
  string, so the move onto `ObjectDescription.make` is byte-identical. It passes against both the
  previous hand-formatted implementation and the new one. No existing assertion changed.

## Open issues

- Resolved: Background, Overlay and Inset implement only the restricted
  `calculateLayoutThatFits(_:restrictedTo:relativeToParentSize:)`, which ignores their own `style.size`
  as upstream does. Their plain `calculateLayoutThatFits(_:)` is upstream's inherited `ASLayoutSpec`
  one: a layout of `constrainedSize.min` with no sublayouts.
- Stack tests that depend on ASTextNode (baseline alignment) need a text node: moved to KimeNodes.
  The baseline code paths are ported but untested here.
- Overflow `testSizingBehaviour` blue box: the image cannot tell a 50x50 box from a clipped 100x100
  box; the 50x50 expectation follows the auto max size semantics, and the implementation agrees.
- Resolved (consolidation pass): KimeCore's `ParallelDispatch` and `ObjectDescription` are now used
  where they fit.
  - `StackUnpositionedLayout.forEachIndex` calls `ParallelDispatch.apply(iterations:)` (default width,
    which is `DispatchQueue.concurrentPerform`, exactly what it called before). `ParallelDispatch` does
    not preserve task-locals (worker threads see none; only the calling thread's iterations would), so
    the explicit `ScreenScale.withValue(scale)` re-application in each iteration stays.
  - `LayoutElementStyle.description` builds `DescriptionProperty` values and calls
    `ObjectDescription.make`; the local `objectAddress` helper is gone. `layoutPosition` is passed as a
    pre-formatted string because `ObjectDescription.valueString` prints a `CGPoint` with `%g`
    (`{1.5, 2}`), whereas the existing output uses Swift's `CGFloat` printing (`{1.5, 2.0}`).
  - Left alone, deliberately: `Layout.description` (`<Layout; size = …>`). `Layout` is a struct, so it
    has no address for `ObjectDescription.make` (`<Type: 0x…; …>`), and `makeWithoutObject` gives
    `{ … }`; either would change the output. The value-type descriptions (`LayoutDimension`,
    `LayoutSize`, `SizeRange`, `LayoutElementSize`, `EdgeInsets`, `TraitCollection`) are upstream's
    `NSStringFrom…` functions, not object descriptions, so no `ObjectDescription` helper applies.
- `ASLayoutElementContext` (transition IDs) and the `ASTraitCollection` object / `ASTraitEnvironment`
  must be provided by KimeDisplay. `ASThreadDictMaxConstraintSizeKey` by KimeLists.
- No `unsafe` annotations are used (`Docs/Porting/unsafe/KimeLayout.proposed.txt` is empty).
