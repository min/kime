# Contributing to Kime

Use a Mac with Swift 6.2 or newer, Xcode with the iOS and tvOS 26 SDKs or newer, and the iOS 26.5 simulator runtime. The snapshot tests use an iPhone 17 with that runtime. To use the same SwiftFormat and SwiftLint versions as CI, run the following from the repository root.

```sh
scripts/install-lint-tools.sh .build/lint-bin
export PATH="$PWD/.build/lint-bin:$PATH"
```

## Run a focused test

From the repository root, run a host suite with the following command.

```sh
KIME_ONLY=CommonMarkSpecTests scripts/verify.sh KimeMarkdown test
```

For UI work, create a dedicated simulator in a subshell so cleanup runs even if a test fails.

```sh
(
  set -e
  name="local-$$"
  KIME_SIM=$(scripts/sim.sh create "$name")
  export KIME_SIM
  trap 'scripts/sim.sh delete "$name"' EXIT
  KIME_ONLY=MarkdownEnvironmentTests scripts/verify.sh KimeMarkdownUI test
)
```

## Prepare a pull request

- Describe the behavior change and add a regression test. Include a small example for changes to a public API.
- Follow the [Swift and concurrency conventions](Docs/Porting/CONVENTIONS.md). Update the relevant module ledger when changing Texture compatibility.
- Run `make format` if needed. Run the full checks below before committing. The simulator and host checks include Thread Sanitizer.
- After building the iOS simulator targets, run `make api-check` against the built modules. For intentional public API changes, run `make api-update`, review `Docs/API/iOS.txt` for unrelated SDK differences, and update the [migration guide](Docs/Migration.md).
- For changes to optional adapters or macros, run `scripts/verify-integrations.sh`. For performance changes, follow the [device benchmark guide](Benchmarks/README.md) and check that layout checksums match Texture.
- Include test results and any limitations in the pull request. Report security issues [privately](SECURITY.md).

```sh
(
  set -e
  make lint
  name="full-$$"
  KIME_SIM=$(scripts/sim.sh create "$name")
  export KIME_SIM
  trap 'scripts/sim.sh delete "$name"' EXIT
  make verify
  make verify-pure
)
```

The root package has no third-party dependencies. To build or test all UIKit-free targets directly on macOS, use `KIME_PURE=1 swift build` or `KIME_PURE=1 swift test`.
