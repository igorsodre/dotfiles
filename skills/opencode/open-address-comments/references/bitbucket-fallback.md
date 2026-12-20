# Bitbucket transport fallback: MCP → curl → ask the user

Shared by the skills that talk to Bitbucket (`open-review-pr`, `open-address-comments`). This is about
**transport only** — which pipe carries the request. It never changes a skill's decision logic, and it
never changes what needs the user's approval.

## The ladder

**1. Try the Bitbucket MCP** (`bb_get` / `bb_post`) exactly as the skill describes. It stays the default:
it returns compact TOON and filters server-side with `jq`/JMESPath, so responses are much cheaper on
large comment threads.

**2. On a transport failure, switch to `~/.config/opencode/skills/open-address-comments/bin/bb-api.sh` and stay switched for the rest of the
run.** Don't re-try the MCP on every subsequent call — once this transport breaks it has stayed broken
(a `/mcp` reconnect did not fix it), so re-trying just burns turns.

A **transport failure** is: `Network error … fetch failed`, HTTP 5xx from the MCP itself, or the tool
being unavailable. A legitimate **4xx is NOT a transport failure** — a 404 on a PR that doesn't exist, or
a 401/403, is a real answer. Report it and stop; falling back would just get the same 4xx from curl.

**3. If the script also fails, STOP and ask the user to run it manually.** Give them one
copy-pasteable command that writes to `/tmp` and echoes a line count, then `Read` that file — this is the
handoff that has actually worked:

```bash
~/.config/opencode/skills/open-address-comments/bin/bb-api.sh get /repositories/{ws}/{repo}/pullrequests/{id}/comments \
  > /tmp/pr{id}-comments.json && echo "wrote $(wc -l < /tmp/pr{id}-comments.json) lines"
```

Never silently skip a step you couldn't complete, and never fabricate data you couldn't fetch.

**4. Say which layer served the data** — one short line (e.g. "MCP was down; used the curl fallback").
The user needs to know whether their MCP is broken.

## Using the script

`bb-api.sh <cmd> <path>` where `<path>` is everything after `/2.0`.

| command | use for |
|---|---|
| `get <path>` | any JSON read. **Auto-paginates** `next` and aggregates into `{"values":[…]}`; a single object (PR metadata, `/user`) passes through unchanged |
| `get-raw <path>` | `/diff` — follows the 302 redirect, emits the raw diff |
| `post <path>` | writes; JSON body on **stdin** |
| `whoami` | shorthand for `get /user` |

Exit codes: `0` ok · `1` request failed (HTTP ≥400, response body on stderr) · `2` missing credentials or
bad usage. So `exit 2` means "fix the env/config", `exit 1` means "the request itself was refused".

Examples — note the MCP's `jq` parameter has no script equivalent, so pipe to the real `jq`:

```bash
# PR metadata
~/.config/opencode/skills/open-address-comments/bin/bb-api.sh get /repositories/{ws}/{repo}/pullrequests/{id} \
  | jq '{title, state, source_branch: .source.branch.name, source_commit: .source.commit.hash}'

# every comment (all pages)
~/.config/opencode/skills/open-address-comments/bin/bb-api.sh get /repositories/{ws}/{repo}/pullrequests/{id}/comments \
  | jq '[.values[] | {id, parent: .parent.id, deleted, resolution, inline, raw: .content.raw, user: .user.uuid}]'

# a threaded reply
printf '%s' '{"content":{"raw":"..."},"parent":{"id":123}}' \
  | ~/.config/opencode/skills/open-address-comments/bin/bb-api.sh post /repositories/{ws}/{repo}/pullrequests/{id}/comments
```

Auth comes from `ATLASSIAN_API_TOKEN` + `BITBUCKET_EMAIL` (falling back to the currently-exported
`BITBUTCKET_EMAIL`), both already exported from `~/.profile`. The script passes credentials to curl on
stdin, so the token never appears in `ps`. Never echo the token, and never paste it into a message.

## Writes need no extra gate

The skills already require the user to pick which comments get posted. The fallback changes the pipe, not
the consent — don't add a second confirmation, and don't treat a transport switch as permission to post
anything the user didn't select.

## Known root cause: Netskope TLS interception breaks Node-based MCPs

If the Bitbucket MCP fails with `fetch failed`, this is the first thing to check — it is not credentials
and not the network. Netskope (the corporate client) **TLS-intercepts `bitbucket.org`**: the chain for
`api.bitbucket.org` is `CN=*.bitbucket.org` issued by `ca.mediamonks.goskope.com` → root `O=Netskope
Inc.`. The Bitbucket MCP is `npx @aashari/mcp-server-atlassian-bitbucket`, i.e. **Node**, which uses its
own bundled CA roots and never reads the macOS keychain — so it rejects that chain with
`SELF_SIGNED_CERT_IN_CHAIN`, surfaced by undici as `fetch failed`. Confirmed by reproduction:
`env -u NODE_EXTRA_CA_CERTS node -e "fetch('https://api.bitbucket.org/2.0/user')"` fails every time,
while the same call with the var set succeeds.

Two corollaries worth remembering:
- **`bb-api.sh` is immune** — curl uses the macOS keychain, which *does* hold the Netskope CA. That is
  why the fallback keeps working when the MCP does not, and why it is genuinely independent.
- **`api.atlassian.com` is not intercepted** (real Amazon issuer), which is why the Atlassian MCP keeps
  working during a Bitbucket MCP outage. A mixed failure pattern like that points at per-host decryption
  policy, not at a broken machine.

The fix is `NODE_EXTRA_CA_CERTS=/Library/Application Support/Netskope/STAgent/data/nscacert.pem`, set in
the `mcp` server `environment` block in `~/.config/opencode/opencode.jsonc` (world-readable file, no sudo;
the root CA alone suffices). OpenCode hot-reloads config and child processes inherit it — but an
**already-running MCP server keeps its old environment**, so reconnect it via `/mcp` (or restart OpenCode)
for the fix to reach it.
Never disable or tamper with Netskope to work around this; the CA trust fix is the correct route, and the
cleaner org-level fix is asking IT for a TLS decrypt bypass for `api.bitbucket.org`.

## Jira / Confluence have no fallback

Verified: the current `ATLASSIAN_API_TOKEN` is Bitbucket-scoped only. Jira via the site URL returns 401,
and via `api.atlassian.com/ex/jira/{cloudId}` returns `401 "Unauthorized; scope does not match"`;
Confluence behaves the same. So when `getJiraIssue` fails there is nothing to fall back to — follow the
skill's existing graceful degradation (use the PR description / branch signals and note that Jira was
unavailable). Adding a Jira-scoped or classic token later would let a `jira-api.sh` slot in beside this
without changing the ladder. Site for reference: `mediamonks.atlassian.net`, cloudId
`2ae04dab-3d23-419c-b39d-71a96bfc258c`.
