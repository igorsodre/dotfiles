#!/usr/bin/env python3
"""Points the Ubuntu archive entries in the apt sources at the fastest up-to-date mirror nearby.

Usage: apt-mirror.py [--country XX] [--dry-run] | --restore
"""
import argparse
import concurrent.futures
import email.utils
import glob
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request

SOURCES = ["/etc/apt/sources.list", *sorted(glob.glob("/etc/apt/sources.list.d/*.list")),
           *sorted(glob.glob("/etc/apt/sources.list.d/*.sources"))]
BACKUP_ROOT = "/var/backups/dotfiles-apt-mirror"
CHOSEN_FILE = f"{BACKUP_ROOT}/chosen"
# Matches archive.ubuntu.com, its country aliases and copies such as TUXEDO's .../mirror/archive.ubuntu.com/ubuntu.
# A host with a port is a local cache such as apt-cacher-ng, which stays.
ARCHIVE_URI = re.compile(r"^https?://([^/:]+/)*([a-z]{2}\.)?archive\.ubuntu\.com/ubuntu/?$")
MAX_LAG_SECONDS = 2 * 24 * 3600
# The mirror list comes over plain http, so a line is used only when it is a plain URL.
MIRROR_URL = re.compile(r"^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~+-]+)*/?$")


def fail(message):
    print(f"apt-mirror: {message}", file=sys.stderr)
    sys.exit(1)


def os_release():
    values = {}
    with open("/etc/os-release") as f:
        for line in f:
            key, _, value = line.strip().partition("=")
            values[key] = value.strip('"')
    return values


def zone_name():
    """The configured zone name, such as America/Sao_Paulo."""
    # One link level only: tzdata links some zones to a neighbour's zone, such as Europe/Bratislava to Europe/Prague.
    try:
        target = os.readlink("/etc/localtime")
        if "/zoneinfo/" in target:
            return target.split("/zoneinfo/", 1)[1]
    except OSError:
        pass
    try:
        with open("/etc/timezone") as f:
            return f.read().strip() or None
    except OSError:
        return None


def country_from_timezone():
    zone = zone_name()
    countries, links = {}, {}
    try:
        with open("/usr/share/zoneinfo/zone.tab") as f:
            for line in f:
                fields = line.split("\t")
                if len(fields) >= 3 and not line.startswith("#"):
                    countries[fields[2].strip()] = fields[0]
    except OSError:
        return None
    try:
        with open("/usr/share/zoneinfo/tzdata.zi") as f:
            for line in f:
                fields = line.split()
                if len(fields) == 3 and fields[0] == "L":
                    links[fields[2]] = fields[1]
    except OSError:
        pass
    # Old names such as Asia/Calcutta are links to a zone that zone.tab lists.
    for _ in range(3):
        if zone in countries:
            return countries[zone]
        zone = links.get(zone)
    return None


def fetch(url, timeout=15):
    with urllib.request.urlopen(url, timeout=timeout) as response:
        return response.read().decode()


def updates_date(mirror, codename):
    """Date of the mirror's <codename>-updates index, or None when it does not answer."""
    try:
        text = fetch(f"{mirror}dists/{codename}-updates/InRelease", timeout=10)
        match = re.search(r"^Date: (.+)$", text, re.M)
        return email.utils.parsedate_to_datetime(match.group(1)).timestamp() if match else None
    except Exception:
        return None


def with_slash(uri):
    return uri if uri.endswith("/") else uri + "/"


def entry_uris(path):
    """Yields (line number, URI) for every URI in an enabled entry of a .list or .sources file."""
    with open(path) as f:
        lines = f.read().split("\n")
    if path.endswith(".list"):
        for number, line in enumerate(lines):
            words = re.sub(r"\[[^]]*\]", "", line.split("#", 1)[0]).split()
            if len(words) >= 3 and words[0] in ("deb", "deb-src"):
                yield number, words[1]
        return
    stanza, enabled = [], True
    for number, line in enumerate([*lines, ""]):
        if line.strip() == "":
            if enabled:
                yield from stanza
            stanza, enabled = [], True
            continue
        key, _, value = line.partition(":")
        # The same values as apt_file_enables in setup/steps/linux.sh.
        if key.lower() == "enabled" and value.strip().lower() in ("no", "false", "off", "without", "disable", "0"):
            enabled = False
        if key.lower() == "uris":
            stanza += [(number, uri) for uri in value.split()]


