<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
  <img src="docs/assets/logo-light.svg" alt="Ultimate Recon" width="430">
</picture>

### Attack surface reconnaissance that ranks what to test first.

Subdomain enumeration, DNS resolution, HTTP probing, URL and JavaScript analysis for bug bounty and OSINT work.<br>
Every lead comes with a score, the reasons behind it, a next step and the evidence, plus what changed since the last run.

<br>

[Why](#why-ultimate-recon) ·
[How it works](#how-it-works) ·
[Install](#installation) ·
[Quick start](#quick-start) ·
[Usage](#usage) ·
[Report](#the-report) ·
[Scoring](#scoring) ·
[Disclaimer](#legal-disclaimer)

<br>

![Bash 4+](https://img.shields.io/badge/bash-4%2B-1f2328?style=flat-square&logo=gnubash&logoColor=white)
![Python 3.8+ standard library](https://img.shields.io/badge/python-3.8%2B%20%C2%B7%20stdlib%20only-1f2328?style=flat-square&logo=python&logoColor=white)
![Linux · macOS · WSL](https://img.shields.io/badge/runs%20on-Linux%20%C2%B7%20macOS%20%C2%B7%20WSL-1f2328?style=flat-square)

</div>

<br>

<p align="center">
  <img src="docs/images/report-overview.png" alt="report.html overview: headline numbers, top leads, findings by kind, HTTP status and technologies" width="900">
  <br>
  <sub>The offline <code>report.html</code> dashboard, rendered from the synthetic 20,000-host test workspace (generated data).</sub>
</p>

> [!IMPORTANT]
> **For authorized testing only.** Active stages send traffic to the target. Run them only against assets you have
> explicit permission to test, within the program's rules. See the [legal disclaimer](#legal-disclaimer).

<br>

## Why Ultimate Recon

Recon tools are very good at *finding* things. The hard part comes afterwards: tens of thousands of lines of
subdomains, probes and URLs, and no clear place to start. Ultimate Recon keeps the proven open-source scanners and
adds the missing step on top of them.

<table>
<tr>
<td width="33%" valign="top">

**Ranked**<br>
<sub>Noise is removed before you see anything. Wildcard DNS answers are filtered, look-alike hosts are collapsed into
clusters, and parked pages are pushed down. What's left is sorted by a 0–100 score.</sub>

</td>
<td width="33%" valign="top">

**Explained**<br>
<sub>Every score is the sum of named rules, such as <code>+25 Jenkins exposed</code>. Each lead lists those reasons,
a concrete next step and evidence pointers like <code>raw/http.jsonl#L3</code>.</sub>

</td>
<td width="33%" valign="top">

**Remembered**<br>
<sub>Each run is compared with everything seen before. <code>new.md</code> and the notifications contain only new
hosts, URLs and findings, so a run every six hours from cron stays readable.</sub>

</td>
</tr>
</table>

## See it run

<p align="center">
  <img src="docs/assets/terminal-standard-run.svg" alt="Terminal output of a standard recon.sh run: ten stages with timings, then paths to TRIAGE.md, report.html, new.md and hosts.csv" width="860">
  <br>
  <sub>Real <code>recon.sh</code> output from a standard run against the offline test stubs in <code>tests/stubs</code>; workspace paths shortened.</sub>
</p>

The same run's `TRIAGE.md` starts like this:

```markdown
## 1. gone.example.com   score 50
- +50 dangling CNAME → oldapp.herokuapp.com (Heroku)
- Next: Confirm with `dig CNAME <host>`; check the provider's claim rules (can-i-take-over-xyz). Claim only if the program allows a PoC.
- Evidence: `raw/dns_clean.jsonl#L5`

## 2. https://app.example.com   score 40
- +20 possible AWSAccessKey in JS (unverified)
- +10 redirect-like params: next
- +10 2 endpoints only seen in JS
- Next: Hidden endpoints from JS: test them for missing authorization.
- Evidence: `raw/http.jsonl#L2`

## 3. https://jenkins.staging.example.com   score 40
- +25 Jenkins exposed
- +15 non-prod environment name
- 200 · title "Dashboard \[Jenkins\]" · tech: Jenkins:2.346
- Next: Compare with production: debug endpoints, verbose errors, weaker auth.
```

## How it works

Bash runs the tools. One Python module, which uses only the standard library, does all the thinking.

```mermaid
flowchart LR
    S[/scope.txt/] --> R
    subgraph R["recon.sh: run tools, enforce scope at every stage"]
        direction LR
        D[Discovery<br>subfinder · crt.sh · dnsx · alterx · asnmap] --> W[Web<br>httpx · katana · urlfinder / gau / Wayback]
        W --> J[Content<br>JS fetch · jsluice · URL liveness · Arjun]
        J --> C[Checks<br>takeover · nuclei · buckets · gowitness]
    end
    R -->|untouched output| RAW[(raw/)]
    RAW --> A["lib/analyze.py<br>parse · filter · cluster · score · diff"]
    ST[(state/<br>everything seen before)] <--> A
    A --> T[TRIAGE.md]
    A --> H[report.html]
    A --> N[new.md · hosts.csv<br>urls-interesting.txt]
    A -.->|new high-signal items| NT[notify / webhook]
```

The stage order is:

```text
passive → [asn] → resolve → [permute] → probe → [ports] → archive → crawl → js → feedback
        → urlcheck → [params] → takeover → [buckets] → [nuclei] → [screens] → analyze → [llm]
```

<sub>Bracketed stages come from the <code>deep</code> profile or opt-in flags.</sub> Because every stage writes its raw
output to `raw/`, a run can be resumed (`--resume`), and the analysis can be re-run with no traffic at all
(`--analyze-only`).

## Features

<table>
<tr><th align="left" width="22%">Area</th><th align="left">What it does</th><th align="left" width="24%">Uses <sub>(fallback)</sub></th></tr>
<tr><td><b>Subdomain enumeration</b></td><td>Passive sources plus certificate transparency logs, filtered through the scope file.</td><td>subfinder, crt.sh <sub>(crt.sh only)</sub></td></tr>
<tr><td><b>DNS resolution</b></td><td>A / AAAA / CNAME records, plus a separate pass that keeps the NXDOMAIN answers needed for takeover checks.</td><td>dnsx <sub>(Python resolver)</sub></td></tr>
<tr><td><b>Wildcard filtering</b></td><td>Random-label probes per parent zone; answers explained by a wildcard are dropped, compared per address family.</td><td>built in</td></tr>
<tr><td><b>Permutations</b> <sub>deep</sub></td><td>Name permutations capped at 20,000, then resolved and wildcard-filtered.</td><td>alterx</td></tr>
<tr><td><b>ASN expansion</b> <sub>--asn</sub></td><td>Only IPs inside the scope's CIDRs are probed; other ranges are listed for review, never scanned. PTR names join the subdomain list.</td><td>asnmap, dnsx</td></tr>
<tr><td><b>HTTP probing</b></td><td>Status, title, technologies, server, CDN, length, body hash, favicon hash, redirect target.</td><td>httpx</td></tr>
<tr><td><b>Host clustering</b></td><td>Look-alike services (same status, title, favicon, server, size class) collapse into one cluster. Only the representative is crawled and scanned.</td><td>built in</td></tr>
<tr><td><b>Extra ports</b> <sub>deep</sub></td><td>Common alternative web ports, on non-CDN hosts only.</td><td>httpx</td></tr>
<tr><td><b>URL discovery</b></td><td>Archived URLs and crawled endpoints. Static files are dropped, IDs and values collapsed, and URLs sorted into <i>sensitive · docs · api · redirect · params</i>. Only that subset is checked for liveness.</td><td>urlfinder <sub>(gau, then Wayback CDX)</sub>, katana</td></tr>
<tr><td><b>JavaScript intelligence</b></td><td>Scripts fetched once (SHA-256 dedupe, size/time/rate limits, libraries skipped). Endpoints are credited to the page that loaded them, not the CDN. Secrets are redacted in every report.</td><td>jsluice <sub>(regex fallback)</sub></td></tr>
<tr><td><b>Feedback loop</b></td><td>New in-scope hostnames found in URLs and JS are resolved and probed once.</td><td>built in</td></tr>
<tr><td><b>Takeover candidates</b></td><td>Dangling CNAMEs matched against known providers, and nuclei takeover templates on third-party CNAMEs.</td><td>nuclei <sub>(DNS-only check)</sub></td></tr>
<tr><td><b>Targeted scanning</b> <sub>--nuclei · deep</sub></td><td>Technology-selected templates (<code>-as</code>), cluster representatives only, <code>info</code> excluded.</td><td>nuclei</td></tr>
<tr><td><b>Hidden parameters</b> <sub>--params</sub></td><td>Up to 20 top-scored endpoints, using the same rate limit and headers.</td><td>Arjun</td></tr>
<tr><td><b>Cloud buckets</b> <sub>--buckets</sub></td><td>S3 / GCS names guessed from the scope roots. Requests go to AWS and Google only, and results are marked <i>ownership unverified</i>.</td><td>built in</td></tr>
<tr><td><b>Screenshots</b> <sub>deep</sub></td><td>Cluster representatives only, linked from each lead.</td><td>gowitness</td></tr>
<tr><td><b>Change detection</b></td><td>Append-only memory of hosts, URLs and findings. "New" raises a lead's score; <code>new.md</code> lists only deltas.</td><td>built in</td></tr>
<tr><td><b>Notifications</b></td><td>Only new high-signal items, never on the first run.</td><td>notify, or any JSON webhook</td></tr>
<tr><td><b>LLM summary</b> <sub>--llm-summary</sub></td><td><code>SUMMARY.md</code> written from the already-redacted <code>TRIAGE.md</code>. Local by default.</td><td>Ollama, or the Anthropic API</td></tr>
</table>

Missing tools never stop a run. The stage is skipped or degraded, and `TRIAGE.md` lists the gap under *Data quality*.

## Installation

**1. Requirements**: Bash 4+, Python 3.8+ and curl on Linux, macOS or WSL. Python is the only hard requirement.

**2. Clone and install the tools**

```bash
git clone https://github.com/AboudAdmin/ultimate_recon.git
cd ultimate_recon
./install.sh             # apt/dnf/brew packages, Go 1.24+ if needed, then the Go tools
./install.sh --minimal   # only subfinder, dnsx and httpx
```

`install.sh` installs **subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei, notify, gowitness and jsluice**.
jsluice is built with `CGO_ENABLED=1` and needs gcc.

**3. Add API keys and check the setup**

```bash
$EDITOR ~/.config/subfinder/provider-config.yaml   # passive coverage is much lower without keys
./examples.sh                                     # example commands + which tools are installed
```

<details>
<summary><b>Optional tools the installer does not install</b></summary>

<br>

| Tool | Needed for | Install |
|---|---|---|
| [gau](https://github.com/lc/gau) | alternative archived-URL source | see its README |
| [asnmap](https://github.com/projectdiscovery/asnmap) | `--asn` | needs a ProjectDiscovery Cloud key: `asnmap -auth` |
| [Arjun](https://github.com/s0md3v/Arjun) | `--params` | `pip install arjun` |
| [Ollama](https://ollama.com) | `--llm-summary` (default provider) | see its site |

</details>

<details>
<summary><b>What happens when a tool is missing</b></summary>

<br>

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

</details>

## Quick start

```bash
# 1. Write the program's scope
printf '*.example.com\nexample.com\n!corp.example.com\n' > scope.txt

# 2. Run the default profile, identifying yourself to the program
./recon.sh -d example.com -s scope.txt --header 'X-Bug-Bounty: yourhandle'

# 3. Start with the ranked leads, or open the dashboard in a browser
less recon_example.com/TRIAGE.md
```

## Usage

### Profiles

| Profile | Stages | Traffic to the target |
|---|---|---|
| `passive` | passive · resolve · archive · analyze | **None.** Third-party sources and DNS only; no scope file needed |
| `standard` *(default)* | passive · resolve · probe · archive · crawl · js · feedback · urlcheck · takeover · analyze | Probing, crawling, fetching JS |
| `deep` | standard + permute · ports · nuclei · screens | More: permutations, extra ports, nuclei, screenshots |

Opt-in flags add `--asn`, `--buckets`, `--params`, `--nuclei` and `--llm-summary`. `--nuclei`, `--buckets` and
`--params` are refused with `-p passive`.

### Recipes

```bash
./recon.sh -d example.com -p passive                          # no traffic to the target
./recon.sh -d example.com -s scope.txt -p deep --nuclei       # permutations, ports, nuclei, screenshots
./recon.sh -d example.com -s scope.txt --rate 10 --threads 5  # slower and gentler
./recon.sh -d example.com -s scope.txt --params --buckets     # add parameter discovery and bucket checks
./recon.sh -d example.com --resume                            # continue an interrupted run
./recon.sh -d example.com --analyze-only                      # re-score and re-render, no network traffic
./recon.sh -d example.com -s scope.txt --only probe,crawl     # selected stages on an existing workspace
```

### Scope file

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

<details>
<summary><b>All command-line options</b> <sub>(from <code>./recon.sh --help</code>)</sub></summary>

<br>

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

</details>

<details>
<summary><b>Configuration file and environment variables</b></summary>

<br>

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

</details>

### Continuous monitoring

The first run records a baseline. Later runs write only the changes to `new.md` and notify on new leads scoring at
least `NOTIFY_MIN` (default 40), and on new findings: takeover, nuclei, secret, sensitive file, parameters or bucket.

```cron
0 */6 * * * cd ~/recon && ./ultimate_recon/recon.sh -d example.com -s scope.txt --webhook https://discord.com/api/webhooks/...
```

## The report

`report.html` is a single offline file. It loads no CDN and makes no external requests, so you can open it straight
from the workspace. It has tabs for **Overview, Leads, Findings, Hosts, URLs, Changes and Run** (pipeline timings, tool
versions, data quality). Each table has its own search, filters, sorting and pagination, and opening a lead shows its
score breakdown, next steps, facts, evidence paths and favicon pivot queries for Shodan and FOFA. It has light and dark
themes, and keyboard shortcuts: <kbd>/</kbd> search, <kbd>Enter</kbd> open, <kbd>Esc</kbd> close.

<p align="center">
  <img src="docs/images/report-lead-detail.png" alt="Lead detail panel: score breakdown, next steps, facts and findings for one host" width="900">
</p>

### Workspace layout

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

## Project status

Ultimate Recon is an actively developed personal project, not a commercially supported product. Progress is tracked
in [`TASKS.md`](TASKS.md).

| | |
|---|---|
| **Verified** | Unit tests and an end-to-end smoke test pass. Every flag passed to subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei, notify, gowitness and asnmap was checked against that tool's own `-h`. httpx and katana output was checked against a local server. |
| **Not yet verified** | A full `install.sh` run on a Linux distribution, real jsluice output (the tests use a format-faithful stub), real gowitness screenshots, and a full scan of a live program. |
| **Keep in mind** | Findings are *leads*, not confirmed vulnerabilities. Coverage depends on external tools and data sources. The report is written at the end of a run, so the terminal is the live view. Very large workspaces produce large reports (about 9 MB for 20,000 hosts). |

<details>
<summary><b>Troubleshooting</b></summary>

<br>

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

</details>

<details>
<summary><b>Repository layout</b></summary>

<br>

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

</details>

## Contributing

Issues and pull requests are welcome. Before opening a pull request:

1. run `bash tests/run.sh`, which runs the unit tests, `shellcheck` when installed, and an offline end-to-end smoke
   test against stub tools;
2. add tests for new behaviour: unit tests in `tests/test_analyze.py`, end-to-end checks in `tests/smoke.sh`;
3. keep `lib/analyze.py` on the Python standard library only;
4. never add a stage that can send traffic outside the scope file.

## Security issues

Found a vulnerability in Ultimate Recon itself? Please don't post details in a public issue. Use GitHub's private
vulnerability reporting (**Security** tab → *Report a vulnerability*) if it is enabled. Otherwise, open an issue
asking for a private contact, without technical details.

## License

Earlier versions of this README stated the MIT License, but **the repository does not currently contain a `LICENSE`
file**, so no license is formally granted yet. Each external tool keeps its own license.

## Acknowledgments

Ultimate Recon orchestrates these projects and bundles none of them:
[ProjectDiscovery](https://github.com/projectdiscovery) (subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei,
notify, asnmap) · [jsluice](https://github.com/BishopFox/jsluice) by Bishop Fox ·
[gowitness](https://github.com/sensepost/gowitness) by SensePost · [gau](https://github.com/lc/gau) ·
[Arjun](https://github.com/s0md3v/Arjun) · [bbscope](https://github.com/sw33tLie/bbscope) · [crt.sh](https://crt.sh)
· the [Internet Archive Wayback Machine](https://web.archive.org) · [Ollama](https://ollama.com).

## Legal disclaimer

Ultimate Recon is intended for **authorized security research, defensive testing and education** only.

- You must have **explicit authorization** from the owner of any system before testing it. For bug bounty programs,
  that means the program's published scope and rules, including rate limits and testing restrictions.
- Unauthorized scanning, exploitation, disruption of services or collection of data may violate computer misuse,
  privacy and other laws, both where you are and where the target is.
- **You are solely responsible** for how you use this software and for any consequences.
- The author and contributors accept **no responsibility or liability** for misuse of this software or for any damage
  it causes.
- This disclaimer **does not grant permission** to test any system. Only the system's owner can authorize testing.

Do not validate discovered credentials, claim subdomains or access data unless the program explicitly allows it.

<br>

<p align="center"><sub>Built for hunters who would rather test than sort.</sub></p>
