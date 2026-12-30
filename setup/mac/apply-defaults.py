#!/usr/bin/env python3
"""Writes the settings in <domain>.plist files with `defaults`, only where they differ.

Usage: apply-defaults.py [--dry-run] <domain>.plist...
The settings from before the first change go to ~/.local/state/dotfiles/<domain>.backup-<time>.plist.
Exit status: 0 nothing to change, 10 changed (or would change with --dry-run),
11 when some settings changed and others could not be written, 1 any other error.
"""
import os
import plistlib
import subprocess
import sys
import time

MERGED_DICTS = {("com.apple.symbolichotkeys", "AppleSymbolicHotKeys")}
EXTENDED_LISTS = {("com.apple.HIToolbox", "AppleEnabledInputSources")}
CHANGED = 10
PARTLY_CHANGED = 11


def read_domain(domain):
    result = subprocess.run(["defaults", "export", domain, "-"], stdout=subprocess.PIPE, check=True)
    return plistlib.loads(result.stdout)


def target_value(domain, key, wanted, current):
    if (domain, key) in MERGED_DICTS:
        return {**(current or {}), **wanted}
    if (domain, key) in EXTENDED_LISTS:
        present = current or []
        return present + [item for item in wanted if item not in present]
    return wanted


def xml_fragment(value):
    text = plistlib.dumps(value).decode()
    return text[text.index('<plist version="1.0">') + len('<plist version="1.0">'):text.rindex("</plist>")].strip()


def back_up(domain, settings):
    state = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
    path = os.path.join(state, "dotfiles", f"{domain}.backup-{time.strftime('%Y%m%d-%H%M%S')}.plist")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as handle:
        plistlib.dump(settings, handle)
    print(f"  old settings of {domain} saved in {path}")


def apply_file(path, dry_run):
    domain = os.path.basename(path)[:-len(".plist")]
    with open(path, "rb") as handle:
        wanted = plistlib.load(handle)
    current = read_domain(domain)
    changed = failed = backed_up = False
    for key, value in wanted.items():
        target = target_value(domain, key, value, current.get(key))
        if key in current and current[key] == target:
            continue
        print(f"  {'[dry-run]' if dry_run else '+'} defaults write {domain} {key}")
        if not dry_run:
            if current and not backed_up:
                back_up(domain, current)
                backed_up = True
            if subprocess.run(["defaults", "write", domain, key, xml_fragment(target)]).returncode != 0:
                print(f"  ! could not write {domain} {key}", file=sys.stderr)
                failed = True
                continue
        changed = True
    if not changed and not failed:
        print(f"  ok: {domain}")
    return changed, failed


def main(arguments):
    dry_run = "--dry-run" in arguments
    paths = [argument for argument in arguments if argument != "--dry-run"]
    if not paths:
        print(__doc__, file=sys.stderr)
        return 1
    try:
        results = [apply_file(path, dry_run) for path in paths]
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        print(f"  ! {error}", file=sys.stderr)
        return 1
    changed = any(result[0] for result in results)
    if any(result[1] for result in results):
        return PARTLY_CHANGED if changed else 1
    return CHANGED if changed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
