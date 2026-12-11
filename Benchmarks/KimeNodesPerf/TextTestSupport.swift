import CoreGraphics

// The one helper of Tests/KimeNodesTests/Text/TextTestSupport.swift that TextNodePerformanceTests
// uses (that file also needs the snapshot support, which this on-device target does not build).

/// Upstream `CGSizeEqualToSizeWithIn`: both dimensions differ by less than `delta`.
func textTestSizesEqual(_ size1: CGSize, _ size2: CGSize, within delta: CGFloat) -> Bool {
    abs(size1.width - size2.width) < delta && abs(size1.height - size2.height) < delta
}
