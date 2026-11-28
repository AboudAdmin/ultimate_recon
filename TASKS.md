# TASKS — Implementing RECON_IMPROVEMENT_ROADMAP.md

Legend: `[ ]` todo · `[x]` done **and** verified (the verification is named on the line or in the progress log).
IDs match the roadmap (P0.x, H1–H7, I1–I9, O1–O6).
Run every check with `bash tests/run.sh` (unit tests + shellcheck + 63 end-to-end smoke checks).

## Decisions taken (roadmap §7, recommended defaults)

- Analysis layer: **Python 3, standard library only** → `lib/analyze.py`.
- Entrypoint: new **`recon.sh`**. v2/v3 kept unmodified until parity, then moved (not deleted) to `legacy/`.
- Default profile: **`standard`** (resolve, probe, cluster, crawl reps, JS, takeover; no nuclei).

---

## Phase 0 — Setup

- [x] **T0.1** Test harness
  - [x] `tests/test_analyze.py` (unittest, stdlib only)
  - [x] `tests/stubs/` fake tools that log their arguments and emit fixture output (+ `stubs_pyhttpx/`, `stubs_jsluice/`)
  - [x] `tests/smoke.sh` end-to-end run against stubs (no network: curl stubbed, JS from a local server)
  - [x] `tests/run.sh` runs everything (unit + smoke + shellcheck when available)

## Phase 1 — M1: Correct and safe (P0)

- [x] **P0.1** Single entrypoint `recon.sh`
  - [x] Argument parsing; validation errors exit the main shell (fixes B1) — smoke §5
  - [x] Logging to stderr + `logs/run.log` only after workspace exists (fixes B2) — smoke §5 (no workspace on bad input)
  - [x] Stage runner with `.done/<stage>` markers; `--only`, `--skip`, `--resume`, `--analyze-only` — smoke §3, §7
  - [x] No banners/animations/menus/sleeps; `--help` matches behaviour (fixes B3, B4, B10)
  - [x] Tool detection: working Python (not the Windows Store stub); ProjectDiscovery `httpx` vs Python `httpx`; missing tool → stage skipped and noted — smoke §8, §6 (gowitness), §1 (jsluice)
  - [x] Portable shell: no `date -d`, no `grep -P` (fixes B8) — `grep -nE 'date -d|grep -P' recon.sh` is empty
- [x] **P0.2** Scope
  - [x] Scope file format: `*.example.com`, `example.com`, exclusions `!host` / `!*.sub.example.com`, comments, pasted platform text — unit `TestScope`
  - [x] Filter applied at every stage boundary (subdomains, resolved, permutations, probe input, URLs, JS pages, nuclei input) — smoke §1 "out-of-scope never in outputs / not probed", §6 "permutations scoped"
  - [x] Active profiles refuse to run without a scope file; `passive` works without it — smoke §4
- [x] **P0.3** Politeness
  - [x] `--rate`, `--threads`, `--header`, `--ua`, and `recon.conf` (KEY=VALUE, parsed, never executed)
  - [x] Values passed to every active tool (httpx, katana, nuclei, JS fetcher) — smoke §1 arg-log checks; unit `test_fetchjs_headers_dedupe_rate`
- [x] **P0.4** Structured data path
  - [x] Every stage writes untouched tool output to `raw/` — smoke §1 "all raw JSONL valid"
  - [x] `lib/analyze.py` parses JSONL tolerantly (bad lines skipped and counted, never crash) — unit `test_scoring_reasons_and_outputs`
- [x] **P0.5** Quality gates
  - [x] Unit tests pass (29)
  - [x] Smoke test passes (63 checks)
  - [x] `shellcheck recon.sh install.sh tests/*.sh` clean

## Phase 2 — M2/M3: Signal (P1 high impact)

- [x] **H1** Resolution + wildcard filtering
  - [x] dnsx JSON resolution (A/AAAA/CNAME) + dangling-CNAME pass (dnsx drops NXDOMAIN when record types are given — found with real dnsx) — unit `test_dangling_cname_merge`, real dnsx run
  - [x] Fallback resolver in Python (`socket`) when dnsx is missing — unit `test_resolve_fallback`
  - [x] Wildcard detection per parent zone (random-label probes), compared per address family — unit `TestWildcard`, real DNS on `*.localtest.me` (2/2 wildcard names dropped)
