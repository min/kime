# Kime porting conventions

Kime is a pure-Swift port and idiomatic redesign of Texture (AsyncDisplayKit).
See [Contributing](../../CONTRIBUTING.md) for setup and verification.

## Reference

- Upstream source, read-only: `.upstream/Texture` (commit `d8aa8c7`, fetched by `Benchmarks/fetch-texture.sh`).
  `Source/` is the framework, `Tests/` the test suite.
- Upstream is the **behavioural** reference. The API is redesigned; behaviour is preserved unless a
  ledger entry says otherwise.
- Not ported at all: Yoga (`ASYogaUtilities`, `*+Yoga`), IGListKit glue, PINRemoteImage/PINCache
  adapters, AssetsLibrary. Mark their files `dropped` in the ledger of the module that would own them.

## Modules

| Module | Scope | Host |
|---|---|---|
| `KimeCore` | locks, atomics, queues, weak collections, integer map, hashing, configuration | macOS |
| `KimeLayout` | dimensions, size ranges, layout tree, layout element + style, layout specs, stack (flexbox) engine, trait collection value | macOS |
| `KimeData` | hierarchy change sets, array diffing, element map, sections, page table, range/tuning math, batch-fetch math, collection layout state | macOS |
| `KimeText` | text layout engine (`TextExperiment`), legacy TextKit components, attributed-string helpers | iOS sim |
| `KimeDisplay` | `DisplayNode`, pending state, backing view/layer, async display + transactions, layout transitions | iOS sim |
| `KimeNodes` | control, button, scroll, image, network image, multiplex image, text, editable text, video, map | iOS sim |
| `KimeLists` | data controller, range controller, cell node, collection/table node + view, pager | iOS sim |
| `KimeControllers` | node view controllers, navigation/tab controllers, visibility, debug tools | iOS sim |
| `KimeMarkdown` | Markdown parsing, document model, HTML rendering and code highlighting | macOS |
| `KimeMarkdownUI` | block rendering, streaming, selection and image loading | iOS sim |
| `KimeSwiftUI` | SwiftUI hosting, collections and Markdown views | iOS sim |
| `Kime` | umbrella product that re-exports the modules | iOS sim |

Host modules must not import UIKit. Foundation, CoreGraphics, QuartzCore and CoreText exist on
macOS and are fine. Define small value types where UIKit ones would be needed (for example an
`EdgeInsets` struct).
If something assigned to a host module genuinely needs UIKit, leave it out, and record in the
ledger which simulator module should take it.

Use the shared helpers in `KimeCore`, including
`ScreenScale.current` / `ScreenScale.withValue(_:operation:)`, and pixel snapping
`CGFloat/CGSize.flooredToPixel()`, `.ceiledToPixel()`, `.roundedToPixel()` (upstream
`ASScreenScale`, `ASFloorPixelValue`, `ASCeilPixelValue`, `ASRoundPixelValue`). Tests that depend on
pixel snapping pin the scale with `ScreenScale.withValue(3) { … }`.

## Naming and API shape

- Drop the `AS` / `_AS` prefix and use idiomatic Swift 6 naming: `ASDisplayNode` → `Node`, `ASDisplayView` → `NodeView`, `ASDisplayLayer` → `NodeLayer`, `ASNetworkImageNode` → `AsyncImageNode`, `ASSizeRange` → `SizeRange`, `ASStackLayoutSpec` → `StackLayout`, `_ASHierarchyChangeSet` → `HierarchyChangeSet`.
  Where a bare name collides with a Swift/Foundation/UIKit type, pick a clear alternative (`ComputedLayout`, `LayoutInsets`, `TraitCollection`, `Row`, `Column`, `Layers`, `Space`, `GridLayout`, `CellRow`).
- **Verb-only base names**: do not repeat the parameter noun in the method name (`add(subnode:)`, `insert(subnode:index:)`, `set(image:state:)`, `insert(items:)`, `select(item:animated:position:)`).
- **No parameter aliasing**: external argument labels match internal parameter names (`layout(sizeRange:)`, `measure(sizeRange:)`, `size(fitting:)`) rather than prepositional aliases (`in`, `for`, `with`, `at`, `to`).
- **No unnamed (`_`) parameters** on Kime public functions, initializers, or enum associated values (exemptions: mandatory UIKit/ObjC overrides, standard-library conformances, operators, subscripts, and `@resultBuilder` `build*` methods).
- **Swift idioms over ObjC delegates**: use closure handlers, value-type configuration structs, and `ObservationToken` rather than ObjC-style delegate protocols; keep protocols only for data sources and service/strategy interfaces (`ImageLoader`, `ImageCache`, `AnimatedImage`, `MapSnapshotting`, `LayoutElement`, `LayoutContainer`, `CollectionDataSource`, `TableDataSource`, `PagerDataSource`, etc.).
- Free C functions become initialisers, static members or methods (`ASSizeRangeMake` → `SizeRange.init`,
  `ASDimensionMakeWithPoints` → `Dimension.points(value:)`). `NS_ENUM`/`NS_OPTIONS` become `enum` / `OptionSet`.
- Prefer structs and enums; classes only where identity or inheritance is the point (nodes, specs
  only if subclassing is the extension mechanism).
