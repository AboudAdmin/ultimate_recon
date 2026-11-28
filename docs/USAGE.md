# Ultimate Recon: usage reference

The [README](../README.md) is the overview. This page is the complete reference for every option, file and setting.

- [Command-line options](#command-line-options)
- [Scope file](#scope-file)
- [Configuration](#configuration)
- [Continuous monitoring](#continuous-monitoring)
- [Workspace layout](#workspace-layout)
- [Scoring](#scoring)
- [Tools and fallbacks](#tools-and-fallbacks)
- [Troubleshooting](#troubleshooting)
- [Repository layout](#repository-layout)

## Command-line options

From `./recon.sh --help`:

| Option | Description |
|---|---|
| `-d, --domain DOMAIN` | Root domain (optional if the scope file has a `*.root` line) |
| `-s, --scope FILE` | Scope file; required for every profile except `passive` |
| `-o, --output DIR` | Workspace directory (default `recon_<domain>`) |
| `-p, --profile NAME` | `passive`, `standard` (default) or `deep` |
| `--nuclei` | Targeted nuclei (`-as`, cluster representatives only) |
| `--asn` | ASN / IP-range expansion (in-scope CIDRs only) |
| `--buckets` | Name-guessed S3 / GCS bucket checks |
| `--params` | Hidden-parameter discovery on top-scored endpoints |
| `--llm-summary` | Write `SUMMARY.md` with an LLM |
| `--only LIST` · `--skip LIST` | Run only, or skip, these stages (comma-separated) |
| `--resume` | Continue an interrupted run, skipping finished stages |
| `--analyze-only` | Re-score and re-render from `raw/`, no network traffic |
| `--rate N` | Max requests per second (default 50) |
| `--threads N` | Concurrency (default 25, max 500) |
| `--header 'K: V'` | Extra header for every active tool |
| `--ua STRING` | User-Agent |
| `--top N` | Leads listed in `TRIAGE.md` (default 25) |
| `--notify` | Send new high-signal items with ProjectDiscovery notify |
| `--webhook URL` | Send them as JSON `{content, text}` to a Slack/Discord-style webhook |
| `-h, --help` · `-V, --version` | Help · version |

Stage names: `passive asn resolve permute probe ports archive crawl js feedback urlcheck params takeover buckets nuclei screens analyze llm`

## Scope file

The scope file is enforced at every stage boundary: subdomains, resolved hosts, permutations, probe input, URLs,
JavaScript pages and nuclei input.

```text
# comments start with '#'; only the first token of each line is read
*.example.com            every subdomain of example.com (not the apex itself)
example.com              the apex, listed separately
api.example.org          exactly this host
203.0.113.0/24           IPs and CIDRs, IPv4 and IPv6 (also used by --asn)
!corp.example.com        exclusion ('-corp.example.com' works too)
!*.internal.example.com  excluded subtree
```

- URLs and trailing notes are accepted, so [bbscope](https://github.com/sw33tLie/bbscope) output can be saved
  straight to `scope.txt`. Review it first, because platform scope tables are inconsistent.
- `-d` can be omitted when the file has a `*.domain` line; the first one is used.
- Without `-s`, only `-p passive` runs. It generates `*.domain` + `domain` and refuses every active stage with that
  generated scope.

## Configuration

`KEY=VALUE` lines are read from the first file found: `$RECON_CONF`, `./recon.conf` or
`~/.config/ultimate-recon/recon.conf`. The file is **parsed, never executed**, and command-line flags override it.

```ini
RATE=20
THREADS=10
HEADER=X-Bug-Bounty: yourhandle
USER_AGENT=Mozilla/5.0 (research; yourhandle)
PROFILE=standard
TOP=25
NOTIFY_MIN=40
WEBHOOK=https://discord.com/api/webhooks/...
```

| Variable | Effect |
|---|---|
| `HTTPX_BIN` | Path to ProjectDiscovery httpx when another `httpx` is first in `PATH` |
| `SUBFINDER_PROVIDER_CONFIG` | Location of subfinder's provider config, for the API-key check |
| `LLM_PROVIDER` | `ollama` (default, local) or `anthropic` |
| `LLM_MODEL` | Model name; defaults are `llama3.1` (Ollama) and `claude-opus-5-5` (Anthropic) |
| `LLM_BASE_URL` | Override the Ollama or Anthropic endpoint |
| `ANTHROPIC_API_KEY` | Required for `LLM_PROVIDER=anthropic`, which **sends `TRIAGE.md` (target hostnames, redacted secrets) to Anthropic**. The run warns before sending |
| `NO_COLOR` | Disable terminal colours (they are only used on a terminal anyway) |

## Continuous monitoring

The first run records a baseline. Later runs write only the changes to `new.md` and notify on new leads scoring at
least `NOTIFY_MIN` (default 40), and on new findings: takeover, nuclei, secret, sensitive file, parameters or bucket.

```cron
0 */6 * * * cd ~/recon && ./ultimate_recon/recon.sh -d example.com -s scope.txt --webhook https://discord.com/api/webhooks/...
```

## Workspace layout

```text
recon_example.com/
├── TRIAGE.md             start here: ranked leads, reasons, next steps, evidence
├── report.html           offline dashboard
├── new.md                changes since the previous run
├── hosts.csv             every host/service with cluster, score and reasons (formula-injection safe)
├── urls-interesting.txt  sensitive / docs / API / redirect / parameter URLs, live ones first
├── SUMMARY.md            only with --llm-summary
├── scope.txt             the scope used for this workspace
├── raw/                  untouched tool output: the evidence (may contain unredacted secrets)
├── raw.prev/             the previous run's raw/
├── state/                seen hosts, URLs and findings; runs.jsonl
└── logs/                 run.log (plain text) · tools.log (tool stderr)
```

## Scoring

A lead's score is the sum of the rules that matched, clamped to 0–100. The weights come from `lib/analyze.py`:

| Signal | Weight |
|---|:---:|
| Dangling CNAME to a known takeover provider · nuclei takeover fingerprint | **+50** |
| Nuclei finding: high / critical · lower severity | **+35** · +20 |
| New since the last run · dangling CNAME, provider unknown | +30 |
| Endpoints seen only in JavaScript | +10 – +30 |
| Admin panel exposed (Jenkins, Grafana, Kibana, GitLab, …) · API docs · sensitive file confirmed live | +25 |
| Possible secret in JavaScript (unverified) | +20 |
| Auth wall on a unique host · directory listing · default install page · non-prod name · hidden parameters | +15 |
| Redirect-like parameters | +10 |
| One of 20+ identical hosts | −20 |
| Parked / for-sale page | −30 |

## Tools and fallbacks

`install.sh` installs subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei, notify, gowitness and jsluice.
These optional tools are **not** installed by it:

| Tool | Needed for | Install |
|---|---|---|
| [gau](https://github.com/lc/gau) | alternative archived-URL source | see its README |
| [asnmap](https://github.com/projectdiscovery/asnmap) | `--asn` | needs a ProjectDiscovery Cloud key: `asnmap -auth` |
| [Arjun](https://github.com/s0md3v/Arjun) | `--params` | `pip install arjun` |
| [Ollama](https://ollama.com) | `--llm-summary` (default provider) | see its site |

What happens when a tool is missing:

| Tool | Without it |
|---|---|
| subfinder | crt.sh only |
| dnsx | Python resolver: no AAAA, no dangling-CNAME data |
| httpx (ProjectDiscovery) | web stages skipped |
| katana | no crawl |
| urlfinder / gau | bounded Wayback CDX query |
| jsluice | regex extraction |
| nuclei | DNS-only takeover check |
| alterx · gowitness · notify · asnmap · Arjun | that stage is skipped |

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `'httpx' on PATH is not ProjectDiscovery httpx` | Kali and pip ship a Python `httpx`. Put `~/go/bin` first in `PATH`, or set `HTTPX_BIN=~/go/bin/httpx` |
| `stage '…' sends traffic to the target: pass a scope file` | Active stages need `-s scope.txt`; only `-p passive` runs without one |
| Very few subdomains | Add subfinder API keys, then check *Data quality* in `TRIAGE.md` |
| `Python 3.8+ is required` on Windows | The Microsoft Store `python3` stub is not a real interpreter. Install Python, or use WSL |
| jsluice fails to install | It needs gcc (`CGO_ENABLED=1`); the regex fallback is used automatically |
| `--asn` finds nothing | asnmap needs a ProjectDiscovery Cloud key: `asnmap -auth` |
| A run was interrupted | Re-run the same command with `--resume` |
| A stage failed | The terminal and `logs/run.log` name it; tool errors are in `logs/tools.log` |

## Repository layout

```text
recon.sh          entry point: arguments, scope enforcement, stage runner, tool invocation
lib/analyze.py    parsing, filtering, clustering, scoring, diffing, report rendering (stdlib only)
lib/report.html   dashboard template
install.sh        system packages, Go and the tools
examples.sh       example commands + installed-tool check
tests/            unit tests, end-to-end smoke test, stub tools and fixtures
docs/             README images and assets
legacy/           the previous v2/v3 scripts, kept unchanged
RECON_IMPROVEMENT_ROADMAP.md · RECON_GAP_ANALYSIS.md · TASKS.md   design notes and task tracking
```