- [x] **H2** Rich probe + clustering
  - [x] httpx JSON with status, title, tech, server, CDN, length, body hash, favicon, location — flags checked against real httpx `-h`, output schema checked on localhost
  - [x] Cluster key + representative selection → `raw/reps.txt` — unit `TestCluster`, unit parked-cluster collapse
- [x] **H3** Explainable scoring + triage
  - [x] Rule table with weights and reason strings (roadmap §3.7) — unit `test_scoring_reasons_and_outputs`
  - [x] `TRIAGE.md`: top-N, reasons, next-step hints, evidence pointers — unit + smoke §1
  - [x] `hosts.csv` (with spreadsheet-formula neutralisation) — unit `test_report_escaping`
- [x] **H4** Recon over time
  - [x] `state/seen_hosts.txt`, `state/seen_urls.txt`, `state/seen_findings.txt`, `state/runs.jsonl` (append-only) — unit `test_diff_across_runs`
  - [x] `new.md` with only deltas; "new" feeds scoring; stable under `--analyze-only` — unit + smoke §2, §3
  - [x] Notify hook: `--notify` (ProjectDiscovery `notify`) and `--webhook URL`, new high-signal items only, nothing on first run — smoke §2 (flags checked against real notify `-h`)
- [x] **H5** JS intelligence
  - [x] Collect JS URLs (katana `-jc` on reps + passive URLs; common libraries skipped) — unit `test_jsurls_scope_and_libs`, real katana schema on localhost
  - [x] Fetch unique JS (dedupe by SHA-256, size cap, timeout, header, UA, rate limit, soft-404 html rejected) — unit `test_fetchjs_headers_dedupe_rate`
  - [x] jsluice `urls` + `secrets` (smoke §9 with a format-faithful stub); regex fallback when missing — unit `test_fallback_extraction`. Real jsluice could not be built here (needs CGO + gcc)
  - [x] Attribute endpoints to the page host, not the CDN host (fixes C13) — unit + smoke §1, §9
  - [x] New in-scope subdomains from JS/URLs fed back into resolution (one level) — unit `test_newsubs`, smoke §1 (hidden-api)
- [x] **H6** Takeover candidates
  - [x] Dangling CNAME (NXDOMAIN) + known-provider list → labelled *candidate* — unit + smoke §1 (top lead)
  - [x] nuclei takeover templates on third-party-CNAME hosts when nuclei is present — smoke §1 (flags checked against real nuclei `-h`)
