#!/usr/bin/env python3
"""triage-apply.py — apply the triage gates deterministically.

Reads scored findings as JSON on stdin, returns the routing plus the log line. The rules
live in ~/.config/opencode/skills/open-self-review/references/review/triage.md; this owns their *application*, because doing
four interacting gates by hand fails in one direction — silently losing a real finding.

Input: a JSON array. Per finding:
  id          required, any string
  severity    Critical | Important | Minor        (default Minor)
  certainty   0-100                                (default 0)
  score       0-10 materiality                     (default 0)
  category    e.g. bug, security, spec-gap, …      (default "")
  kind        "smell" marks a smell-baseline item  (optional)

Output: {"shown":[…], "questions":[…], "roundup":[…],
         "dropped_by_certainty":[…], "dropped_by_score":[…], "log":"…"}
`shown` is ordered severity → certainty → score and carries the final 1..N numbering.

Exit codes: 0 ok | 1 bad input
"""
import json
import sys

CERTAINTY_GATE = 45          # below this it was never verified against the real code
QUESTION_CEILING = 60        # 45-59 is framed as a question, not asserted
SCORE_GATE = 4               # materiality
SEVERITY_ORDER = {"Critical": 0, "Important": 1, "Minor": 2}


def _die(msg):
    sys.stderr.write(f"triage-apply: {msg}\n")
    raise SystemExit(1)


def _get(f, key, default):
    v = f.get(key, default)
    return default if v is None else v


def main():
    try:
        findings = json.load(sys.stdin)
    except json.JSONDecodeError as e:
        _die(f"stdin is not valid JSON ({e})")
    if not isinstance(findings, list):
        _die("expected a JSON array of findings")

    shown, questions, roundup = [], [], []
    dropped_certainty, dropped_score = [], []

    for f in findings:
        if not isinstance(f, dict) or "id" not in f:
            _die(f"every finding needs an id; got {f!r}")
        fid = f["id"]
        sev = _get(f, "severity", "Minor")
        cat = _get(f, "category", "")
        cert = _get(f, "certainty", 0)
        score = _get(f, "score", 0)
        is_smell = _get(f, "kind", "") == "smell"

        # Certainty gate. Critical and security are exempt: missing a real security hole
        # costs far more than showing a doubtful one. They fall through to the question
        # path below, where their low certainty is stated rather than hidden.
        exempt = sev == "Critical" or cat == "security"
        if cert < CERTAINTY_GATE and not exempt and not is_smell:
            dropped_certainty.append(fid)
            continue

        # Materiality gate applies to everything, including smells and the exempt classes.
        if score < SCORE_GATE:
            dropped_score.append(fid)
            continue

        if is_smell:
            roundup.append(f)
        elif cert < QUESTION_CEILING:
            # Includes the exempt low-certainty Critical/security findings. A question
            # wants an answer, so it never goes in the "safe to ignore" bucket.
            questions.append(f)
        elif sev == "Minor":
            roundup.append(f)
        else:
            shown.append(f)

    # Questions are presented in the numbered list alongside statements.
    shown.extend(questions)
    shown.sort(key=lambda f: (
        SEVERITY_ORDER.get(_get(f, "severity", "Minor"), 3),
        -_get(f, "certainty", 0),
        -_get(f, "score", 0),
    ))
    for n, f in enumerate(shown, 1):
        f["number"] = n

    parts = []
    if dropped_certainty:
        parts.append(f"{len(dropped_certainty)} dropped by certainty < {CERTAINTY_GATE}")
    if dropped_score:
        parts.append(f"{len(dropped_score)} by score < {SCORE_GATE}")
    tail = f" ({', '.join(parts)})" if parts else ""
    roundup_bit = f" + {len(roundup)} in roundup" if roundup else ""
    log = (f"Triage: {len(findings)} findings → {len(shown)} shown"
           f"{roundup_bit}{tail}.")

    json.dump({
        "shown": shown,
        "questions": [f["id"] for f in questions],
        "roundup": roundup,
        "dropped_by_certainty": dropped_certainty,
        "dropped_by_score": dropped_score,
        "log": log,
    }, sys.stdout, ensure_ascii=False, indent=2)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
