# Kime agent guide

Kime is a pure-Swift 6 port and idiomatic redesign of Texture (AsyncDisplayKit) targeting **iOS 26 / tvOS 26 / macOS 26**. Read [Docs/Porting/CONVENTIONS.md](Docs/Porting/CONVENTIONS.md) for the full module map, API conventions, and porting rules.

## Native Swift & iOS conventions

- **Swift 6 strict concurrency everywhere**: every target builds in Swift 6 language mode with zero concurrency diagnostics. No `@available` guards for older OS versions.
- **Unsafe escapes are budgeted**: never add `@unchecked Sendable`, `nonisolated(unsafe)`, `unsafeBitCast`, or `@exclusivity(unchecked)` under `Sources/` without an approved entry in [Docs/Porting/unsafe-allowlist.txt](Docs/Porting/unsafe-allowlist.txt). `Sources/KimeClientConformance` may contain none (and no `@preconcurrency`). Gate: `KIME_STRICT=1 scripts/check-unsafe.sh`.
- **Locks & isolation**: use `Synchronization.Mutex` and `Synchronization.Atomic` (plus `KimeCore`'s recursive unfair lock where node reentrancy requires it). Never use semaphores or dispatch queues as state locks. Keep `view`/`layer` access, `didLoad`, `layout`, and interface-state callbacks `@MainActor`; keep node creation, layout (`layoutSpecThatFits`, `calculateSizeThatFits`), and display closures `nonisolated` and safe off the main thread.
- **No ObjC runtime tricks**: no swizzling, associated objects, `NSProxy`, `responds(to:)` flag caches, or KVC. Use `@objc`/`NSObject` only where UIKit/CoreAnimation requires it.
- **Type & file hygiene**: prefer immutable value types (`let`, `struct`, `enum`, checked `Sendable`). Keep each top-level type in a same-named Swift file when adding new components (extensions may stay with the type they extend).
- **Property organization**: group stored properties by access control, then declaration kind (`static let`, `static var`, `let`, `lazy var`, `var`). Use `// swiftformat:sort:begin` / `// swiftformat:sort:end` where alphabetical ordering should be maintained by `make format` (never reorder properties with source-order dependencies).
- **Avoid force unwraps in new code**: prefer optional binding, early returns, typed fallbacks, or explicit invariant checks (`precondition` / `fatalError` with context).
- **Descriptive UIKit naming**: name UIKit view/controller references for their concrete role (e.g. `collectionView`, `viewController`, `navigationController`) rather than opaque abbreviations like `vc` or `nav`.
- **Named closure parameters**: prefer named parameters in multiline closures over `$0`/`$1`.

## Iteration & verification workflow

- **While iterating** on a feature, bug fix, or performance pass, build and run only the targeted test suite (`KIME_ONLY=<Suite> scripts/verify.sh <Module> test`) or targeted device benchmark (`scripts/bench.sh --only <test>`). Do not run full formatting, linting, or the whole test suite between every edit.
- **Before committing or pushing**, run the full validation pass in one go:
  1. `make format` (or `make lint` to verify `swiftformat --lint .`, `swiftlint --strict --quiet`, and `KIME_STRICT=1 scripts/check-unsafe.sh`)
  2. `KIME_STRICT=1 scripts/verify.sh all full` (iOS + tvOS builds, full simulator test suite, Thread Sanitizer)
  3. `KIME_PURE=1 KIME_STRICT=1 scripts/verify.sh pure full` (host pure targets + TSan)
- **Simulators**: create a dedicated simulator (`scripts/sim.sh create <name>`), pass `KIME_SIM=<udid>` to `scripts/verify.sh`, and delete it (`scripts/sim.sh delete <name>`) when done.
- **On-device benchmarks & profiling**: always run through `scripts/bench.sh` and `scripts/bench-profile.sh` (which acquire `/tmp/kime-bench-device.lock`). Never invoke `xcodebuild` or `xctrace` directly against the connected phone. Verify `testSanityChecksums` matches upstream Texture after any performance change.
