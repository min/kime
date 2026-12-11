import CoreLocation
import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeUITestSupport
import MapKit
import Testing
import UIKit

// Group: V (video and map). New tests for MapNode (upstream ASMapNode.mm had no tests). No test loads
// map tiles: snapshots come from `MapTestSnapshotter`, a fake `MapSnapshotting` that records each
// request and returns a solid image of the requested size with given annotation points, optionally
// blocking until cancelled. The live map only constructs an `MKMapView`.
//
// Expected values come from upstream ASMapNode.mm: `init` (defaults), `takeSnapshot` (needs a
// non-zero calculated layout; per-annotation image block), `setOptions:` (re-snapshots), `addLiveMap` /
// `removeLiveMap`, `setMapDelegate:`, `setAnnotations:` (`.zoomed` fits the region), and
// `regionToFitAnnotations:` (centre between the extremes, span twice the extent). Clearing the image
// and cancelling on exit from preload is Kime's documented behaviour (upstream kept the image).

/// A coordinate that is `Equatable` (`CLLocationCoordinate2D` is not).
struct MapTestCoordinate: Sendable, Equatable {
    let latitude: Double
    let longitude: Double

    init(_ latitude: Double, _ longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(coordinate.latitude, coordinate.longitude)
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// A fake snapshotter recording requests and cancellations.
final class MapTestSnapshotter: MapSnapshotting {
    struct Request: Sendable {
        let options: MapNode.SnapshotOptions
        let coordinates: [MapTestCoordinate]
    }

    let requests = CallRecorder<Request>()
    let cancellations = Counter()
    let completions = Counter()
    /// When true, each snapshot waits until its task is cancelled.
    let blocks: Bool

    init(blocks: Bool = false) {
        self.blocks = blocks
    }

    /// The point returned for the coordinate at `index`: inside any image at least 100×60.
    static func point(at index: Int) -> CGPoint {
        CGPoint(x: 10 + CGFloat(index) * 20, y: 30)
    }

    func snapshot(options: MapNode.SnapshotOptions, coordinates: [CLLocationCoordinate2D]) async throws -> MapSnapshot {
        requests.append(Request(options: options, coordinates: coordinates.map(MapTestCoordinate.init)))
        if blocks {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                cancellations.increment()
                throw error
            }
        }
        try Task.checkCancellation()
        let size = options.size == .zero ? CGSize(width: 1, height: 1) : options.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        completions.increment()
        return MapSnapshot(image: image, annotationPoints: coordinates.indices.map(Self.point(at:)))
    }
}

/// A map view delegate for identity checks.
@MainActor final class MapTestMapDelegate: NSObject, MKMapViewDelegate {}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct MapNodeTests {
    init() {
        // The live-map tests create and drop map views (see MapTestMapKitKeepAlive.swift).
        MapTestMapKitKeepAlive.ensure()
    }

    private static let snapshotSize = CGSize(width: 200, height: 100)

    private static func annotation(_ latitude: Double, _ longitude: Double) -> MKPointAnnotation {
        let annotation = MKPointAnnotation()
        annotation.coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return annotation
    }

    private static func regionsEqual(
        _ lhs: MKCoordinateRegion,
        _ rhs: MKCoordinateRegion,
        accuracy: Double = 1e-9
    ) -> Bool {
        abs(lhs.center.latitude - rhs.center.latitude) <= accuracy
            && abs(lhs.center.longitude - rhs.center.longitude) <= accuracy
            && abs(lhs.span.latitudeDelta - rhs.span.latitudeDelta) <= accuracy
            && abs(lhs.span.longitudeDelta - rhs.span.longitudeDelta) <= accuracy
    }

    private static var worldRegion: MKCoordinateRegion {
        MKCoordinateRegion(MKMapRect.world)
    }

    /// A map node measured at `snapshotSize` (upstream skips snapshots while the calculated size is zero).
    private static func measuredNode(_ snapshotter: MapTestSnapshotter) -> MapNode {
        let node = MapNode(snapshotter: snapshotter)
        sizeToFit(node, snapshotSize)
        return node
    }

    private static func enterPreload(_ node: MapNode) async {
        node.setInterfaceState(.preload)
        await waitForCATransactionQueue()
    }

    private static func exitPreload(_ node: MapNode) async {
        node.enterHierarchyState(.rangeManaged) // Ensures didExitPreloadState is called
        node.setInterfaceState([])
        await waitForCATransactionQueue()
    }

    // MARK: - Defaults