- [x] **H7** URL intelligence
  - [x] Passive URLs (urlfinder, else gau, else bounded Wayback CDX — keeps v2's capability) with timeouts — smoke §1
  - [x] Normalisation: drop static, collapse numeric/UUID path segments and parameter values, dedupe — unit `test_normalise_and_categorise`
  - [x] Categorisation: sensitive, docs, api, redirect, params — unit
  - [x] Liveness check of the interesting subset only (capped; html soft-404 for binary files ignored) — unit + smoke §1

## Phase 3 — M3/M4: Important (P2)

- [x] **I1** Targeted nuclei (opt-in `--nuclei` / deep): `-as`, reps only, `-es info`, rate+header — smoke §6 (flags checked against real nuclei `-h`)
- [x] **I2** Profiles `passive` / `standard` / `deep` with documented stage sets (`--help`) — smoke §4, §1, §6
- [x] **I3** Bounded permutations (alterx, capped at 20k) → resolve → wildcard filter (deep) — smoke §6
- [x] **I4** Self-contained, escaped `report.html` (no CDN, sortable/filterable tables, light/dark) — unit + smoke §1; executed in jsdom with an XSS payload (no injection, sort + filter work)
- [x] **I5** subfinder provider-config check (warn when no API keys) — smoke §1 (shown under Data quality)
- [ ] **I6** Installer refresh (current Go, only tools used, version print; fixes C17)
  - [x] Rewritten: apt/dnf/brew, Go ≥ 1.24 check + install, exact tool list, CGO for jsluice, httpx-clash and PATH warnings — shellcheck clean, `go_ok` tested on 1.21/1.24/1.30/2.0
  - [ ] Full run on Linux — **blocked here**: Windows host with no WSL distro; needs one run on Kali/Ubuntu
- [x] **I7** Extra web ports on non-CDN hosts only (deep) — smoke §6
- [ ] **I8** Screenshots of cluster reps only (gowitness, deep)
  - [x] Stage + flags (checked against real gowitness `scan file -h`); missing tool noted — smoke §6
  - [x] Screenshot linked from TRIAGE.md — unit `TestScreens`
  - [ ] Real screenshot run — **blocked here**: no Chrome/Chromium installed
- [x] **I9** README / `--help` / `examples.sh` rewritten to match behaviour (fixes C18) — every README option checked present in `--help`; `examples.sh` run with and without the real tools on PATH (detects the Python-httpx clash)

## Phase 4 — M4: Parity and legacy

- [x] **M4.1** Move v2/v3 + old `lib/*.sh` to `legacy/` with `git mv` (history kept, nothing deleted); legacy v2 still runs from its new path — `git diff --cached -M`: 10 pure renames, 0 lines changed; `bash legacy/ultimate-recon.sh -h` works

## Phase 5 — Optional (P3, roadmap: "only if a real need appears")

- [x] **O1** ASN / IP-range expansion (`--asn`, off by default)
  - [x] Scope accepts IPs/CIDRs (+ exclusions), IPv4 and IPv6 — unit `test_cidr_scope`
  - [x] asnmap ranges → only IPs inside scope CIDRs probed; other ranges listed in TRIAGE.md, never scanned — unit `test_asn_only_in_scope_ips`, smoke §10 (flags checked against real asnmap `-h`)
  - [x] PTR names of in-scope IPs (dnsx `-ptr`, format checked on a real lookup) fed into the subdomain list, scope-filtered — unit + smoke §10
- [x] **O2** Scope import from platforms (bbscope): bbscope output saved as `scope.txt` is parsed directly (URLs, ports, trailing notes) — unit `test_bbscope_style_scope`; documented in README. No platform tokens handled by recon.sh
- [x] **O3** Favicon-hash pivot queries (Shodan/FOFA strings in TRIAGE.md, no API calls) — unit `test_favicon_pivot`
- [x] **O4** Cloud bucket enumeration (`--buckets`, off by default, refused in `passive`): S3 + GCS name guesses from scope roots, rate-limited, reported as *ownership unverified* in its own TRIAGE section — unit `test_bucket_names_and_states`, `test_buckets_cmd_against_local_server`, smoke §10
- [x] **O5** Parameter discovery (`--params`, off by default): Arjun (its own wordlist, no wordlist decision) on ≤20 top-scored live endpoints, with `--rate-limit` and headers; results scored — real Arjun run against a local server (JSON format + header confirmed), unit `test_params_targets_and_scoring`, smoke §10. x8 not integrated (Rust build; Arjun covers the need)
- [x] **O6** LLM summary (`--llm-summary`, off by default): `SUMMARY.md` from TRIAGE.md only (secrets already redacted); local Ollama by default, Anthropic only with `LLM_PROVIDER=anthropic` + key and a warning; refuses to truncate; handles refusal/errors; a failure never breaks the run — unit `test_llm_request_and_parse`, `test_llm_refuses_to_truncate`, smoke §10. Not called against a live LLM here (no Ollama / API key on this machine)

## Phase 6 — UI/UX: report dashboard and terminal

Surfaces: `report.html` (rendered by `lib/analyze.py`, the browsable dashboard) and `recon.sh` terminal output (the live view during a scan).
Problems found before changes:
- report: flat page, raw count keys as stats (`interesting urls`, unordered), one global filter over every table, no hierarchy;
- report: next steps, evidence, IPs, CNAME, favicon pivots, screenshots, changes, data quality, wildcards, buckets and ASN notes exist in TRIAGE.md but not in the report;
- report performance: every table fully rendered at load (10k hosts = 10k DOM rows ×3 tables), sort comparator rebuilds link DOM nodes on every comparison, filter walks all rows of all tables on each keystroke, leads duplicated in the data blob;
- terminal: no position in the pipeline (`== probe`), warnings look like info, no end-of-run summary.

- [x] **U1** Report data contract: leads reference hosts by index (no duplication); add hints, evidence, IPs, CNAME, server, favicon, screenshot, interesting URLs (+category, live status), changes, data quality, wildcards, buckets, ASN ranges, tools, stage timings — unit test — **verified:** unit `test_report_data_contract`
- [x] **U2** Design system: CSS tokens (surface, line, text, accent, severity scale, spacing, radius, type scale), light + dark (system default, manual toggle remembered), monospace for technical values, tabular numbers, visible focus — screenshots light/dark — **verified:** screenshots light, dark and 390px mobile reviewed
- [x] **U3** Structure: sticky header (target, run meta), tab navigation with counts (Overview · Leads · Findings · Hosts · URLs · Changes · Run), hash-routed (back button, deep links), tabs rendered lazily on first open — browser test — **verified:** browser test: hosts tab absent from DOM until opened, hash deep links (`#findings`) load the tab
- [x] **U4** Overview dashboard: KPI strip, top leads with first reason, findings by kind, HTTP status distribution, top technologies, attention callout for skipped stages / data problems — browser test + screenshot — **verified:** browser test: overview bar click opens Findings with the facet applied; screenshots
- [x] **U5** Table component: precomputed search text + sort keys, per-table debounced search, facet chips with counts, sort indicators (`aria-sort`), pagination (100 rows/page), only the visible page in the DOM, empty and no-match states with "clear filters" — browser test with 20k hosts — **verified:** browser test on 16,683 hosts: 100 rows in DOM, tab open 73 ms, sort 50 ms, search 167 ms incl. 120 ms debounce, `aria-sort`, no-match + clear
- [x] **U6** Detail panel for leads/hosts: score breakdown, next steps, facts, evidence paths, favicon pivot queries, similar hosts, screenshot; keyboard (Enter opens, Esc closes, focus returned) — browser test — **verified:** browser test: Enter opens, Esc closes, focus returns to the row (bug found and fixed: the Enter keypress also clicked Close)
- [x] **U7** Feedback: copy buttons (target, queries, evidence) with toast, `/` focuses search, result counts "1–100 of N" — browser test — **verified:** browser test: `/` focuses search; page counts asserted
- [x] **U8** Terminal: `[i/n] stage` progress, done/failed with duration, colour only on a TTY and never with `NO_COLOR` or in `logs/run.log`, end-of-run summary with paths; stage timings to `raw/stages.jsonl` for the report — smoke + shellcheck — **verified:** smoke "stage timings recorded", "terminal progress + summary, run.log free of colour codes"; shellcheck clean. Colour on a real TTY not exercised here (no pty on this host)
- [x] **U9** Regression: all unit + smoke checks green; XSS payload inert in the browser; report self-contained — **verified:** `bash tests/run.sh` → 30 unit OK, shellcheck clean, all smoke checks; XSS title in the 20k fixture: no element, no alert

## Progress log

- **Tools verified for real** (built from source into a scratch dir, nothing installed on the system): subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei, notify, gowitness. Every flag `recon.sh` passes exists in each tool's `-h`. httpx/katana output was checked on a localhost server; dnsx on reserved/test domains (DNS only).
- **Bugs found by real-tool checks, fixed:**
  1. ProjectDiscovery tools read targets from a non-tty stdin and hang forever under cron or pipes → `exec </dev/null` before the stages.
  2. dnsx drops NXDOMAIN answers when `-a/-cname` are given → separate dangling-CNAME pass (`dnsleft` → CNAME query → `-rcode nxdomain` on targets → `dnsmerge`).
  3. Wildcard compare missed A+AAAA answers when the probe saw IPv4 only → per-family comparison.
  4. Python on Windows wrote CRLF into pipelines (`host\r`) → stdout forced to LF + UTF-8.
  5. `stage_list` returned a failing status for selections not ending in `analyze`, so `--only probe` exited silently → explicit `if`.
- **Not verifiable on this machine:** real jsluice (CGO/gcc), real gowitness screenshots (no Chrome), the installer's full Linux run, and a full scan against a live program (needs your authorised scope).
- **Final run:** `bash tests/run.sh` → 22 unit tests OK, shellcheck clean, 53/53 smoke checks, ALL CHECKS PASSED.
- **Phase 5:** O1/O4/O5/O6 implemented as opt-in flags; `bash tests/run.sh` → 29 unit tests OK, shellcheck clean, 63/63 smoke checks.
- **Phase 6 (UI/UX):** report template moved out of Python into `lib/report.html` (still rendered into one self-contained file). Browser checks were run with Edge via playwright-core from a scratch dir (not a project dependency); a 20k-host synthetic workspace renders an 8.7 MB report that loads in ~0.4 s.
