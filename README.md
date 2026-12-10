# SwiftInfer

**Put MLX inference inside your Mac app: one Swift package, five lines of code, no HTTP hop.**

The Swift-native way to run local LLMs on Apple Silicon — as an **embeddable SDK** (SPM) that runs inference in-process on Metal, with an optional **one-binary OpenAI-compatible server** when you want an endpoint instead.

```swift
import SwiftInfer

let engine = try await MLXEngine.load("qwen3:1.7b")   // 4-bit, from mlx-community
let stream = engine.stream(messages: [
    .init(role: .user, content: "Explain unified memory in one sentence.")
])
for try await delta in stream {
    if case .text(let text) = delta { print(text, terminator: "") }
}
```

Everything runs **in-process** — no localhost server, no serialization, no context switch. That's the whole point of doing this in Swift instead of wrapping a Python runtime.

[![CI](https://github.com/xxd-ryh/swiftinfer/actions/workflows/ci.yml/badge.svg)](https://github.com/xxd-ryh/swiftinfer/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20·%20Apple%20Silicon-black)

---

## Why another MLX project?

The MLX server space is crowded — and good: [Rapid-MLX](https://github.com/raullenchai/Rapid-MLX), [mlx-serve](https://github.com/ddalcu/mlx-serve), [SharpAI/SwiftLM](https://github.com/SharpAI/SwiftLM), [mlx-omni-server](https://github.com/madroidmaq/mlx-omni-server) all run an HTTP endpoint against MLX. **What nobody ships is the SDK shape**: a Swift package your app links directly, with an `AsyncThrowingStream` API instead of an HTTP client.

| | Server-first projects | SwiftInfer |
|---|---|---|
| Form | separate process + HTTP | SPM package, in-process |
| Latency overhead | localhost HTTP + JSON per token | zero hop |
| Embedding in your app | awkward (spawn + poll) | native `async/await` |
| Still want an endpoint? | that's the product | `swiftinfer serve` — same binary |

**Honest scope:** SwiftInfer does not add its own inference kernels. Model loading, chat templating and generation come from Apple's [`mlx-swift-examples`](https://github.com/ml-explore/mlx-swift-examples) (version-locked at 2.25.9). SwiftInfer is the productization layer: a stable SDK API, model lifecycle (`pull/ls/rm`), memory guarding, the OpenAI server binary, and CI.

## Quick Start

```bash
# 1. Try the API surface in one minute - zero dependencies, no model download
git clone https://github.com/xxd-ryh/swiftinfer && cd swiftinfer
swift run swiftinfer serve --engine mock

# 2. Real inference on your Mac (Metal, unified memory)
swift run swiftinfer pull qwen3:1.7b
swift run swiftinfer serve --model qwen3:1.7b

# 3. Or embed it (SPM)
# .package(url: "https://github.com/xxd-ryh/swiftinfer.git", from: "0.1.0")
```

Use it from any OpenAI SDK:

```python
from openai import OpenAI
client = OpenAI(base_url="http://127.0.0.1:8080/v1", api_key="local")
stream = client.chat.completions.create(
    model="qwen3:1.7b",
    messages=[{"role": "user", "content": "Hello!"}],
    stream=True,
)
```

## What's in the box

| Piece | What it does |
|---|---|
| `SwiftInfer` (library) | `ChatEngine` protocol + `MLXEngine` (MLX/Metal) + `MockEngine` (zero-dep demo/testing) |
| `ModelStore` | `pull` (HF download + progress) / `ls` / `rm`, one cache root, explicit "won't fit" errors with a suggested smaller model |
| `SwiftInferHTTP` | minimal HTTP/1.1 on Network.framework — `/v1/models`, `/v1/chat/completions` (SSE + JSON), `/health` |
| `swiftinfer` (binary) | `serve` / `pull` / `ls` / `rm` / `bench` |

## Benchmarks

⚠️ **No self-reported numbers.** The PRD rule we keep: benchmarks are only claims if third parties can reproduce them, and none have been run yet on our side.

`swiftinfer bench` prints TTFT and tokens/s per run. To contribute a number:

```bash
swiftinfer bench --model qwen3:1.7b --runs 3 --max-tokens 128
# then PR your machine + macOS version into docs/BENCHMARKS.md
```

## Requirements

- macOS 14+, **Apple Silicon only** (MLX targets Metal; Intel Macs are out of scope — see [docs/INSTALL.md](docs/INSTALL.md))
- Swift 5.9+ toolchain (`xcode-select --install` covers it)
- RAM ≥ 2× the model's 4-bit size (a 1.7B 4-bit model needs ~4 GB)

## Documentation

- [docs/INSTALL.md](docs/INSTALL.md) — decision-tree install (SPM, source, binary release)
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — SDK/server split, version-lock policy, upstream tracking
- [docs/BENCHMARKS.md](docs/BENCHMARKS.md) — methodology + community numbers

## Contributing

Issues and PRs welcome — especially benchmark numbers from every M-chip. Please keep PRs to the productization layer; inference-kernel work belongs upstream in [mlx-swift](https://github.com/ml-explore/mlx-swift).

## Star this repo if...

...you wanted Ollama-in-your-Swift-app and got a Python sidecar instead. ⭐️

## License

[MIT](LICENSE)