    // new: default options and flags (upstream `init` and `options`)
    @Test func defaults() {
        let snapshotter = MapTestSnapshotter()
        let node = MapNode(snapshotter: snapshotter)

        #expect(Self.regionsEqual(node.region, Self.worldRegion))
        #expect(Self.regionsEqual(node.options.region, Self.worldRegion))
        #expect(node.options.mapType == .standard)
        #expect(node.needsMapReloadOnBoundsChange)
        #expect(!node.isLiveMap)
        #expect(node.showAnnotationsOptions == .ignored)
        #expect(node.annotations.isEmpty)
        #expect(node.mapView == nil)
        #expect(node.mapDelegate == nil)
        #expect(node.clipsToBounds)
        #expect(node.snapshotter is MapTestSnapshotter)
        #expect(snapshotter.requests.count == 0)
    }

    // new: the default initialiser uses MapKitSnapshotter
    @Test func defaultSnapshotterIsMKMapSnapshotterProvider() {
        let node = MapNode()
        #expect(node.snapshotter is MapKitSnapshotter)
    }

    // new: the default snapshot options are the whole world with zero size and scale
    @Test func defaultSnapshotOptions() {
        let options = MapNode.SnapshotOptions()
        #expect(Self.regionsEqual(options.region, Self.worldRegion))
        #expect(options.mapType == .standard)
        #expect(options.size == .zero)
        #expect(options.scale == 0)
        #expect(options.showsBuildings)
    }

    // MARK: - Snapshots

    // new: entering preload takes a snapshot at the measured size and sets it as the image
    @Test func enteringPreloadSnapshotsAndSetsImage() async throws {
        let snapshotter = MapTestSnapshotter()
        let node = Self.measuredNode(snapshotter)
        #expect(node.image == nil)

        await Self.enterPreload(node)

        #expect(await waitUntil { node.image != nil })
        let request = try #require(snapshotter.requests.values.last)
        #expect(request.options.size == Self.snapshotSize)
        #expect(Self.regionsEqual(request.options.region, Self.worldRegion))
        #expect(request.coordinates.isEmpty)
        #expect(node.image?.size == Self.snapshotSize)
    }

    // new: with a zero calculated size no snapshot is taken (upstream `_snapshotAfterLayout`)
    @Test func noSnapshotWithoutLayout() async {
        let snapshotter = MapTestSnapshotter()
        let node = MapNode(snapshotter: snapshotter)

        await Self.enterPreload(node)
        for _ in 0..<10 {
            await Task.yield()
        }

        #expect(snapshotter.requests.count == 0)
        #expect(node.image == nil)
    }

    // new: a live map takes no snapshot on entering preload
    @Test func liveMapTakesNoSnapshot() async {
        let snapshotter = MapTestSnapshotter()
        let node = Self.measuredNode(snapshotter)
        node.isLiveMap = true
        _ = node.view

        await Self.enterPreload(node)
        for _ in 0..<10 {
            await Task.yield()
        }

        #expect(snapshotter.requests.count == 0)
        #expect(node.mapView != nil)
    }

    // new: exiting preload cancels a running snapshot
    @Test func exitingPreloadCancelsSnapshot() async {
        let snapshotter = MapTestSnapshotter(blocks: true)
        let node = Self.measuredNode(snapshotter)

        await Self.enterPreload(node)
        #expect(await waitUntil { snapshotter.requests.count == 1 })

        await Self.exitPreload(node)

        #expect(await waitUntil { snapshotter.cancellations.count == 1 })
        #expect(node.image == nil)
    }

    // new: exiting preload clears the snapshot image
    @Test func exitingPreloadClearsImage() async {
        let snapshotter = MapTestSnapshotter()
        let node = Self.measuredNode(snapshotter)

        await Self.enterPreload(node)
        #expect(await waitUntil { node.image != nil })

        await Self.exitPreload(node)

        #expect(node.image == nil)
    }

