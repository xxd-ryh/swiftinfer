# Install (decision tree)

Goal: get a working `swiftinfer` or the `SwiftInfer` SDK. Follow the first branch that matches.

```
Do you want to EMBED inference in your Swift app?
├─ YES → A. Swift Package Manager
└─ NO  → Do you have a Mac with Apple Silicon (M1/M2/M3/M4)?
         ├─ YES → B. Build from source (2 min)
         └─ NO  → C. Unsupported: stop here
```

## A. Embed via SPM (app developers)

Add to `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/xxd-ryh/swiftinfer.git", from: "0.1.0"),
],
targets: [
    .target(name: "YourApp", dependencies: [
        .product(name: "SwiftInfer", package: "swiftinfer")
    ])
]
```

First build compiles the MLX C++ core — allow a few minutes. Subsequent builds are incremental.

Xcode users: `File → Add Package Dependencies → https://github.com/xxd-ryh/swiftinfer`.

## B. Server binary from source

```bash
xcode-select --install          # provides Swift 5.9+ if missing
git clone https://github.com/xxd-ryh/swiftinfer.git
cd swiftinfer
swift build -c release
.build/release/swiftinfer serve --engine mock   # verify, no model needed
```

Prebuilt binaries are attached to each [release](https://github.com/xxd-ryh/swiftinfer/releases) (`swiftinfer-macos-arm64.tar.gz`, built by CI on macos-14):

```bash
curl -fsSL https://github.com/xxd-ryh/swiftinfer/releases/download/v0.1.0/swiftinfer-macos-arm64.tar.gz | tar -xz
./swiftinfer serve --engine mock
```

Homebrew tap: planned (a formula that builds from source takes very long because of the MLX C++ core; the prebuilt binary path above is the supported one-command route for now).

## C. Not supported (do not file issues)

- Intel Macs — MLX is Metal + Apple Silicon only. Use [Ollama](https://ollama.com).
- iOS/tvOS — the MLX examples stack does not yet declare iOS support for all targets; macOS-first.

## Verify your install

```bash
swiftinfer version           # -> swiftinfer 0.1.0
swiftinfer serve --engine mock &
curl http://127.0.0.1:8080/health   # -> {"status":"ok","model":"mock"}
```
