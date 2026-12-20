---
description: Read-only search agent for locating code. Returns conclusions and excerpts, not file dumps. Runs on a small fast model; override for broad sweeps. Resumable by task_id.
mode: subagent
model: anthropic/claude-haiku-4-5
tools:
  write: false
  edit: false
  patch: false
---