def archive_entries(known):
    """Maps each source file to the archive URIs it uses."""
    found = {}
    for path in SOURCES:
        if not os.path.isfile(path):
            continue
        for _, uri in entry_uris(path):
            if ARCHIVE_URI.match(uri) or with_slash(uri) in known:
                found.setdefault(path, set()).add(uri)
    return found


def first_byte_time(url, timeout=4):
    """Seconds until the mirror starts answering, or None."""
    try:
        start = time.monotonic()
        with urllib.request.urlopen(url, timeout=timeout):
            return time.monotonic() - start
    except Exception:
        return None


def speed_test(url, seconds=1.0, timeout=4):
    """Bytes per second over about one second of download, or 0 when the mirror fails or is slow to answer."""
    try:
        with urllib.request.urlopen(url, timeout=timeout) as response:
            first = time.monotonic()
            loaded = 0
            while time.monotonic() - first < seconds:
                chunk = response.read1(16384)
                if not chunk:
                    break
                loaded += len(chunk)
        elapsed = time.monotonic() - first
        return loaded / elapsed if loaded >= 70000 and elapsed > 0 else 0
    except Exception:
        return 0


def rank_builtin(candidates, path, shortlist=10, retest=5):
    """A simpler version of the rate-mirrors method: keep the quickest to answer, test each alone, test the best again."""
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        answer = dict(zip(candidates, pool.map(lambda uri: first_byte_time(uri + path), candidates)))
    quick = sorted((uri for uri in candidates if answer[uri] is not None), key=answer.get)[:shortlist]
    speeds = {uri: speed_test(uri + path) for uri in quick}
    top = [uri for uri in sorted(speeds, key=speeds.get, reverse=True) if speeds[uri] > 0][:retest]
    for uri in top:
        speeds[uri] = max(speeds[uri], speed_test(uri + path))
    for uri in sorted(top, key=speeds.get, reverse=True):
        print(f"  {speeds[uri] / 1e6:6.1f} MB/s  {uri}")
    return sorted(top, key=speeds.get, reverse=True)


def rank(candidates, codename, arch, protocols):
    """Mirrors from fastest to slowest; an empty list when none answers."""
    path = f"dists/{codename}/Contents-{arch}.gz"
    candidates = [uri for uri in candidates if uri.split(":", 1)[0] in protocols]
    if not candidates:
        return []
    if shutil.which("rate-mirrors"):
        result = subprocess.run(
            ["rate-mirrors", "--allow-root", *(f"--protocol={p}" for p in protocols), "stdin", "--path-to-test", path],
            input="\n".join(candidates) + "\n", capture_output=True, text=True)
        ranked = [with_slash(line.strip()) for line in result.stdout.splitlines()
                  if line.strip() and not line.startswith("#")]
        # rate-mirrors lowercases the host and drops a default port, so its lines are matched back to the candidates.
        by_key = {mirror_key(uri): uri for uri in candidates}
        ranked = [by_key[mirror_key(uri)] for uri in ranked if mirror_key(uri) in by_key]
        if result.returncode == 0 and ranked:
            return ranked
        print("rate-mirrors failed, so the built-in test is used", file=sys.stderr)
    return rank_builtin(candidates, path)


def mirror_key(uri):
    parts = urllib.parse.urlsplit(with_slash(uri))
    default = {"http": 80, "https": 443}.get(parts.scheme.lower())
    try:
        port = "" if parts.port in (None, default) else f":{parts.port}"
    except ValueError:
        return uri
    return f"{parts.scheme.lower()}://{(parts.hostname or '').lower()}{port}{parts.path}"


