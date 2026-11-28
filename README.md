# Ultimate Recon

**Bug bounty reconnaissance that ranks what to test first, explains why, and reports what changed since the last run.**

![Bash 4+](https://img.shields.io/badge/bash-4%2B-4EAA25?logo=gnubash&logoColor=white)
![Python 3.8+ (stdlib only)](https://img.shields.io/badge/python-3.8%2B%20stdlib%20only-3776AB?logo=python&logoColor=white)
![Platforms](https://img.shields.io/badge/platform-Linux%20%7C%20macOS%20%7C%20WSL-lightgrey)

Ultimate Recon is an attack surface discovery pipeline for bug bounty hunters and security teams. It runs established
open-source tools for subdomain enumeration, DNS resolution, HTTP probing, crawling and JavaScript analysis. A single
analysis step (`lib/analyze.py`, Python standard library only) then removes noise, groups look-alike hosts, scores
every lead with visible reasons and compares the results with earlier runs. You read one ranked file, `TRIAGE.md`,
or open the offline `report.html` dashboard. You don't have to work through thousands of raw lines.

> [!WARNING]
> **Authorized use only.** Active stages send traffic to the target. Run them only against assets you are explicitly
> allowed to test. Read the [legal disclaimer](#legal-disclaimer) before use.

![report.html overview: KPI strip, top leads, findings by kind, HTTP status and technologies](docs/images/report-overview.png)

<sub>Screenshot of a real `report.html` rendered from the synthetic test workspace (`example.com`, generated data).</sub>

## Contents

- [Features](#features)
- [How it works](#how-it-works)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Scope file](#scope-file)
- [Profiles and stages](#profiles-and-stages)
- [Command-line options](#command-line-options)
- [Configuration](#configuration)
- [Output](#output)
- [Scoring](#scoring)
- [Continuous monitoring](#continuous-monitoring)
- [Project structure](#project-structure)
- [Testing](#testing)
- [Project status and limitations](#project-status-and-limitations)
- [Troubleshooting](#troubleshooting)
- [Contributing](#contributing)
- [Security issues](#security-issues)
- [License](#license)
- [Acknowledgments](#acknowledgments)
- [Legal disclaimer](#legal-disclaimer)

## Features

**Discovery**
- **Subdomain enumeration**: passive sources through [subfinder](https://github.com/projectdiscovery/subfinder) plus
  certificate transparency (crt.sh). Without subfinder it falls back to crt.sh only.
- **DNS resolution**: A, AAAA and CNAME records with [dnsx](https://github.com/projectdiscovery/dnsx). Without dnsx a
  built-in Python resolver is used.
- **Wildcard DNS filtering**: random-label probes per parent zone. Answers explained by a wildcard are dropped.
- **Permutations** (`deep`): [alterx](https://github.com/projectdiscovery/alterx) candidates, capped at 20,000,
  resolved and wildcard-filtered.
- **Feedback loop**: new in-scope hostnames found in URLs or JavaScript are resolved and probed once.
- **ASN / IP-range expansion** (`--asn`, opt-in): [asnmap](https://github.com/projectdiscovery/asnmap). Only IPs
  inside the CIDRs in your scope file are probed. Other ranges are listed for review and never scanned. PTR names of
  in-scope IPs join the subdomain list.

**Web and content**
- **HTTP probing and technology detection**: [httpx](https://github.com/projectdiscovery/httpx) records status,
  title, technologies, server, CDN, content length, body hash, favicon hash and redirect location.
- **Host clustering**: services with the same status, title, favicon, server and size class form one cluster. Only
  the representative is crawled and scanned. The others are listed as "similar".
- **Extra web ports** (`deep`): common alternative ports, probed on non-CDN hosts only.
- **URL discovery**: archived URLs from [urlfinder](https://github.com/projectdiscovery/urlfinder), else
  [gau](https://github.com/lc/gau), else a bounded Wayback Machine CDX query. Crawled URLs come from
  [katana](https://github.com/projectdiscovery/katana).
- **URL intelligence**: static files are dropped, numeric/UUID path segments and parameter values are collapsed and
  duplicates removed. URLs are categorised as *sensitive*, *docs*, *api*, *redirect* or *params*, and only that subset
  is checked for liveness.
- **JavaScript intelligence**: scripts loaded by in-scope pages are fetched once, deduplicated by SHA-256, with size,
  timeout and rate limits. Common libraries are skipped. Endpoints and secrets are extracted with
  [jsluice](https://github.com/BishopFox/jsluice), or a regex fallback when it is missing. Endpoints are attributed to
  the page that loaded the script, not the CDN. Secret values are redacted in every report.
- **Screenshots** (`deep`): [gowitness](https://github.com/sensepost/gowitness) on cluster representatives only.

**Checks (all labelled as candidates to confirm by hand)**
- **Subdomain takeover candidates**: dangling CNAMEs (NXDOMAIN) matched against a known-provider list. When nuclei
  is present, its takeover templates run on hosts with third-party CNAMEs.
- **Targeted nuclei scan** (`--nuclei` or `deep`): [nuclei](https://github.com/projectdiscovery/nuclei) with
  technology-based template selection (`-as`), cluster representatives only, `info` severity excluded.
- **Hidden parameters** (`--params`, opt-in): [Arjun](https://github.com/s0md3v/Arjun) on up to 20 top-scored
  endpoints.
- **Cloud buckets** (`--buckets`, opt-in): S3 and GCS names guessed from the scope roots. Requests go to AWS/Google,
  not the target. Results are reported as *ownership unverified*.

**Prioritization and reporting**
- **Explainable scoring**: every lead gets a 0–100 score built from named rules, with a next-step hint and evidence
  pointers (`raw/<file>#L<line>`). See [Scoring](#scoring).
- **Change detection**: hosts, interesting URLs and findings are remembered across runs. `new.md` lists only what is
  new, and "new" also raises a lead's score.
- **Notifications**: new high-signal items go to ProjectDiscovery [notify](https://github.com/projectdiscovery/notify)
  (`--notify`) or a Slack/Discord-style webhook (`--webhook`). Nothing is sent on the first run.
- **Offline dashboard** (`report.html`): one self-contained file with no CDN or external requests. Tabs cover
  Overview, Leads, Findings, Hosts, URLs, Changes and Run health. It has per-table search, filters, sorting and
  pagination, a detail panel for each lead, and light and dark themes.
- **LLM summary** (`--llm-summary`, opt-in): `SUMMARY.md` written from `TRIAGE.md` (secrets already redacted). It
  uses local [Ollama](https://ollama.com) by default, or the Anthropic API when you set it explicitly.

**Operational safety**
- A scope file is **required for every active profile** and is enforced at every stage boundary.
- `--rate`, `--threads`, `--header` and `--ua` are passed to every active tool.
- `--resume` continues after an interrupted run. `--analyze-only` re-scores existing data with no network traffic.
- Missing tools never stop a run. The stage is skipped or degraded, and `TRIAGE.md` says so under "Data quality".

![Lead detail panel: score breakdown, next steps, facts and findings for one host](docs/images/report-lead-detail.png)

## How it works

Bash (`recon.sh`) runs the external tools and saves their untouched output to `raw/`. Every merge, filter, score,
diff and report is done by `lib/analyze.py`, so results can be regenerated from `raw/` at any time
(`--analyze-only`).

```
passive → [asn] → resolve (+wildcard filter) → [permute] → probe → [ports] → archive → crawl → js
        → feedback → urlcheck → [params] → takeover → [buckets] → [nuclei] → [screens] → analyze → [llm]
```

Stages in brackets are added by the `deep` profile or by opt-in flags. Each finished stage is marked in `.done/`, so
`--resume` skips it, and its duration is recorded in `raw/stages.jsonl` for the report's Run tab.

## Installation

**Requirements:** Bash 4+, Python 3.8+ and curl on Linux, macOS or WSL. Python is the only hard requirement for
analysis. Every external tool is optional: if one is missing, its stage is skipped and the gap is reported.

```bash
git clone https://github.com/AboudAdmin/ultimate_recon.git
cd ultimate_recon
./install.sh            # system packages (apt/dnf/brew), Go 1.24+ if needed, and the Go tools below
./install.sh --minimal  # subfinder, dnsx and httpx only
./examples.sh           # prints example commands and which tools are installed
```

`install.sh` installs subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei, notify, gowitness and jsluice
(jsluice is built with `CGO_ENABLED=1` and needs gcc). These are **not** installed by the script; install them
yourself if you want them:

| Tool | Needed for | Without it |
|---|---|---|
| [gau](https://github.com/lc/gau) | alternative archived-URL source | urlfinder, else Wayback CDX |
| [asnmap](https://github.com/projectdiscovery/asnmap) | `--asn` (needs a ProjectDiscovery Cloud key: `asnmap -auth`) | stage skipped |
| [Arjun](https://github.com/s0md3v/Arjun) | `--params` (`pip install arjun`) | stage skipped |
| [Ollama](https://ollama.com) | `--llm-summary` with the default provider | summary fails, run continues |

What happens when each tool is missing:

| Tool | Used for | Without it |
|---|---|---|
| subfinder | passive subdomains | crt.sh only |
| dnsx | resolution, dangling-CNAME data | Python resolver (no AAAA, no takeover DNS data) |
| httpx (ProjectDiscovery) | probing, URL liveness | web stages skipped |
| katana | crawling, JS discovery | no crawl |
| urlfinder / gau | archived URLs | bounded Wayback CDX query |
| jsluice | JS endpoints and secrets | regex fallback |
| nuclei | takeover templates, `--nuclei` | DNS-only takeover check |
| alterx, gowitness, notify | permutations, screenshots, `--notify` | stage skipped |

**Post-install:** add API keys to `~/.config/subfinder/provider-config.yaml`. Passive coverage is much lower without
them, and the run warns when none are configured.

## Quick start

```bash
# 1. Write the program's scope (see "Scope file")
printf '*.example.com\nexample.com\n!corp.example.com\n' > scope.txt

# 2. Run the default (standard) profile, identifying yourself to the program
./recon.sh -d example.com -s scope.txt --header 'X-Bug-Bounty: yourhandle'

# 3. Read the results
less recon_example.com/TRIAGE.md          # ranked leads with reasons and next steps
xdg-open recon_example.com/report.html    # or open it in any browser
```

A `TRIAGE.md` entry looks like this:

```markdown
## 2. gone.example.com   score 50
- +50 dangling CNAME → oldapp.herokuapp.com (Heroku)
- Next: Confirm with `dig CNAME <host>`; check the provider's claim rules. Claim only if the program allows a PoC.
- Evidence: `raw/dns_clean.jsonl#L4`
```

More examples:

```bash
./recon.sh -d example.com -p passive                          # no traffic to the target; scope file optional
./recon.sh -d example.com -s scope.txt -p deep --nuclei       # + permutations, extra ports, nuclei, screenshots
./recon.sh -d example.com -s scope.txt --rate 10 --threads 5  # slower, gentler
./recon.sh -d example.com --resume                            # continue an interrupted run
./recon.sh -d example.com --analyze-only                      # re-score and re-render, no network traffic
./recon.sh -d example.com -s scope.txt --only probe,crawl     # run selected stages on an existing workspace
```

## Scope file

The scope file decides what may be touched. It is applied to subdomains, resolved hosts, permutations, probe input,
URLs, JavaScript pages and nuclei input.

```text
# comments are ignored
*.example.com          # every subdomain of example.com (not the apex itself)
example.com            # the apex, listed separately
api.example.org        # exactly this host
203.0.113.0/24         # IPs / CIDRs (IPv4 and IPv6) — also used by --asn
!corp.example.com      # exclusion (a leading '-' works too)
!*.internal.example.com
```

- Lines starting with `#` are comments. Only the first token of each line is read, so trailing notes are ignored and URLs are accepted. Output from
  [bbscope](https://github.com/sw33tLie/bbscope) can be saved directly as `scope.txt` (review it first, because
  platform scope tables are inconsistent).
- `-d` can be omitted when the scope file contains a `*.domain` line. The first one is used.
- `-p passive` works without a scope file: it generates `*.domain` and `domain` and refuses to run any active stage
  with that generated scope.

## Profiles and stages

| Profile | Stages | Traffic to the target |
|---|---|---|
| `passive` | passive, resolve, archive, analyze | none (DNS lookups and third-party sources only) |
| `standard` (default) | passive, resolve, probe, archive, crawl, js, feedback, urlcheck, takeover, analyze | yes |
| `deep` | standard + permute, ports, nuclei, screens | yes, more |

Opt-in flags add `asn`, `buckets`, `params`, `nuclei` and `llm`. `--nuclei`, `--buckets` and `--params` are refused
with `-p passive`.

## Command-line options

From `./recon.sh --help`:

| Option | Description |
|---|---|
| `-d, --domain DOMAIN` | Root domain (optional if the scope file has a `*.root` line) |
| `-s, --scope FILE` | Scope file. Required for every profile except `passive` |
| `-o, --output DIR` | Workspace directory (default `recon_<domain>`) |
| `-p, --profile NAME` | `passive`, `standard` (default) or `deep` |
| `--nuclei` | Targeted nuclei (`-as`, cluster representatives only) |
| `--asn` | ASN / IP-range expansion with asnmap (in-scope CIDRs only) |
| `--buckets` | Name-guessed S3/GCS bucket checks |
| `--params` | Hidden-parameter discovery with Arjun on top-scored endpoints |
| `--llm-summary` | Write `SUMMARY.md` with an LLM (see [Configuration](#configuration)) |
| `--only LIST` / `--skip LIST` | Run only, or skip, these stages (comma-separated) |
| `--resume` | Continue an interrupted run, skipping finished stages |
| `--analyze-only` | Re-score and re-render from `raw/`, no network traffic |
| `--rate N` | Max requests per second (default 50) |
| `--threads N` | Concurrency (default 25, max 500) |
| `--header 'K: V'` | Extra header for every active tool |
| `--ua STRING` | User-Agent |
| `--top N` | Leads listed in `TRIAGE.md` (default 25) |
| `--notify` | Send new high-signal items with ProjectDiscovery notify |
| `--webhook URL` | Send them as JSON (`{content, text}`) to a webhook |
| `-h, --help` / `-V, --version` | Help / version |

Stage names for `--only` and `--skip`: `passive asn resolve permute probe ports archive crawl js feedback urlcheck
params takeover buckets nuclei screens analyze llm`.

## Configuration

**Config file.** `KEY=VALUE` lines are read from `$RECON_CONF`, `./recon.conf` or
`~/.config/ultimate-recon/recon.conf`, using the first one found. The file is parsed, never executed, and
command-line flags override it. Supported keys:

```ini
RATE=20
THREADS=10
HEADER=X-Bug-Bounty: yourhandle
USER_AGENT=Mozilla/5.0 (research; yourhandle)
PROFILE=standard
TOP=25
NOTIFY_MIN=40        # minimum score of a new lead to trigger a notification
WEBHOOK=https://discord.com/api/webhooks/...
```

**Environment variables**

| Variable | Effect |
|---|---|
| `HTTPX_BIN` | Path to ProjectDiscovery httpx when another `httpx` is first in `PATH` |
| `SUBFINDER_PROVIDER_CONFIG` | Location of subfinder's provider config (for the API-key check) |
| `LLM_PROVIDER` | `ollama` (default, local) or `anthropic` |
| `LLM_MODEL` | Model name (defaults: `llama3.1` for Ollama, `claude-opus-5-5` for Anthropic) |
| `LLM_BASE_URL` | Override the Ollama or Anthropic endpoint |
| `ANTHROPIC_API_KEY` | Required for `LLM_PROVIDER=anthropic`. **This sends `TRIAGE.md` (target hostnames, redacted secrets) to Anthropic**, and the run prints a warning |
| `NO_COLOR` | Disable coloured terminal output (colour is only used on a terminal anyway) |

## Output

```text
recon_example.com/
├── TRIAGE.md             start here: ranked leads, reasons, next steps, evidence
├── report.html           offline dashboard: overview, leads, findings, hosts, URLs, changes, run health
├── new.md                changes since the previous run
├── hosts.csv             every host/service with cluster, score and reasons (formula-injection safe)
├── urls-interesting.txt  sensitive / docs / API / redirect / parameter URLs, live ones first
├── SUMMARY.md            only with --llm-summary
├── scope.txt             copy of the scope used
├── raw/                  untouched tool output: the evidence (may contain unredacted secrets)
├── raw.prev/             the previous run's raw/
├── state/                seen hosts, URLs and findings; runs.jsonl (one line per run)
└── logs/                 run.log (plain text), tools.log (tool stderr)
```

`TRIAGE.md` also lists possible secrets in JavaScript (redacted), checked cloud buckets, ASN ranges outside scope,
wildcard zones and data-quality notes (skipped stages, unparseable tool output).

## Scoring

Each lead's score is the sum of the rules that matched, clamped to 0–100. Every rule shows up as a reason line, so
you can always see why something ranks high. The weights below come from `lib/analyze.py`:

| Signal | Weight |
|---|---|
| Dangling CNAME to a known takeover provider / nuclei takeover fingerprint | +50 |
| Nuclei finding, high or critical / lower severity | +35 / +20 |
| New since the last run | +30 |
| Dangling CNAME, provider unknown | +30 |
| Endpoints seen only in JavaScript | +10 to +30 |
| Admin panel exposed (e.g. Jenkins, Grafana, Kibana) | +25 |
| API documentation page or path | +25 |
| Sensitive file reachable (confirmed live) | +25 |
| Possible secret in JavaScript (unverified) | +20 |
| Auth wall (401/403) on a unique host · directory listing · default install page · non-prod name | +15 each |
| Hidden parameters found by Arjun | +15 |
| Redirect-like parameters | +10 |
| One of 20+ identical hosts | −20 |
| Parked / for-sale page | −30 |

## Continuous monitoring

Run the same command on a schedule. The first run records a baseline. Later runs write only the changes to `new.md`
and send notifications only for new items: new leads scoring at least `NOTIFY_MIN` (default 40) and new findings
(takeover, nuclei, secret, sensitive file, parameters, bucket).

```cron
0 */6 * * * cd ~/recon && ./ultimate_recon/recon.sh -d example.com -s scope.txt --webhook https://discord.com/api/webhooks/...
```

## Project structure

```text
recon.sh                 entry point: argument parsing, scope enforcement, stage runner, tool invocation
lib/analyze.py           all parsing, filtering, clustering, scoring, diffing and report rendering (stdlib only)
lib/report.html          template for the offline dashboard
install.sh               installer for system packages, Go and the tools
examples.sh              example commands + installed-tool check
tests/                   unit tests, end-to-end smoke test, stub tools and fixtures
docs/images/             README screenshots
legacy/                  previous v2/v3 scripts, kept unchanged
RECON_IMPROVEMENT_ROADMAP.md, RECON_GAP_ANALYSIS.md, TASKS.md   design notes and task tracking
```

## Testing

```bash
bash tests/run.sh
```

This runs the Python unit tests, `shellcheck` (when installed) and an end-to-end smoke test of `recon.sh` against stub
tools. The smoke test needs no network: curl, DNS and the scanners are stubbed, and JavaScript is served locally.

## Project status and limitations

This is an actively developed personal project, not a commercially supported product. What has and has not been
verified (details in [TASKS.md](TASKS.md)):

- **Verified:** unit and smoke tests pass. Every flag `recon.sh` passes to subfinder, dnsx, httpx, katana, urlfinder,
  alterx, nuclei, notify, gowitness and asnmap was checked against that tool's own `-h`. httpx and katana output was
  checked against a local server, and dnsx on reserved/test domains.
- **Not yet verified:** a full `install.sh` run on a Linux distribution, real jsluice output (the tests use a
  format-faithful stub), real gowitness screenshots, and a full scan of a live bug bounty program.
- Coverage depends on the external tools and data sources. Passive enumeration is much weaker without subfinder API
  keys.
- Findings are leads, not confirmed vulnerabilities. Takeover candidates, secrets, buckets and nuclei hits all need
  manual confirmation.
- The report is written by the `analyze` stage. During a scan, the terminal output is the live view.
- `report.html` embeds all data. Very large workspaces produce large files (about 9 MB for 20,000 hosts in testing).

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `'httpx' on PATH is not ProjectDiscovery httpx` | Kali and pip ship a Python `httpx` with the same name. Put `~/go/bin` first in `PATH` or set `HTTPX_BIN=~/go/bin/httpx` |
| `stage '…' sends traffic to the target: pass a scope file` | Active stages need `-s scope.txt`. Only `-p passive` runs without one |
| Very few subdomains | Add subfinder API keys; check the "Data quality" section of `TRIAGE.md` |
| `Python 3.8+ is required` on Windows | The Microsoft Store `python3` stub is not a real interpreter. Install Python or use WSL |
| jsluice fails to install | It needs gcc (`CGO_ENABLED=1`). Without it the regex fallback is used automatically |
| `--asn` finds nothing | asnmap needs a ProjectDiscovery Cloud key: run `asnmap -auth` |
| A run was interrupted | Re-run the same command with `--resume` |
| A stage failed | The terminal and `logs/run.log` name it; tool errors are in `logs/tools.log` |

## Contributing

Issues and pull requests are welcome. Before opening a pull request:

- run `bash tests/run.sh` and make sure it passes, including `shellcheck`;
- add or update tests for new behaviour (unit tests in `tests/test_analyze.py`, end-to-end checks in `tests/smoke.sh`);
- keep `lib/analyze.py` dependency-free (Python standard library only);
- never add a stage that sends traffic outside the scope file.

## Security issues

If you find a vulnerability in Ultimate Recon itself, please do not post details in a public issue. Use GitHub's
private vulnerability reporting ("Report a vulnerability" under the repository's **Security** tab) if it is enabled.
Otherwise, open an issue asking for a private contact, without technical details.

## License

Earlier versions of this README stated the MIT License, but **the repository does not currently contain a `LICENSE`
file**. Until one is added, no license is formally granted. Each external tool keeps its own license.

## Acknowledgments

Ultimate Recon orchestrates these open-source projects and does not bundle any of them:
[ProjectDiscovery](https://github.com/projectdiscovery) (subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei,
notify, asnmap), [jsluice](https://github.com/BishopFox/jsluice) by Bishop Fox,
[gowitness](https://github.com/sensepost/gowitness) by SensePost, [gau](https://github.com/lc/gau),
[Arjun](https://github.com/s0md3v/Arjun), [crt.sh](https://crt.sh), the
[Internet Archive Wayback Machine](https://web.archive.org), [bbscope](https://github.com/sw33tLie/bbscope) (scope
import) and [Ollama](https://ollama.com).

## Legal disclaimer

Ultimate Recon is intended for **authorized security research, defensive testing and education** only.

- You must have **explicit authorization** from the owner of any system before testing it. For bug bounty programs,
  that means staying within the program's published scope and rules, including rate limits and testing restrictions.
- Unauthorized scanning, exploitation, disruption of services or collection of data may violate computer misuse,
  privacy and other laws in your jurisdiction and the target's.
- **You are solely responsible** for how you use this software and for any consequences.
- The author and contributors accept **no responsibility or liability** for misuse of this software or for any
  damage it causes.
- This disclaimer **does not grant permission** to test any system. Authorization can only come from the system's
  owner.

Do not validate discovered credentials or secrets, claim subdomains or access data unless the program explicitly
allows it.
