# Benchmarks

**House rule (from the PRD, and we mean it): a number without a reproduction recipe is marketing, not a benchmark. Nothing on this page is a claim until a third party can run one command and get the same ballpark.**

## Methodology (fixed, do not deviate when submitting)

```bash
swiftinfer bench --model <MODEL> --runs 5 --max-tokens 128
```

- Model: 4-bit quant from `mlx-community` (aliases: `qwen3:0.6b`, `qwen3:1.7b`, `qwen3:4b`, `llama3.2:1b`)
- Prompt fixed in the binary (identical across runs/machines)
- Metric 1: **TTFT** — time to first token (prompt phase)
- Metric 2: **tokens/s** — generation phase
- Report: median of 5 runs, machine model, macOS version, power state (plugged in)
- Same script must be run for the comparison row: the honest Ollama comparison is
  `ollama run <equivalent GGUF>` + a token-rate measurement with the same prompt,
  documented in your PR.

## Community results

| Machine | macOS | Model | TTFT (s) | tok/s | Tool | Contributor |
|---|---|---|---|---|---|---|
| — | — | — | TBD | TBD | — | — |

**First 5 PRs that fill a row in this table get linked from the README.** This table
is the project's credibility engine — it stays empty rather than getting filled
with self-run screenshots.
