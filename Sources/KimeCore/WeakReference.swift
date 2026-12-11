/// A weak reference to an object.
///
/// Replaces upstream `ASWeakProxy` (an `NSProxy` forwarding to a weak target): where an API needs
/// a strongly-held stand-in for a weakly-held target (a display link target, a delegate), write a
/// small forwarding object that stores a `WeakReference` and forwards explicitly.
package struct WeakReference<Object: AnyObject> {
    package weak var object: Object?

    @inlinable package init(_ object: Object?) {
        self.object = object
    }
}

extension WeakReference: Sendable where Object: Sendable {}
