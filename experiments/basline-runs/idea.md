# Baseline runs

This is the canonical control condition for the Todo coding-agent experiments.

Every run uses, without modification:

- `basline-task/baseline-template/AGENTS.md`;
- `basline-task/experiment/task.txt`;
- `ollama/qwen3.5:9b` by default;
- a fresh workspace restored from `basline-task/baseline-template`.

Reports are written outside the container mount to `results/runXX`. Each run
stores snapshots and hashes of the exact prompt and `AGENTS.md`, the OpenCode
trace, tool calls, model events, final response, diff, metadata, and provider-
emitted reasoning captured by the transparent Ollama proxy.

The wrapper refuses to start if the configured prompt or `AGENTS.md` differs
from the canonical baseline files.
