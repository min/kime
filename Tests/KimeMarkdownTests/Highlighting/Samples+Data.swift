extension Samples {
    static let json = ##"""
    {
      "name": "kime-demo",
      "version": "1.2.0",
      "private": true,
      "description": "Says \"hello\" with escapes \u00e9 and emoji 😀",
      "main": null,
      "scripts": {
        "build": "swift build -c release",
        "test": "swift test --parallel"
      },
      "keywords": ["ui", "swift", "markdown"],
      "limits": {
        "maxItems": 1000,
        "ratio": -0.75,
        "epsilon": 1.5e-9,
        "big": 6.02E+23
      },
      "contributors": [
        { "name": "Ann", "active": true },
        { "name": "Bo", "active": false, "roles": [] }
      ],
      "nested": { "a": { "b": { "c": [1, [2, [3]]] } } },
      "paths": {
        "windows": "C:\\Program Files\\Kime",
        "url": "https://example.com/?q=a:b"
      },
      "empty": {},
      "zero": 0,
      "unicode": "日本語 ✓",
      "last": "value"
    }
    """##

    static let yaml = ##"""
    # CI workflow
    name: Build & Test
    on:
      push:
        branches: [main, "release/*"]
      pull_request: {}

    env:
      SWIFT_VERSION: "6.2"
      RETRIES: 3
      RATIO: 0.5
      HEX: 0x1F
      ENABLED: true
      NOTHING: null
      TILDE: ~

    defaults: &defaults
      runs-on: macos-15
      timeout-minutes: 30

    jobs:
      build:
        <<: *defaults
        steps:
          - uses: actions/checkout@v4
          - name: 'Build it'
            run: swift build -c release   # inline comment
          - name: Test
            run: |
              swift test --parallel
              echo "done: #not-a-comment"
          - name: Folded
            description: >-
              This is folded
              text.
            if: ${{ github.event_name == 'push' }}
        matrix:
          os: [macos-14, macos-15]
          include:
            - { os: macos-15, xcode: "16.0" }
    tags: !!set
      ? a
      ? b
    ---
    second: document
    ...
    """##

    static let toml = ##"""
    # Package manifest
    title = "Kime \"demo\""
    version = '1.0.0'
    enabled = true
    retries = 3
    ratio = 0.75
    hex = 0xDEAD_BEEF
    oct = 0o755
    bin = 0b1101
    big = 1_000_000
    float = -3.14e+2
    infinite = inf
    not_a_number = nan
    released = 1979-05-27T07:32:00Z
    local_date = 2024-01-15

    [owner]
    name = "Min"
    "quoted key" = "value"
    site.url = "https://example.com"

    [dependencies]
    kime = { version = "0.1", features = ["markdown", "ui"] }
    swift-syntax = { git = "https://github.com/swiftlang/swift-syntax", tag = "600.0.0" }

    [[targets]]
    name = "app"
    sources = [
      "Sources/App",  # main
      "Sources/Shared",
    ]

    [targets.settings]
    description = """
    Multi-line
    "basic" string
    """
    regex = '''\d+ 'raw' text'''
    literal_path = 'C:\Users\kime'
    """##
}