    // new: changing the region (options) re-snapshots with the new options (upstream `setOptions:`)
    @Test func regionChangeReSnapshots() async throws {
        let snapshotter = MapTestSnapshotter()
        let node = Self.measuredNode(snapshotter)
        await Self.enterPreload(node)
        #expect(await waitUntil { snapshotter.completions.count == 1 })

        let newRegion = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.33, longitude: -122.03),
            span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)
        )
        node.region = newRegion

        #expect(Self.regionsEqual(node.region, newRegion))
        #expect(await waitUntil { snapshotter.requests.count == 2 })
        let request = try #require(snapshotter.requests.values.last)
        #expect(Self.regionsEqual(request.options.region, newRegion))
    }

    // new: changing other options re-snapshots; setting equal options does not
    @Test func optionsChangeReSnapshots() async throws {
        let snapshotter = MapTestSnapshotter()
        let node = Self.measuredNode(snapshotter)
        await Self.enterPreload(node)
        #expect(await waitUntil { snapshotter.completions.count == 1 })

        var options = node.options
        node.options = options
        options.mapType = .satellite
        node.options = options

        #expect(await waitUntil { snapshotter.completions.count == 2 })
        #expect(snapshotter.requests.count == 2)
        let request = try #require(snapshotter.requests.values.last)
        #expect(request.options.mapType == .satellite)
    }

    // new: a changed option cancels the snapshot in flight before starting the new one
    @Test func optionsChangeCancelsRunningSnapshot() async {
        let snapshotter = MapTestSnapshotter(blocks: true)
        let node = Self.measuredNode(snapshotter)
        await Self.enterPreload(node)
        #expect(await waitUntil { snapshotter.requests.count == 1 })

        var options = node.options
        options.mapType = .hybrid
        node.options = options

        #expect(await waitUntil { snapshotter.cancellations.count == 1 })
        #expect(await waitUntil { snapshotter.requests.count == 2 })
    }

    // new: takeSnapshot() sets the image and passes the annotations' coordinates in order
    @Test func takeSnapshotSetsImage() async throws {
        let snapshotter = MapTestSnapshotter()
        let node = Self.measuredNode(snapshotter)
        node.annotations = [Self.annotation(10, 20), Self.annotation(30, 60)]

        try await node.takeSnapshot()

        #expect(node.image != nil)
        #expect(node.image?.size == Self.snapshotSize)
        let request = try #require(snapshotter.requests.values.last)
        #expect(request.coordinates == [MapTestCoordinate(10, 20), MapTestCoordinate(30, 60)])
    }

    // new: cancelling the task awaiting takeSnapshot() cancels the snapshot and leaves no image
    @Test func takeSnapshotCancellation() async {
        let snapshotter = MapTestSnapshotter(blocks: true)
        let node = Self.measuredNode(snapshotter)

        let task = Task { @MainActor in try await node.takeSnapshot() }
        #expect(await waitUntil { snapshotter.requests.count == 1 })
        task.cancel()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(snapshotter.cancellations.count == 1)
        #expect(node.image == nil)
    }

    // new: the static annotation image provider is called once per annotation, in order (upstream
    // `imageForStaticMapAnnotationBlock`)
    @Test func staticAnnotationImageProviderCalledPerAnnotation() async throws {
        let snapshotter = MapTestSnapshotter()
        let node = Self.measuredNode(snapshotter)
        let seen = CallRecorder<MapTestCoordinate>()
        let pin = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        node.annotationImageProvider = { annotation in
            seen.append(MapTestCoordinate(annotation.coordinate))
            return (image: pin, centerOffset: .zero)
        }
        let coordinates = [MapTestCoordinate(1, 2), MapTestCoordinate(3, 4), MapTestCoordinate(5, 6)]
        node.annotations = coordinates.map { Self.annotation($0.latitude, $0.longitude) }

        try await node.takeSnapshot()

        #expect(seen.values == coordinates)
        #expect(node.image?.size == Self.snapshotSize)
    }

    // MARK: - Region fitting

    // new: region(coordinates:) of no coordinates is the world (upstream `MKCoordinateRegionForMapRect(MKMapRectWorld)`)
    @Test func regionFittingNoCoordinatesIsWorld() {
        #expect(Self.regionsEqual(MapNode.region(coordinates: []), Self.worldRegion))
    }

    // new: region(coordinates:) centres between the extremes with twice their extent as span
    @Test func regionFittingTwoCoordinates() {
        let region = MapNode.region(coordinates: [
            MapTestCoordinate(10, 20).clCoordinate,
            MapTestCoordinate(30, 60).clCoordinate,
        ])
        // top-left (30, 20), bottom-right (10, 60): centre (30 - 20 * 0.5, 20 + 40 * 0.5), span (20 * 2, 40 * 2).
        let expected = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 20, longitude: 40),
            span: MKCoordinateSpan(latitudeDelta: 40, longitudeDelta: 80)
        )
        #expect(Self.regionsEqual(region, expected))
    }

    // new: region(coordinates:) uses the extremes of all coordinates, in any order and hemisphere
    @Test func regionFittingSeveralCoordinates() {
        let region = MapNode.region(coordinates: [
            MapTestCoordinate(-10, 5).clCoordinate,
            MapTestCoordinate(40, -30).clCoordinate,
            MapTestCoordinate(15, 25).clCoordinate,
        ])
        // top-left (40, -30), bottom-right (-10, 25): centre (40 - 50 * 0.5, -30 + 55 * 0.5), span (100, 110).
        let expected = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 15, longitude: -2.5),
            span: MKCoordinateSpan(latitudeDelta: 100, longitudeDelta: 110)
        )
        #expect(Self.regionsEqual(region, expected))
    }

    // new: region(coordinates:) of one coordinate is centred on it with a zero span
    @Test func regionFittingOneCoordinate() {
        let region = MapNode.region(coordinates: [MapTestCoordinate(37.5, -122.25).clCoordinate])
        let expected = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.5, longitude: -122.25),
            span: MKCoordinateSpan(latitudeDelta: 0, longitudeDelta: 0)
        )
        #expect(Self.regionsEqual(region, expected))
    }

    // new: setting annotations with `.zoomed` fits the region to them (snapshot mode)
    @Test func zoomedAnnotationsChangeRegion() {
        let node = MapNode(snapshotter: MapTestSnapshotter())
        node.showAnnotationsOptions = .zoomed

        node.annotations = [Self.annotation(10, 20), Self.annotation(30, 60)]

        let expected = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 20, longitude: 40),
            span: MKCoordinateSpan(latitudeDelta: 40, longitudeDelta: 80)
        )
        #expect(Self.regionsEqual(node.region, expected))
        #expect(node.annotations.count == 2)
    }

    // new: setting annotations with `.ignored` leaves the region
    @Test func ignoredAnnotationsLeaveRegion() {
        let node = MapNode(snapshotter: MapTestSnapshotter())

        node.annotations = [Self.annotation(10, 20), Self.annotation(30, 60)]

        #expect(Self.regionsEqual(node.region, Self.worldRegion))
    }

    // MARK: - Live map

    // new: isLiveMap creates an MKMapView in the node's view on load, and removes it when turned off
    @Test func liveMapCreatesAndRemovesMapView() {
        let node = MapNode(snapshotter: MapTestSnapshotter())
        node.isLiveMap = true
        #expect(node.isLiveMap)
        #expect(node.mapView == nil)

        let view = node.view

        let mapView = node.mapView
        #expect(mapView != nil)
        #expect(mapView?.superview === view)

        node.isLiveMap = false
        #expect(node.mapView == nil)
        #expect(mapView?.superview == nil)
    }

    // new: turning the live map on after load creates the map view immediately
    @Test func liveMapAfterLoad() {
        let node = MapNode(snapshotter: MapTestSnapshotter())
        let view = node.view
        #expect(node.mapView == nil)

        node.isLiveMap = true

        #expect(node.mapView?.superview === view)
    }

    // new: the live map gets the node's region, map type and annotations
    @Test func liveMapAppliesOptionsAndAnnotations() {
        let node = MapNode(snapshotter: MapTestSnapshotter())
        var options = node.options
        options.mapType = .satellite
        node.options = options
        let annotation = Self.annotation(10, 20)
        node.annotations = [annotation]
        node.isLiveMap = true

        _ = node.view

        #expect(node.mapView?.mapType == .satellite)
        #expect(node.mapView?.annotations.contains { $0 === annotation } == true)
    }

    // new: mapDelegate is applied to the map view when it is created and when changed later
    @Test func mapDelegateAppliedToMapView() {
        let node = MapNode(snapshotter: MapTestSnapshotter())
        let delegate = MapTestMapDelegate()
        node.mapDelegate = delegate
        node.isLiveMap = true

        _ = node.view
        #expect(node.mapView?.delegate === delegate)

        let other = MapTestMapDelegate()
        node.mapDelegate = other
        #expect(node.mapDelegate === other)
        #expect(node.mapView?.delegate === other)
    }

    // new: a live map node does not support layer backing
    @Test func supportsLayerBackingIsFalseWhileLive() {
        let node = MapNode(snapshotter: MapTestSnapshotter())
        node.isLiveMap = true
        #expect(!node.supportsLayerBacking)
    }

    // new: the live map view is sized to the node in layout
    @Test func liveMapViewSizedInLayout() {
        let node = MapNode(snapshotter: MapTestSnapshotter())
        node.isLiveMap = true
        _ = node.view
        sizeToFit(node, Self.snapshotSize)
        node.layoutIfNeeded()

        #expect(node.mapView?.frame == CGRect(origin: .zero, size: Self.snapshotSize))
    }

    // new: exiting preload removes the live map (upstream `didExitPreloadState`)
    @Test func exitingPreloadRemovesLiveMap() async {
        let node = Self.measuredNode(MapTestSnapshotter())
        node.isLiveMap = true
        _ = node.view
        await Self.enterPreload(node)
        #expect(node.mapView != nil)

        await Self.exitPreload(node)

        #expect(node.mapView == nil)
    }
}
