# Cleanup

Runs as **Step 9**, only when the user signals they're finished — e.g. "done
reviewing", "cleanup", "you can remove the clone", "finished with this PR".

Keep the clone in place until then, so follow-up questions can reference the code.

## Procedure

```bash
rm -rf /tmp/review-{repo}-pr{id}
```

- Only remove the specific `review-{repo}-pr{id}` directory this run created. Never
  `rm -rf /tmp` or anything broader.
- Also remove the scratchpad diff file `pr-{id}.diff` if it was written to a location
  worth cleaning.
- Confirm removal to the user (e.g. `Removed /tmp/review-monks-ui-pr149.`). If the
  directory was already gone, just say so.
