extension Samples {
    static let shell = ##"""
    #!/usr/bin/env bash
    set -euo pipefail

    # Deploy script
    readonly APP_NAME="kime-demo"
    VERSION=${1:-"1.0.0"}
    LOG_DIR="$HOME/logs/${APP_NAME}"

    log() {
      local level=$1; shift
      echo "[$(date +%H:%M:%S)] [$level] $*" >&2
    }

    function build {
      if [[ -z "${CI:-}" && $# -gt 0 ]]; then
        log info "building $APP_NAME v$VERSION"
      elif [ -f Makefile ]; then
        make -j"$(nproc)" release 2>/dev/null || return 1
      else
        echo 'nothing to build: $NOT_EXPANDED'
      fi
    }

    for file in src/*.swift; do
      count=$((count + 1))
      case "$file" in
        *Tests.swift) continue ;;
        *) printf '%s\n' "$file" ;;
      esac
    done

    cat <<EOF > "$LOG_DIR/summary.txt"
    Deployed $APP_NAME at $(date)
    Version: ${VERSION}
    EOF

    cat <<-'RAW'
    ⇥Literal $NOT_A_VAR here
    ⇥RAW

    mkdir -p "$LOG_DIR" && cd "$LOG_DIR" || exit 2
    build "$@" | tee -a build.log
    export PATH="$PATH:/opt/bin" # trailing comment
    echo done
    """##.replacing("⇥", with: "\t")

    static let console = ##"""
    $ git clone https://github.com/example/kime.git
    Cloning into 'kime'...
    remote: Enumerating objects: 1024, done.
    Receiving objects: 100% (1024/1024), 2.10 MiB | 4.2 MiB/s, done.
    $ cd kime && swift build -c release
    Building for production...
    [1/12] Compiling KimeCore Node.swift
    [12/12] Linking demo
    Build complete! (12.34s)
    $ export KIME_PURE=1  # host only
    $ swift test --filter "HighlighterTests" 2>&1 | tail -n 3
    ✔ Test run with 42 tests passed after 0.512 seconds.
    $ echo "Home is $HOME" \
    >   'and more'
    Home is /Users/me and more
    % ls -la ~/Developer | grep kime
    drwxr-xr-x  12 me  staff  384 Dec  7 10:00 kime
    $ swift --version
    Apple Swift version 6.2 (swiftlang-6.2.0.1.1)
    Target: arm64-apple-macosx26.0
    $ for f in *.swift; do wc -l "$f"; done
          42 Package.swift
    $ if [ -d .build ]; then echo "built"; fi
    built
    $ make clean
    rm -rf .build
    $ echo $?
    0
    $
    """##

    static let diff = ##"""
    diff --git a/Sources/App.swift b/Sources/App.swift
    index 3b18e51..a9c2f04 100644
    --- a/Sources/App.swift
    +++ b/Sources/App.swift
    @@ -1,8 +1,9 @@ import Foundation
     import Foundation

    -let greeting = "Hello"
    +let greeting = "Hello, world"
    +let count = 42

     func main() {
    --- removed line that starts with dashes
    +++ added line that starts with pluses
         print(greeting)
     }
    @@ -20,3 +21,3 @@ struct Config {
    -    var debug = false
    +    var debug = true
         var name: String
     }
    \ No newline at end of file
    diff --git a/README.md b/README.md
    new file mode 100644
    --- /dev/null
    +++ b/README.md
    @@ -0,0 +1,2 @@
    +# Readme
    +Hello
    diff --git a/old.txt b/new.txt
    similarity index 90%
    rename from old.txt
    rename to new.txt
    """##

    static let dockerfile = ##"""
    # syntax=docker/dockerfile:1.7
    ARG SWIFT_VERSION=6.2

    FROM swift:${SWIFT_VERSION}-jammy AS build
    WORKDIR /src
    COPY Package.swift Package.resolved ./
    RUN swift package resolve
    COPY . .
    RUN --mount=type=cache,target=/src/.build \
        swift build -c release --static-swift-stdlib && \
        cp "$(swift build -c release --show-bin-path)/app" /usr/local/bin/app

    FROM ubuntu:24.04
    LABEL org.opencontainers.image.title="kime-demo" \
          maintainer='team@example.com'
    ENV APP_ENV=production \
        PORT=8080
    RUN apt-get update \
     && apt-get install -y --no-install-recommends ca-certificates \
     # comment inside continuation
     && rm -rf /var/lib/apt/lists/*
    COPY --from=build /usr/local/bin/app /usr/local/bin/app
    EXPOSE 8080/tcp
    USER nobody:nogroup
    HEALTHCHECK --interval=30s CMD curl -f http://localhost:$PORT/health || exit 1
    ENTRYPOINT ["/usr/local/bin/app"]
    CMD ["serve", "--port", "8080"]
    RUN <<EOF
    echo "heredoc body $PORT"
    EOF
    """##

    static let makefile = ##"""
    # Build configuration
    SWIFT ?= swift
    CONFIG := release
    FLAGS += -c $(CONFIG) --jobs 8
    SOURCES = $(wildcard Sources/**/*.swift)
    VERSION != git describe --tags

    .PHONY: all build test clean

    all: build test

    build: $(SOURCES)
    ⇥@echo "Building $(CONFIG) with $@"
    ⇥$(SWIFT) build $(FLAGS)

    test: build
    ⇥$(SWIFT) test --parallel 2>&1 | tee test.log

    %.o: %.c
    ⇥$(CC) -c $< -o $@ $(CFLAGS)

    clean:
    ⇥rm -rf .build $(wildcard *.log) # remove artifacts

    ifeq ($(CONFIG),debug)
    FLAGS += -Xswiftc -DDEBUG
    else
    FLAGS += -Xswiftc -O
    endif

    define HELP_TEXT
    Usage: make [target]
    endef

    export HELP_TEXT
    include config.mk
    """##.replacing("⇥", with: "\t")
}
