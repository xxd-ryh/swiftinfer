# Architecture

```
┌────────────────────────────────────────────────────────────┐
│ Your app (Swift)                 Any OpenAI SDK (any lang) │
│      │                                     │               │
│  import SwiftInfer                  base_url swap          │
│      │                                     │               │
│  ┌───▼────────────────────────────────────▼─────────────┐  │
│  │ ChatEngine protocol                                  │  │
│  │   ├── MLXEngine    - MLX on Metal, unified memory    │  │
│  │   └── MockEngine   - deterministic, zero-dep         │  │
│  │        (tests, CI, 1-minute demo)                    │  │
│  └───┬────────────────────────────────────▲─────────────┘  │
│      │ in-process, no hop                 │                │
│  ┌───▼───────────────┐          ┌────────┴──────────────┐  │
│  │ ModelStore        │          │ SwiftInferHTTP        │  │
│  │ pull/ls/rm        │          │ HTTP/1.1 on           │  │
│  │ memory guard      │          │ Network.framework     │  │
│  │ alias registry    │          │ OpenAI SSE contract   │  │
│  └───┬───────────────┘          └───────────────────────┘  │
└──────┼─────────────────────────────────────────────────────┘
       │ version-locked dependency
┌──────▼─────────────────────────────────────────────────────┐
│ ml-explore/mlx-swift-examples @ 2.25.9                     │
│   MLXLLM / MLXLMCommon  →  ml-explore/mlx-swift → Metal    │
└────────────────────────────────────────────────────────────┘
```

## Design rules

1. **SDK first, server second.** `ChatEngine` is the stable API; the HTTP server is one consumer of it. Embedding apps never link `SwiftInferHTTP`.
2. **No own inference kernels.** Loading, templating and generation come from `mlx-swift-examples`. We productize; Apple+community build the fast core. Our MLX-touching code is confined to `MLXEngine.swift` + `ModelStore.swift` so upstream bumps stay cheap.
3. **Version lock + CI watch.** MLX renames APIs between releases (LLMRegistry changes between 2.25.x and 2.29.x). We pin `exact: 2.25.9`; a scheduled CI job tries the next release against our engine file before we upgrade.
4. **Explicit failure.** Memory guard refuses a model that cannot fit (2× rule on 4-bit estimates) and names a smaller alternative — never a Metal-side crash.
5. **Mock parity.** `MockEngine` implements `ChatEngine` identically, so the whole HTTP contract is tested in CI without downloading weights. What CI proves about the mock's wire shape is exactly what MLX serves in production.

## HTTP scope (deliberate)

`SwiftInferHTTP` speaks HTTP/1.1 with `Connection: close` and Content-Length bodies, plus EOF-delimited SSE for streams. No chunked encoding, no keep-alive, no TLS. This is a localhost inference endpoint, not a reverse proxy. Small parser = tested surface = no server bugs we can't see.

## Files that touch upstream APIs

| File | Upstream symbols used |
|---|---|
| `MLXEngine.swift` | `LLMModelFactory.loadContainer`, `ModelContainer.perform`, `UserInput(chat:)`, `Chat.Message`, `GenerateParameters`, `MLXLMCommon.generate`, `Generation(.chunk/.info)` |
| `ModelStore.swift` | `HubApi(downloadBase:)`, `MLXLMCommon.downloadModel`, `ModelConfiguration(id:)` |
