import MapKit

// Group: V (video and map).
//
// MapKit (VectorKit) shares rendering resources between map views and tears them down on main some
// time after the last `MKMapView` is deallocated. Under Thread Sanitizer that teardown crashes
// (SEGV in `CFRelease` from `md::TileGroupNotificationManager::~TileGroupNotificationManager()`,
// `-[VKSharedResources dealloc]`), killing whichever suite runs at the time, when the live-map tests
// run early in a long test process (the whole KimeNodes module). Keeping one map view alive for the
// rest of the process keeps the shared resources alive, so the teardown never runs.

@MainActor enum MapTestMapKitKeepAlive {
    static let mapView = MKMapView(frame: .zero)

    /// Creates the retained map view (once).
    static func ensure() {
        _ = mapView
    }
}
