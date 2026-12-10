# bench/

Reproducible performance harness.

```bash
swiftinfer bench --model qwen3:1.7b --runs 5 --max-tokens 128
```

Output: per-run TTFT (s) and tokens/s, sourced from the MLX completion info
(the same counters the engine surfaces to the OpenAI usage field).

Submit numbers via PR to `docs/BENCHMARKS.md` with machine + macOS version.
Rules live there. No screenshots, no unscoped claims.