- `std::vector` → `Array`, `std::atomic` → `Synchronization.Atomic`, C++ templates → generics.
- No ObjC runtime tricks: no swizzling, no `class_getInstanceMethod` override detection, no `NSProxy`,
  no associated objects, no `responds(to:)` flag caches, no KVC. Use overridable methods with sensible
  defaults, protocols with default implementations, explicit forwarding objects, stored properties.
  `@objc` / `NSObject` only where UIKit requires it (UIView/CALayer subclasses, UIKit delegate conformances).
- Access control: `public` for the API an app uses; `package` for what upstream exposed through
  `FrameworkPrivate`/`Internal` headers to other parts of the framework; `internal` otherwise.
  Tests use `@testable import`.
- Doc comments on public API: one or two lines of what it does, carried over from upstream headers
  where they still apply.

## Swift 6 concurrency

All targets build in Swift 6 language mode. Any concurrency diagnostic is a gate failure.

Deployment target is **iOS 26 / tvOS 26 / macOS 26**. Use current Swift and SDK APIs freely, with
no availability checks and no fallbacks for older systems. Drop upstream's OS-version branches
(`AS_AT_LEAST_IOS*`, `@available` guards) and its deprecated-API code paths, keeping only the
newest path; note in the ledger where that changes behaviour.

- Value types are `Sendable` (checked, not `@unchecked`).
- Locks: `Synchronization.Mutex` and `Atomic`. `KimeCore` provides the one recursive lock used as a
  node's instance lock. No semaphores or dispatch queues as state locks.
- Nodes (`DisplayNode` and subclasses) are lock-protected `Sendable` classes that can be created,
  configured and measured from any task. Only these are `@MainActor`: `view` / `layer` access,
  `didLoad`, `layout`, interface-state callbacks, and all API fronting UIKit views/controllers.
- Layout and drawing hooks called off the main thread (`layoutSpecThatFits`, `calculateSizeThatFits`,
  draw-parameter capture, the display closure) are `nonisolated`; closures are `@Sendable` and their
  captured parameters `Sendable`.
- Delegates and data sources are `@MainActor` protocols with default implementations.
- Offer `async` API where upstream had completion handlers or wait-until calls; Task cancellation
  must cancel the underlying work.
- Unsafe escapes (`@unchecked Sendable`, `nonisolated(unsafe)`, `unsafeBitCast`) are budgeted.
  Each use requires prior approval in [the allowlist](unsafe-allowlist.txt), including its path,
  symbol and locking invariant. Run `make check-unsafe` to verify the approved entries.
- `@preconcurrency import` only for Apple frameworks.
- `Sources/KimeClientConformance` shows the public API used from app code (a `@MainActor` type, a
  detached task, a custom actor). It may contain no unsafe annotation and no `@preconcurrency`.
  Add representative client code here for new public APIs.

## Tests

- Swift Testing (`import Testing`), `@Suite` per upstream test file, named after it without `AS`
  (`ASDimensionTests` → `DimensionTests`), one file per suite.
- Above each test: `// upstream: <File>.<testMethodName>`; new tests: `// new: <what it covers>`.
- Expected values come from upstream (its assertions, its reference images, or its documented
  behaviour) — never from running our implementation and pasting the output.
- OCMock usage becomes hand-written fakes/recorders; swizzling becomes injection.
- Threading tests are `async` tests or use explicit threads; no sleeps where a condition can be awaited.
- **Waiting for main-thread work in `@MainActor` tests**: a `@MainActor` Swift Testing body runs as a
  job on the main dispatch queue, so spinning the run loop inside it (`runRunLoop(until:)`,
  `RunLoop.main.run`) never drains blocks queued on the main queue (`DispatchQueue.main.async`,
  `MainActor` tasks, the pending-state flush) and times out. Make such tests `async` and use
  `await waitUntil { … }` from `KimeUITestSupport`, which suspends and lets the queue drain. Keep
  `runRunLoop` for work driven purely by run-loop observers or timers.
- Tests that touch process-wide state (shared controllers, global handlers, singletons) either scope
  their checks to objects they own or are `.serialized` — suites run in parallel.
- Every test target is also compiled for the iOS simulator, including the host modules' tests.
  Exit tests (`#expect(processExitsWith:)`) do not exist on iOS: put each test function that uses
  one inside `#if os(macOS)` … `#endif`. Do not use any other host-only testing API unguarded.
- Fixtures: `Fixtures.referenceImage(suite:name:)` and `Fixtures.resource(_:)` in `KimeTestSupport`
  (upstream `Tests/ReferenceImages_64` and `Tests/TestResources`, copied unmodified).
- Shared helpers go in `Tests/KimeTestSupport` (host-safe) or `Tests/KimeUITestSupport` (UIKit).

## Ledger: `Docs/Porting/<Module>.md`

```
# <Module> porting ledger

## Sources
| Upstream file | Swift file(s) | Status | Notes |
(status: skeleton / ported / dropped / moved to <Module>)

## Tests
| Upstream test | Swift test | Status | Notes |
(status: ported / adapted / dropped — one row per upstream test method; new tests listed after)

## Test changes
(impl pass only: assertion changed, why)

## Open issues
(anything blocked, deferred, or needing another module)
```
