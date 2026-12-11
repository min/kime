#if os(iOS) // upstream ASMapNode is iOS-only (TARGET_OS_IOS && AS_USE_MAPKIT)
    import CoreLocation
    import KimeCore
    import KimeDisplay
    import MapKit
    import Synchronization
    import UIKit

    /// A rendered map snapshot with annotation positions.
    public struct MapSnapshot: Sendable {
        public var image: UIImage
        public var annotationPoints: [CGPoint]

        public init(image: UIImage, annotationPoints: [CGPoint]) {
            self.image = image
            self.annotationPoints = annotationPoints
        }
    }

    /// Renders static map snapshots for a map node. Replaceable for tests.
    public protocol MapSnapshotting: Sendable {
        func snapshot(options: MapNode.SnapshotOptions, coordinates: [CLLocationCoordinate2D]) async throws
            -> MapSnapshot
    }

    /// The default snapshotter: `MKMapSnapshotter`, running off the main thread.
    public struct MapKitSnapshotter: MapSnapshotting {
        private static let callbackQueue = DispatchQueue(
            label: "dev.kime.map.snapshot",
            qos: .userInitiated,
            attributes: .concurrent
        )

        public init() {}

        public func snapshot(
            options: MapNode.SnapshotOptions,
            coordinates: [CLLocationCoordinate2D]
        ) async throws -> MapSnapshot {
            let runner = SnapshotRunner()
            return try await withTaskCancellationHandler {
                try await runner.run(options: options, coordinates: coordinates)
            } onCancel: {
                Task { await runner.cancel() }
            }
        }

        private actor SnapshotRunner {
            private var snapshotter: MKMapSnapshotter?
            private var cancelled = false

            func run(
                options: MapNode.SnapshotOptions,
                coordinates: [CLLocationCoordinate2D]
            ) async throws -> MapSnapshot {
                guard !cancelled, !Task.isCancelled else { throw CancellationError() }
                let snapshotter = MKMapSnapshotter(options: options.makeBackgroundMKOptions())
                self.snapshotter = snapshotter
                defer { self.snapshotter = nil }
                let snapshot = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<
                    MapSnapshot,
                    any Error
                >) in
                    snapshotter.start(with: MapKitSnapshotter.callbackQueue) { snapshot, error in
                        if let snapshot {
                            continuation.resume(returning: MapSnapshot(
                                image: snapshot.image,
                                annotationPoints: coordinates.map { snapshot.point(for: $0) }
                            ))
                        } else {
                            continuation.resume(throwing: error ?? CancellationError())
                        }
                    }
                }
                guard !cancelled, !Task.isCancelled else { throw CancellationError() }
                return snapshot
            }

            func cancel() {
                cancelled = true
                snapshotter?.cancel()
                snapshotter = nil
            }
        }
    }

    /// Shows a map: a static snapshot by default, or an interactive `MKMapView` when `isLiveMap`.
    open class MapNode: ImageNode {
        public struct AnnotationDisplayOptions: OptionSet, Sendable, Hashable {
            public let rawValue: UInt
            public init(rawValue: UInt) {
                self.rawValue = rawValue
            }

            public static let ignored: AnnotationDisplayOptions = []
            public static let zoomed = AnnotationDisplayOptions(rawValue: 1 << 0)
            public static let animated = AnnotationDisplayOptions(rawValue: 1 << 1)
        }

        public struct SnapshotOptions: Sendable, Hashable {
            public var region: MKCoordinateRegion
            public var mapType: MKMapType = .standard
            public var size: CGSize = .zero
            public var scale: CGFloat = 0
            public var showsBuildings = true

            public init(region: MKCoordinateRegion = MKCoordinateRegion(.world)) {
                self.region = region
            }

            @MainActor public func makeMKOptions() -> MKMapSnapshotter.Options {
                makeBackgroundMKOptions()
            }

            nonisolated func makeBackgroundMKOptions() -> MKMapSnapshotter.Options {
                let options = MKMapSnapshotter.Options()
                options.region = region
                options.mapType = mapType
                options.showsBuildings = showsBuildings
                if size.width > 0, size.height > 0 {
                    options.size = size
                }
                if scale > 0 {
                    options.traitCollection = UITraitCollection(displayScale: scale)
                }
                return options
            }

            public static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.region.center.latitude == rhs.region.center.latitude
                    && lhs.region.center.longitude == rhs.region.center.longitude
                    && lhs.region.span.latitudeDelta == rhs.region.span.latitudeDelta
                    && lhs.region.span.longitudeDelta == rhs.region.span.longitudeDelta
                    && lhs.mapType == rhs.mapType && lhs.size == rhs.size
                    && lhs.scale == rhs.scale && lhs.showsBuildings == rhs.showsBuildings
            }

            public func hash(into hasher: inout Hasher) {
                hasher.combine(region.center.latitude)
                hasher.combine(region.center.longitude)
                hasher.combine(region.span.latitudeDelta)
                hasher.combine(region.span.longitudeDelta)
                hasher.combine(mapType)
                hasher.combine(size.width)
                hasher.combine(size.height)
                hasher.combine(scale)
                hasher.combine(showsBuildings)
            }
        }

        public typealias AnnotationImageProvider = @MainActor (any MKAnnotation) -> (
            image: UIImage,
            centerOffset: CGPoint
        )?

        // MARK: - Stored state

        struct State: Sendable {
            var options = SnapshotOptions()
            var isLiveMap = false
            var needsMapReloadOnBoundsChange = true
            var showAnnotationsOptions: MapNode.AnnotationDisplayOptions = .ignored
            var hasSnapshotter = false
            var snapshotAfterLayout = false
            var measuredSize = CGSize.zero
        }

        nonisolated let mapStorage = Mutex(State())
        nonisolated public let snapshotter: any MapSnapshotting

        var mapViewStorage: MKMapView?
        weak var mapDelegateStorage: (any MKMapViewDelegate)?
        var annotationsStorage: [any MKAnnotation] = []
        var snapshotTask: Task<Void, Never>?
        var snapshotGeneration = 0
        public var annotationImageProvider: AnnotationImageProvider?

        // MARK: - Initialisation

        nonisolated public init(snapshotter: any MapSnapshotting) {
            self.snapshotter = snapshotter
            super.init()
            backgroundColor = defaultPlaceholderColor
            clipsToBounds = true
            isUserInteractionEnabled = true
        }

        nonisolated public convenience override init() {
            self.init(snapshotter: MapKitSnapshotter())
        }

        // MARK: - Configuration

        nonisolated public var options: SnapshotOptions {
            get { mapStorage.withLock { $0.options } }
            set {
                let needsMainUpdate = mapStorage.withLock { state -> Bool in
                    guard state.options != newValue else { return false }
                    state.options = newValue
                    return state.isLiveMap || state.hasSnapshotter
                }
                guard needsMainUpdate else { return }
                MainThread.perform { [self] in
                    if isLiveMap {
                        applySnapshotOptions()
                    } else if mapStorage.withLock({ $0.hasSnapshotter }) {
                        destroySnapshotter()
                        startSnapshot()
                    }
                }
            }
        }

        nonisolated public var region: MKCoordinateRegion {
            get { mapStorage.withLock { $0.options.region } }
            set {
                var options = options
                options.region = newValue
                self.options = options
            }
        }

        @MainActor public var mapView: MKMapView? {
            mapViewStorage
        }

        nonisolated public var isLiveMap: Bool {
            get { mapStorage.withLock { $0.isLiveMap } }
            set {
                assert(
                    !(newValue && isLayerBacked),
                    "MapNode can not use the interactive map feature whilst isLayerBacked is true; set isLayerBacked to false to use the interactive map feature."
                )
                let changed = mapStorage.withLock { state -> Bool in
                    guard state.isLiveMap != newValue else { return false }
                    state.isLiveMap = newValue
                    return true
                }
                guard changed else { return }
                MainThread.perform { [self] in
                    if newValue {
                        destroySnapshotter()
                    }
                    guard isLoaded, isLiveMap == newValue else { return }
                    if newValue {
                        addLiveMap()
                    } else {
                        removeLiveMap()
                    }
                }
            }
        }

        nonisolated public var needsMapReloadOnBoundsChange: Bool {
            get { mapStorage.withLock { $0.needsMapReloadOnBoundsChange } }
            set { mapStorage.withLock { $0.needsMapReloadOnBoundsChange = newValue } }
        }

        @MainActor public var mapDelegate: (any MKMapViewDelegate)? {
            get { mapDelegateStorage }
            set {
                mapDelegateStorage = newValue
                mapViewStorage?.delegate = newValue
            }
        }

        @MainActor public var annotations: [any MKAnnotation] {
            get { annotationsStorage }
            set {
                annotationsStorage = newValue
                let showAnnotationsOptions = showAnnotationsOptions
                if isLiveMap {
                    if let mapView = mapViewStorage {
                        mapView.removeAnnotations(mapView.annotations)
                        mapView.addAnnotations(newValue)
                        if showAnnotationsOptions.contains(.zoomed) {
                            mapView.showAnnotations(
                                mapView.annotations,
                                animated: showAnnotationsOptions.contains(.animated)
                            )
                        }
                    }
                } else if showAnnotationsOptions.contains(.zoomed) {
                    region = Self.region(coordinates: newValue.map(\.coordinate))
                } else {
                    startSnapshot()
                }
            }
        }

        nonisolated public var showAnnotationsOptions: MapNode.AnnotationDisplayOptions {
            get { mapStorage.withLock { $0.showAnnotationsOptions } }
            set { mapStorage.withLock { $0.showAnnotationsOptions = newValue } }
        }

        @MainActor public func takeSnapshot() async throws {
            if snapshotTask != nil {
                snapshotTask?.cancel()
                snapshotTask = nil
                snapshotGeneration += 1
            }
            let annotations = annotationsStorage
            let snapshot = try await snapshotter.snapshot(
                options: snapshotOptions(),
                coordinates: annotations.map(\.coordinate)
            )
            try Task.checkCancellation()
            image = compositeAnnotations(annotations, onto: snapshot)
        }

        nonisolated public static func region(coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
            guard !coordinates.isEmpty else { return MKCoordinateRegion(MKMapRect.world) }
            var topLeft = CLLocationCoordinate2D(latitude: -90, longitude: 180)
            var bottomRight = CLLocationCoordinate2D(latitude: 90, longitude: -180)
            for coordinate in coordinates {
                topLeft = CLLocationCoordinate2D(
                    latitude: max(topLeft.latitude, coordinate.latitude),
                    longitude: min(topLeft.longitude, coordinate.longitude)
                )
                bottomRight = CLLocationCoordinate2D(
                    latitude: min(bottomRight.latitude, coordinate.latitude),
                    longitude: max(bottomRight.longitude, coordinate.longitude)
                )
            }
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(
                    latitude: topLeft.latitude - (topLeft.latitude - bottomRight.latitude) * 0.5,
                    longitude: topLeft.longitude + (bottomRight.longitude - topLeft.longitude) * 0.5
                ),
                span: MKCoordinateSpan(
                    latitudeDelta: abs(topLeft.latitude - bottomRight.latitude) * 2,
                    longitudeDelta: abs(bottomRight.longitude - topLeft.longitude) * 2
                )
            )
        }

        // MARK: - Overrides

        @MainActor open override func didLoad() {
            super.didLoad()
            if isLiveMap {
                addLiveMap()
            }
        }

        nonisolated open override var isLayerBacked: Bool {
            get { super.isLayerBacked }
            set {
                assert(
                    !(newValue && isLiveMap),
                    "MapNode can not be layer backed whilst isLiveMap is true; set isLiveMap to false to use layer backing."
                )
                super.isLayerBacked = newValue
            }
        }

        @MainActor open override func didEnterPreload() {
            super.didEnterPreload()
            if isLiveMap {
                addLiveMap()
            } else if image == nil {
                startSnapshot()
            }
        }

        @MainActor open override func didExitPreload() {
            super.didExitPreload()
            destroySnapshotter()
            mapStorage.withLock { $0.snapshotAfterLayout = false }
            image = nil
            if isLiveMap {
                removeLiveMap()
            }
        }

        nonisolated open override func size(fitting: CGSize) -> CGSize {
            let size = Self.isValidForLayout(fitting) ? fitting : .zero
            if size.width > 0, size.height > 0 {
                mapStorage.withLock { $0.measuredSize = size }
            }
            if updateSnapshotSize(size) {
                Task { @MainActor [weak self] in self?.reloadSnapshotIfNeeded() }
            }
            return size
        }

        nonisolated open override func measuredLayoutDidChange() {
            super.measuredLayoutDidChange()
            if mapStorage.withLock({ $0.snapshotAfterLayout }) {
                Task { @MainActor [weak self] in
                    guard let self, mapStorage.withLock({ $0.snapshotAfterLayout }) else { return }
                    startSnapshot()
                }
            }
        }

        @MainActor open override func layout() {
            super.layout()
            if isLiveMap {
                mapViewStorage?.frame = CGRect(origin: .zero, size: measuredSize)
            } else if needsMapReloadOnBoundsChange, updateSnapshotSize(bounds.size) {
                reloadSnapshotIfNeeded()
            }
        }

        nonisolated open override var supportsLayerBacking: Bool {
            !isLiveMap && super.supportsLayerBacking
        }

        // MARK: - Internal

        @MainActor func addLiveMap() {
            guard mapViewStorage == nil else { return }
            let mapView = MKMapView(frame: .zero)
            mapView.delegate = mapDelegateStorage
            mapViewStorage = mapView
            applySnapshotOptions()
            mapView.addAnnotations(annotationsStorage)
            setNeedsLayout()
            view.addSubview(mapView)

            let showAnnotationsOptions = showAnnotationsOptions
            if showAnnotationsOptions.contains(.zoomed) {
                mapView.showAnnotations(mapView.annotations, animated: showAnnotationsOptions.contains(.animated))
            }
        }

        @MainActor func removeLiveMap() {
            mapViewStorage?.removeFromSuperview()
            mapViewStorage = nil
        }

        @MainActor func startSnapshot() {
            guard measuredLayoutSize() != .zero else {
                mapStorage.withLock { $0.snapshotAfterLayout = true }
                return
            }
            mapStorage.withLock {
                $0.snapshotAfterLayout = false
                $0.hasSnapshotter = true
            }
            guard snapshotTask == nil else { return }

            let annotations = annotationsStorage
            let options = snapshotOptions()
            let coordinates = annotations.map(\.coordinate)
            let snapshotter = snapshotter
            snapshotGeneration += 1
            let generation = snapshotGeneration
            snapshotTask = Task { @MainActor [weak self] in
                let snapshot = try? await snapshotter.snapshot(options: options, coordinates: coordinates)
                guard let self, snapshotGeneration == generation else { return }
                snapshotTask = nil
                guard let snapshot, !Task.isCancelled else { return }
                image = compositeAnnotations(annotations, onto: snapshot)
            }
        }

        @MainActor func destroySnapshotter() {
            snapshotTask?.cancel()
            snapshotTask = nil
            snapshotGeneration += 1
            mapStorage.withLock { $0.hasSnapshotter = false }
        }

        @MainActor func applySnapshotOptions() {
            guard let mapView = mapViewStorage else { return }
            let options = options
            mapView.setRegion(options.region, animated: true)
            mapView.mapType = options.mapType
            mapView.showsBuildings = options.showsBuildings
        }

        @MainActor func snapshotOptions() -> SnapshotOptions {
            var options = options
            if options.size == .zero {
                options.size = measuredLayoutSize()
            }
            return options
        }

        @MainActor func measuredLayoutSize() -> CGSize {
            let size = measuredLayout?.size ?? .zero
            return size != .zero ? size : mapStorage.withLock { $0.measuredSize }
        }

        @MainActor func compositeAnnotations(_ annotations: [any MKAnnotation], onto snapshot: MapSnapshot) -> UIImage {
            let image = snapshot.image
            guard !annotations.isEmpty else { return image }
            let finalImageRect = CGRect(origin: .zero, size: image.size)
            let provider = annotationImageProvider
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            format.opaque = true
            return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                image.draw(at: .zero)
                for (index, annotation) in annotations.enumerated() {
                    let pin = provider?(annotation) ?? Self.defaultPin
                    guard index < snapshot.annotationPoints.count else { continue }
                    var point = snapshot.annotationPoints[index]
                    guard finalImageRect.contains(point) else { continue }
                    let pinSize = pin.image.size
                    point.x += pin.centerOffset.x - pinSize.width / 2
                    point.y += pin.centerOffset.y - pinSize.height / 2
                    pin.image.draw(at: point)
                }
            }
        }

        nonisolated static let defaultPin: (image: UIImage, centerOffset: CGPoint) = {
            let configuration = UIImage.SymbolConfiguration(pointSize: 28, weight: .regular)
            let image = UIImage(systemName: "mappin", withConfiguration: configuration)?
                .withTintColor(.systemRed, renderingMode: .alwaysOriginal) ?? UIImage()
            return (image, CGPoint(x: 0, y: -image.size.height / 2))
        }()

        nonisolated func updateSnapshotSize(_ size: CGSize) -> Bool {
            guard size.width > 0, size.height > 0 else { return false }
            return mapStorage.withLock { state -> Bool in
                guard state.options.size != size else { return false }
                state.options.size = size
                return state.hasSnapshotter
            }
        }

        @MainActor func reloadSnapshotIfNeeded() {
            guard !isLiveMap, mapStorage.withLock({ $0.hasSnapshotter }) else { return }
            destroySnapshotter()
            startSnapshot()
        }

        nonisolated static func isValidForLayout(_ size: CGSize) -> Bool {
            size.width >= 0 && size.height >= 0
                && size.width < .greatestFiniteMagnitude && size.height < .greatestFiniteMagnitude
        }
    }
#endif
