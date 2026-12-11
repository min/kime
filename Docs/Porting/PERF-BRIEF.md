# Measuring performance changes

Use a clean checkout and record the revision, Xcode version, device, OS and build configuration. See the [benchmark guide](../../Benchmarks/README.md) for signing and setup.

1. Profile a representative scenario with `scripts/bench-profile.sh testLayoutSerial`. Pass `texture` as the second argument for an upstream profile.
2. Compare the same scenario before and after the change on the same device. Use `scripts/bench.sh --only testLayoutSerial,testSanityChecksums`. Verify that layout checksums agree before interpreting timings.
3. Check clock time, CPU time, main-thread work and memory together. Repeat after the device cools down. Measure related scenarios to catch regressions.
4. Run the [full checks](../../CONTRIBUTING.md#prepare-a-pull-request) and include the measurements and any tradeoffs in the pull request.

The device scripts coordinate access through a machine-wide lock. Always use them for device builds, profiling and tests.

Historical results and notes on previous experiments are in [the benchmark report](BENCHMARKS.md) and [the performance notes](perf/).
