---
description: Read-only code-review agent for finder, verifier and refuter fan-outs. Cannot modify the working tree - enforced by tool denial, not instruction. Resumable by task_id.
mode: subagent
tools:
  write: false
  edit: false
  patch: false
permission:
  bash:
    "git add*": deny
    "git commit*": deny
    "git push*": deny
    "git checkout*": deny
    "git reset*": deny
    "git stash*": deny
    "*": allow
---