def freshest(ranked, current, reference, codename):
    """The first ranked mirror no more than MAX_LAG_SECONDS behind; mirrors near the top differ by noise, so the current one goes first while it ranks in the top three."""
    keep = [uri for uri in ranked[:3] if uri in current]
    for mirror in keep + [uri for uri in ranked if uri not in keep]:
        date = updates_date(mirror, codename)
        if date is not None and reference - date <= MAX_LAG_SECONDS:
            return mirror
        print(f"skipped {mirror}: {'no answer' if date is None else f'{(reference - date) / 86400:.0f} days behind'}")
    return None


def replace_uris(path, old_uris, new_uri):
    with open(path) as f:
        lines = f.read().split("\n")
    for number, uri in entry_uris(path):
        if uri in old_uris and with_slash(uri) != with_slash(new_uri):
            lines[number] = re.sub(rf"(?<=[\s:]){re.escape(uri)}(?=\s|$)", lambda _: new_uri.rstrip("/"), lines[number])
    return "\n".join(lines)


def sudo(*command, **kwargs):
    prefix = [] if os.geteuid() == 0 else ["sudo"]
    return subprocess.run([*prefix, *command], **kwargs)


def apt_update(mirror=None):
    """Runs apt-get update; with a mirror, true only when apt reached that mirror and no download from it failed."""
    # The checks below read apt's English messages.
    result = sudo("env", "LC_ALL=C", "apt-get", "update", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(result.stdout, end="")
    if mirror is None:
        return result.returncode == 0
    base = re.compile(rf"\s{re.escape(mirror.rstrip('/'))}[\s/]")
    lines = [line for line in result.stdout.splitlines() if base.search(line)]
    reached = any(re.match(r"^(Hit|Get):", line) for line in lines)
    failed = any(re.match(r"^(Err:|E:|W: Failed to fetch)", line) for line in lines)
    return reached and not failed


def restore(backup=None):
    """Puts back the given backup, or by default each file as it was before this script first changed it."""
    backups = [backup] if backup else sorted(glob.glob(f"{BACKUP_ROOT}/*/"))
    if not backups:
        fail(f"no backup in {BACKUP_ROOT}")
    restored = set()
    for folder in backups:
        for saved in sorted(glob.glob(f"{folder}/**/*", recursive=True)):
            target = "/" + os.path.relpath(saved, folder)
            if os.path.isfile(saved) and target not in restored:
                sudo("install", "-m", "644", saved, target, check=True)
                restored.add(target)
                print(f"restored {target}")
    # The files are back, so these copies are no longer needed; the next run starts from the files as they are.
    sudo("rm", "-rf", *backups, *([] if backup else [CHOSEN_FILE]))
    return apt_update()


def chosen_before():
    try:
        with open(CHOSEN_FILE) as f:
            return {with_slash(line.strip()) for line in f if line.strip()}
    except OSError:
        return set()


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--country", help="two-letter country code; the default comes from the time zone")
    parser.add_argument("--dry-run", action="store_true", help="rank and print the change, but write nothing")
    parser.add_argument("--restore", action="store_true", help="put back each file as it was before the first run")
    args = parser.parse_args()

    if args.restore:
        sys.exit(0 if restore() else 1)

    release = os_release()
    if "ubuntu" not in [release.get("ID"), *release.get("ID_LIKE", "").split()]:
        fail("this is for Ubuntu and distros based on it")
    codename = release.get("UBUNTU_CODENAME") or release.get("VERSION_CODENAME")
    arch = subprocess.run(["dpkg", "--print-architecture"], capture_output=True, text=True).stdout.strip()
    if arch not in ("amd64", "i386"):
        fail(f"{arch} uses ports.ubuntu.com, which this does not rank")

    country = (args.country or country_from_timezone() or "").upper()
    if not re.fullmatch(r"[A-Z]{2}", country):
        fail("cannot tell the country from the time zone; pass --country XX")
    try:
        listed = fetch(f"http://mirrors.ubuntu.com/{country}.txt")
    except Exception as error:
        fail(f"cannot get the Ubuntu mirror list for {country}: {error}")
    mirrors = []
    for line in filter(None, map(str.strip, listed.splitlines())):
        if MIRROR_URL.match(line):
            mirrors.append(with_slash(line))
        else:
            print(f"skipped a mirror list line that is not a plain URL: {line!r}", file=sys.stderr)
    entries = archive_entries(set(mirrors) | chosen_before())
    if not entries:
        fail("no apt source uses archive.ubuntu.com or a mirror from the Ubuntu list (Pop!_OS's apt.pop-os.org is already a CDN)")
    current = sorted({with_slash(uri) for uris in entries.values() for uri in uris})
    candidates = list(dict.fromkeys([*mirrors, *current, "https://archive.ubuntu.com/ubuntu/",
                                     "http://archive.ubuntu.com/ubuntu/"]))
    print(f"testing up to {len(candidates)} mirrors for {country} ({codename}, {arch}); this can take a few minutes")

    # Python without ca-certificates cannot use https, while apt over http still works.
    reference = (updates_date("https://archive.ubuntu.com/ubuntu/", codename)
                 or updates_date("http://archive.ubuntu.com/ubuntu/", codename))
    if reference is None:
        fail("archive.ubuntu.com did not answer, so mirror freshness cannot be checked")
    # An https entry stays https, unless no https mirror is fast and up to date.
    chosen = None
    if all(uri.startswith("https://") for uri in current):
        chosen = freshest(rank(candidates, codename, arch, ["https"]), current, reference, codename)
        if chosen is None:
            print("no https mirror is fast and up to date, so http mirrors are tested too", file=sys.stderr)
    if chosen is None:
        ranked = rank(candidates, codename, arch, ["https", "http"])
        if not ranked:
            fail("no mirror answered the speed test")
        chosen = freshest(ranked, current, reference, codename)
    if chosen is None:
        fail("no mirror is fast and up to date")

    changes = {}
    for path, uris in entries.items():
        text = replace_uris(path, uris, chosen)
        with open(path) as f:
            if text != f.read():
                changes[path] = text
    if not changes:
        print(f"ok: the archive already uses {chosen}")
        return
    for path in changes:
        print(f"{path}: {', '.join(sorted(entries[path]))} -> {chosen.rstrip('/')}")
    if args.dry_run:
        return

    backup = f"{BACKUP_ROOT}/{time.strftime('%Y%m%d-%H%M%S')}"
    try:
        for path in changes:
            sudo("install", "-D", "-m", "644", path, f"{backup}{path}", check=True)
        for path, text in changes.items():
            sudo("tee", f"{path}.dotfiles-new", input=text, text=True, stdout=subprocess.DEVNULL, check=True)
            sudo("chmod", "644", f"{path}.dotfiles-new", check=True)
            sudo("mv", f"{path}.dotfiles-new", path, check=True)
        if not apt_update(chosen):
            raise RuntimeError(f"apt-get update did not reach {chosen} (or apt was busy)")
        sudo("tee", "-a", CHOSEN_FILE, input=chosen + "\n", text=True, stdout=subprocess.DEVNULL, check=True)
    except (subprocess.CalledProcessError, RuntimeError, KeyboardInterrupt) as error:
        print(f"{str(error) or 'stopped'}; putting back the old files", file=sys.stderr)
        try:
            sudo("rm", "-f", *(f"{path}.dotfiles-new" for path in changes))
            if os.path.isdir(backup):
                restore(backup)
        except (subprocess.CalledProcessError, KeyboardInterrupt):
            if os.path.isdir(backup):
                fail(f"putting back the old files did not finish; they are in {backup}, and update-mirrors --restore puts them back")
            fail("stopped while running apt-get update after putting back the old files")
        sys.exit(1)
    print("done; update-mirrors --restore puts back the files from before the first run")


if __name__ == "__main__":
    main()
