# Contributing

Small rules that keep this project honest:

1. **Tests first for wire changes.** Any change to the OpenAI contract or HTTP
   parser must come with a case in `Tests/SwiftInferHTTPTests`. CI runs the full
   suite on real Apple Silicon (macos-14) — green required.
2. **No unverified numbers.** Benchmarks go to `docs/BENCHMARKS.md` with machine
   details and a reproduction command. Self-run screenshots don't count.
3. **Upstream discipline.** Don't widen the MLX API surface: engine + store are
   the only files allowed to `import MLX*`. MLX is version-locked; upgrades are
   a deliberate PR, not a dep bot.
4. **Explicit failures.** When something can't work (no GPU, no memory, no model),
   error messages must say what to do next. Silent crashes are bugs.

## Dev loop

```bash
swift build && swift test
swift run swiftinfer serve --engine mock   # end-to-end in 1 minute
```

CI also runs the mock server and curls every endpoint — same thing your machine does.
