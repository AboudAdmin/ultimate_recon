# Ultimate Recon v4

Bug bounty recon that tells you **what to test first, why, and what changed since last time**.

It runs proven tools (subfinder, dnsx, httpx, katana, urlfinder, jsluice, nuclei), then one analysis step
(`lib/analyze.py`, Python standard library only) merges everything, removes noise, clusters look-alike hosts,
scores each lead with visible reasons, and diffs against previous runs.

You open one file: **`TRIAGE.md`**.

```markdown
## 1. https://jenkins.staging.example.com   score 70   🆕 new
- +30 new since last run
- +25 Jenkins exposed
- +15 non-prod environment name
- 200 · title "Dashboard [Jenkins]" · tech: Jenkins:2.346
- Next: Check version against known CVEs and anonymous access (/script, /asynchPeople/) …

## 2. gone.example.com   score 50
- +50 dangling CNAME → oldapp.herokuapp.com (Heroku)
- Next: Confirm with `dig CNAME <host>`; check the provider's claim rules. Claim only if the program allows a PoC.
- Evidence: `raw/dns_clean.jsonl#L4`
```

## Install

```bash
git clone https://github.com/AboudAdmin/ultimate_recon.git && cd ultimate_recon
./install.sh            # apt/dnf/brew packages, Go 1.24+, the tools below
./install.sh --minimal  # subfinder, dnsx, httpx only
```

Requirements: Bash 4+, Python 3.8+, curl. Linux, macOS or WSL. Every tool except Python is optional: a missing
tool skips its stage and the skip is listed under "Data quality" in `TRIAGE.md`.

| Tool | Used for | Without it |
|---|---|---|
| subfinder | passive subdomains (add API keys to `~/.config/subfinder/provider-config.yaml`) | crt.sh only |
| dnsx | resolution, dangling CNAMEs | Python resolver (no AAAA/dangling data) |
| httpx (ProjectDiscovery) | probing | no web stages |
| katana | crawl cluster representatives, find JS | no crawl |
| urlfinder / gau | archived URLs | bounded Wayback CDX query |
| jsluice | JS endpoints + secrets (needs gcc: `CGO_ENABLED=1`) | regex fallback |
| nuclei | takeover templates; `--nuclei` targeted scan | DNS-only takeover check |
| alterx, gowitness, notify | deep permutations, screenshots, alerts | stage skipped |
| asnmap, arjun | `--asn`, `--params` | stage skipped |

**httpx name clash:** Kali and pip ship a *Python* `httpx`. recon.sh detects it and refuses to use it. Put
`~/go/bin` first in `PATH` or set `HTTPX_BIN=~/go/bin/httpx`.

## Usage

```bash
printf '*.example.com\nexample.com\n!corp.example.com\n' > scope.txt
./recon.sh -d example.com -s scope.txt --header 'X-Bug-Bounty: yourhandle'
```

| Option | Meaning |
|---|---|
| `-s scope.txt` | **Required for active profiles.** `*.x.com` subdomains, `x.com` exact, IPs/CIDRs, `!pattern` excluded. Enforced at every stage |
| `-p passive\|standard\|deep` | passive: no traffic to the target · standard (default) · deep: + permutations, extra ports, nuclei, screenshots |
| `--nuclei` | add tech-targeted nuclei (`-as`, cluster representatives only, no info severity) |
| `--asn` | ASN expansion (asnmap). Only IPs inside scope CIDRs (`203.0.113.0/24` lines in scope.txt) are probed; other ranges are listed, never scanned. asnmap needs a ProjectDiscovery Cloud key |
| `--buckets` | name-guessed S3/GCS buckets (requests go to AWS/Google, not the target). Reported as *ownership unverified* |
| `--params` | Arjun hidden-parameter discovery on the top ~20 scored endpoints, with the same rate limit and headers |
| `--llm-summary` | `SUMMARY.md` from `TRIAGE.md`. `LLM_PROVIDER=ollama` (default, local, `LLM_MODEL`) or `anthropic` (sends TRIAGE.md to Anthropic; `ANTHROPIC_API_KEY`; default model `claude-opus-5-5`) |
| `--rate N --threads N --header 'K: V' --ua S` | applied to every active tool |
| `--resume` | continue after a crash or Ctrl-C |
| `--only probe,crawl` / `--skip js` | run or skip stages |
| `--analyze-only` | re-score from `raw/` with no network traffic |
| `--notify` / `--webhook URL` | send *new* high-signal items (never on the first run) |
| `--top N` | number of leads in TRIAGE.md (default 25) |

Defaults can live in `recon.conf` (`RATE=`, `THREADS=`, `HEADER=`, `USER_AGENT=`, `PROFILE=`, `TOP=`, `NOTIFY_MIN=`,
`WEBHOOK=`); the file is parsed, never executed.

Monitoring: run the same command from cron. `new.md` lists only new hosts, findings and interesting URLs.

```cron
0 */6 * * * cd ~/recon && ./ultimate_recon/recon.sh -d example.com -s scope.txt --webhook https://discord.com/api/webhooks/…
```

Importing scope from a platform: the scope parser takes the first token per line and accepts URLs, so
[bbscope](https://github.com/sw33tLie/bbscope) output can be saved straight to `scope.txt` (review it first; platform
scope tables are inconsistent).

## Pipeline

```
passive → resolve (+wildcard filter) → [permute] → probe → [ports] → archive → crawl → js → feedback → urlcheck → takeover → [nuclei] → [screens] → analyze
```

- **Wildcard filtering:** random-label probes per parent zone; answers explained by the wildcard are dropped.
- **Clustering:** hosts with the same status, title, favicon, server and size class form one cluster. Only the
  representative is crawled, scanned and listed; the rest show as "Similar (n)".
- **JS:** scripts loaded by in-scope pages are fetched once (deduplicated by hash). Endpoints are attributed to the
  page that loaded the script, not to the CDN. Common libraries are skipped. Secrets are redacted in every output.
- **Feedback:** new in-scope hostnames seen in URLs or JS are resolved and probed once.
- **Diffing:** `state/` keeps everything ever seen; "new" means not seen in any earlier run.

## Output

```
recon_example.com/
├── TRIAGE.md            start here: ranked leads, reasons, next steps, evidence
├── new.md               changes since the previous run
├── hosts.csv            every host and service with cluster, score and reasons
├── urls-interesting.txt sensitive / docs / API / redirect-parameter URLs
├── report.html          offline dashboard: overview, leads, findings, hosts, URLs, changes, run health
├── raw/                 untouched tool output (evidence; may contain secrets)
├── raw.prev/            the previous run's raw/
├── state/               seen hosts/urls/findings, runs.jsonl
└── logs/                run.log, tools.log
```

## Tests

```bash
bash tests/run.sh   # unit tests, shellcheck (if installed), end-to-end smoke test against stub tools (offline)
```

## Legacy versions

The v2 (`ultimate-recon.sh`) and v3 (`ultimate-recon-v3.sh` + `lib/*.sh`) scripts are kept unchanged in `legacy/`.
See `RECON_IMPROVEMENT_ROADMAP.md` for why they were replaced.

## Rules of engagement

Active stages send traffic to the target. Run them only against assets you are authorised to test, respect each
program's rate limits and testing rules, and never validate found credentials without permission.

MIT License · by Abdullah (AboudAdmin)
