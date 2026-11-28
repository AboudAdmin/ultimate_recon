# Ultimate Recon — Improvement Roadmap

> A technical assessment of the current codebase (v2.0 `ultimate-recon.sh` and v3.x `ultimate-recon-v3.sh` + `lib/`) and a plan to turn it into a recon tool a working bug bounty hunter would use every day.
>
> Assessed at commit `88991ef` on 2026-11-28. Every claim about the code below cites a file and line. The bugs marked **[verified]** were reproduced by running the code, not inferred from reading it.

---

## 0. Executive summary

**Verdict:** The project has the right *ideas* (asset scoring, quick wins, diff mode, JS analysis, noise filtering) but almost none of them work as written, and the parts that do work give you about what a five-line shell one-liner does.

- **v3 (the version the README advertises) cannot run.** `lib/asset-metadata.sh:12` overwrites the main script's `SCRIPT_DIR`. Every later `source "$SCRIPT_DIR/lib/…"` then resolves to `lib/lib/…` and fails, so the recon engine, the report generator, the dashboard and the filters never load. **[verified]**
- **v2 runs, but its output is flat lists:** subdomains, live URLs (no status, title or tech), raw nuclei text, and an unfiltered Wayback dump. Nothing is ranked, grouped, diffed or explained.
- **About 40% of the code is presentation.** That covers two TUI dashboards, animations, countdowns, banners and "celebration" messages. Some of it is broken and some of it slows the scan with `sleep` calls.
- **The data layer is the root cause of most bugs.** JSON is built by string interpolation in Bash, deduplication is O(n²) through `grep`, and background subshells race on shared files.

**The plan in one paragraph:** keep Bash as a thin orchestrator for proven Go tools (subfinder, dnsx/puredns, httpx, katana, jsluice, nuclei). Have every tool emit JSON. Move *all* merging, scoring, clustering, diffing and reporting into one small analysis step. Then spend the effort where recon actually pays: accurate DNS (wildcard filtering), clustering hosts so you review one of each kind, explainable lead scoring, recon over time (alert on what is *new*), JS intelligence, and validated takeover candidates. Cut the dashboards, animations, custom cache and streaming layer.

The goal is not "more data". The goal is a short, ranked `TRIAGE.md` that tells you which ten things to open in Burp first, and why.

---

## 1. Phase 1 — Understanding the current project

### 1.1 Inventory

| File | Lines | Role | State |
|---|---:|---|---|
| `ultimate-recon.sh` | 1857 | v2.0: subfinder → httpx → nuclei → Wayback → HTML | **Runs**, with bugs |
| `ultimate-recon-v3.sh` | 498 | v3 entrypoint that loads `lib/*` | **Broken at load** |
| `lib/recon-engine.sh` | 328 | parallel enum, DNS filter, httpx, JS and API extraction | never loaded |
| `lib/asset-metadata.sh` | 253 | JSONL "asset DB", classification, confidence | loads, buggy |
| `lib/intelligence.sh` | 126 | scoring, quick wins, report template | partially dead |
| `lib/noise-filter.sh` | 112 | garbage subdomain filter, soft-404, normalisation | mostly dead, harmful |
| `lib/streaming.sh` | 190 | FIFO streaming, stream stats | mostly dead |
| `lib/caching.sh` | 236 | DNS/HTTP/cert cache | mostly dead |
| `lib/dashboard_v3.sh` | 170 | `tput` TUI | never loaded |
| `lib/reporting.sh` | 498 | Bootstrap/DataTables HTML report | never loaded, path bug |
| `install.sh` | 100 | apt + Go + tools | outdated |
| `examples.sh` | 95 | prints v2 examples | references v2 only |

### 1.2 What actually happens on a v2 run

1. `subfinder -d $DOMAIN` (default sources only, no `-all`) → `subdomains/all.txt`
2. `httpx -silent` → `subdomains/live.txt` (**URLs only**: no status, title, tech or IP)
3. `nuclei -l live.txt -severity critical,high,medium -rate-limit 150` against **every** live host with **every** template
4. A single `curl` to the Wayback CDX API with no timeout or pagination → `urls/wayback_all.txt`, then `grep -Ei "\?|\.php|\.aspx|\.jsp|\.json|\.api"` → `wayback_params.txt`
5. An HTML page that lists these files verbatim

That is the whole pipeline. There is no DNS resolution step, no wildcard handling, no scope enforcement, no deduplication beyond `sort -u`, and no prioritisation.

### 1.3 Confirmed bugs

#### v2 — `ultimate-recon.sh`

| # | Location | Bug | Consequence |
|---|---|---|---|
| B1 | `:788-801`, called at `:868` | `sanitize_domain` runs inside `$(…)`, so its `exit 1` only exits the subshell **[verified]** | An invalid domain doesn't stop the script. `DOMAIN` becomes the string `"Please provide a valid domain…"`, and the scan continues with it |
| B2 | `:702`, `:868` vs `:956` | `log_*` writes to `logs/scan.log` before `setup_directories` has created it | Errors during argument parsing are lost or written to whatever directory you ran from |
| B3 | `:395-418`, `:439-448` | The dashboard refresh loop runs in a background subshell, but `set_dashboard_phase` changes variables in the parent | The dashboard never shows the real phase. It also calls `clear` every 2 s while spinners and phase transitions write to the same terminal, which garbles the output |
| B4 | `:280,286,321,326` | `printf '%.0s$BOX_H'` uses single quotes **[verified]** | Borders print as the literal text `$BOX_H$BOX_H…` |
| B5 | `:1078-1087` | Nuclei runs all templates against every live host at 150 req/s, with no custom header and no scope check | High noise, a real risk of breaking program rules, and slow. A 3-second countdown (`:1073`) adds no value |
| B6 | `:1115` | Wayback is fetched with one `curl`: no `--max-time`, no pagination, no retry | Hangs or truncates on large targets. Images, fonts and CSS make up most of the output |
| B7 | `:1576`, `:1595`, `:1618` | Hostnames, nuclei lines and archived URLs are written into the HTML without escaping | A crafted archived URL or nuclei matcher output can inject script into the report you open in your browser |
| B8 | `:206`, `:1224` | `date -d` is GNU-only, and `grep -oP` (`:936`) is GNU/PCRE-only | Breaks on macOS/BSD. Duration silently becomes 0 |
| B9 | `:1145-1216`, `:1753` | File-locking helpers and `RESCAN_TARGET` are never used | Dead code. Menu option 6 does nothing |
| B10 | `:524`, `:453-497`, `:616`, `:1817` | `transition_delay`, phase animations, countdown and `sleep 2` | Adds wall-clock time and sends noise to stdout, which breaks piping and CI |

#### v3 — `ultimate-recon-v3.sh` + `lib/`

| # | Location | Bug | Consequence |
|---|---|---|---|
| C1 | `lib/asset-metadata.sh:12`, `lib/recon-engine.sh:10`, main `:287-294` | Library files reassign `SCRIPT_DIR` **[verified]** | 6 of 8 modules fail to load, and `parallel_subdomain_discovery: command not found`. **v3 cannot complete a scan** |
| C2 | `lib/recon-engine.sh:80-91` | The pipeline continues as soon as more than 10 subdomains exist | Probing starts on a partial, timing-dependent set. Results differ from run to run |
| C3 | `lib/recon-engine.sh:97-106` vs `:118` | A background job later overwrites `subdomains/all.txt` with the unfiltered full list, while foreground stages are reading it | Race condition. Filtering is undone, and the file's contents depend on timing |
| C4 | main `:333-375` | Diff mode compares the *partial* early set from C2 with the previous run, and on "no change" calls `exit 0` without stopping the dashboard | False "no new assets", an orphaned dashboard process, and a broken history (`prev.txt` is replaced) |
| C5 | `lib/noise-filter.sh:471-493` | Substring blacklist (`ptr`, `record`, `mapping`, `azure`, …) **[verified]** | Drops real assets: `recordings.target.com`, `azure-sso.target.com`, `mapping.target.com`. If the target's own name contains a pattern, *everything* is dropped |
| C6 | `lib/recon-engine.sh:142-149`, `lib/caching.sh:505` | DNS is checked one name at a time with `host`, keeping only `has address` | Very slow with thousands of names, drops IPv6-only hosts, has no wildcard detection, and `host` isn't installed by `install.sh` |
| C7 | `lib/asset-metadata.sh:132-135` | Deduplication runs `grep` over the whole DB for every insert | O(n²). Gets slow after a few thousand assets |
| C8 | `lib/asset-metadata.sh:157-159` | JSON is built by string interpolation | Any URL with `"` or `\` produces invalid JSONL, and then `jq -s` in the report fails completely |
| C9 | `lib/streaming.sh:296` | `stream_result` always passes `"[]"` for tech, and title is never stored | Tech charts and title columns are always empty. `score_asset` (`asset-metadata.sh:146`) is called with an empty title, so title rules never fire |
| C10 | main `:229` + `:480`, `lib/reporting.sh:11` | The script `cd`s into `OUTPUT_DIR`, then writes `"$OUTPUT_DIR/report.html"` | The report path becomes `recon_x/recon_x/report.html`, so writing fails for any relative output dir |
| C11 | `lib/reporting.sh` (`const rawData = ${json_data}` and the template literals for `href`/title) | Raw JSON goes into `<script>`, and values go into HTML without escaping | `</script>` in any URL breaks out of the script, and titles are rendered as HTML (stored XSS in your own report) |
| C12 | `lib/recon-engine.sh:207`, `:219` | The JS regex requires `.js"` exactly, and relative paths are joined as `${url}/${path}` | Misses `app.js?v=123` and modules. Relative paths produce wrong URLs |
| C13 | `lib/recon-engine.sh:271`, `:276-277` | API extraction only looks for 4 prefixes and attributes each endpoint to the **JS file's host** | Endpoints found in JS served from a CDN are attached to the CDN, not to the application that uses them |
| C14 | `lib/intelligence.sh:403-419` | "Quick wins" grep `assets.jsonl` for `.env`, redirects and takeovers, but v3 never collects archived URLs, and the takeover check looks for `herokuapp` inside the *target's own URL* | The report always comes out empty or meaningless. The takeover check can never match |
| C15 | `lib/dashboard_v3.sh:9`, `:80-85` | Runs `jq` 3× over the whole DB every 0.2 s. The subdomain count filters on `.source contains("subdomain")`, which no record has | Burns CPU during the scan, and the counter is always 0 |
| C16 | main `:440` | Nuclei input is "high value" assets, which include JS files and extracted API paths | Wasted requests, and some of those URLs may be out of scope |
| C17 | `install.sh:14`, `:58` | `dNC` typo; Go pinned to 1.21.6; installs `waybackurls`/`anew`/`notify`, which nothing uses; doesn't install `assetfinder`/`amass`/`findomain`/`host`, which v3 uses | A fresh install doesn't match what the code expects. Current ProjectDiscovery tools need a newer Go |
| C18 | `README.md` | Claims soft-404 detection, CSV export, tags and title columns | None of these are implemented (`is_soft_404` has 0 callers) |

#### Dead code (0 callers, verified with grep)

`is_soft_404`, `normalize_url`, `filter_subdomains`, `generate_report_template`, `cache_cert_info`, `get_http_title`, `get_http_status`, `cache_tech_stack`, `stream_monitor_file`, `stream_unique`, `parallel_stream`, `NOISE_PATTERNS`, `safe_append_line`/`acquire_file_lock`, and `update_dashboard_incremental`, which is checked for but never defined. Also duplicated lines: `FAST_MODE=true` (v3 `:45-46`) and `init_streaming` (v3 `:298-299`).

### 1.4 Structural weaknesses (beyond individual bugs)

1. **Two divergent products.** v2 works and v3 doesn't, and they share no code. The README documents v3 while `examples.sh` documents v2.
2. **No scope model.** There is no way to say "in scope: `*.target.com` except `corp.target.com`". In bug bounty this is a hard requirement. Out-of-scope testing gets you banned.
3. **No politeness controls.** There is no global rate limit, no identifying header (`X-Bug-Bounty: <handle>`, which many programs require), and no per-stage concurrency settings.
4. **Bash used as a data-processing language.** Most bugs (C3, C7, C8, C9, C11) come from manipulating JSON, sets and HTML in shell.
5. **No resume or idempotency.** A crash at stage 4 means rerunning stages 1–3. v2's "interactive mode" lets you run single phases, but it is a menu that blocks automation.
6. **Output designed for show, not for work.** The stat cards count items. A hunter needs a ranked list with reasons and a suggested next step.
7. **No tests, no shellcheck, no fixtures.** C1 would have been caught by running the script once.

### 1.5 Output quality evaluation

Judged as a hunter: *does the output tell me where to spend the next hour?*

| Output | Useful? | Why |
|---|---|---|
| `subdomains/all.txt` | Partly | Unresolved and unfiltered. It includes wildcard junk and dead names, and comes from one passive source with default settings |
| `subdomains/live.txt` | Weak | URLs only. I still have to re-probe to learn status, title, tech, redirects and CDN |
| `nuclei/results.txt` | Low signal | A spray of every template. On large scopes this is mostly duplicates and low-impact matches that everyone else also has |
| `urls/wayback_all.txt` | Low | Raw and unnormalised, mostly static assets, with no liveness check |
| `urls/wayback_params.txt` | Weak | The regex also matches every `.json` and `.php`. Thousands of lines, not grouped by parameter or path |
| `report.html` (v2) | Cosmetic | Re-renders the same lists. Nothing is ranked, grouped or diffed |
| v3 report / quick wins / scoring | None | Doesn't run (C1). Even when loaded, its inputs are empty (C9, C14) |

**Bottom line:** today's output has no advantage over `subfinder | httpx | nuclei`. Section 3 explains how the tool gets one.

---

## 2. Phase 2 — Research: what makes recon valuable in 2026

The research covered hunter write-ups, platform blogs (Bugcrowd, YesWeHack, Intigriti), tool documentation (ProjectDiscovery, Bishop Fox, puredns), and comparable frameworks (BBOT, reNgine, Osmedeus, reconFTW). The conclusions below are the ones that changed the plan.

1. **Decisions are the bottleneck, not data collection.** A widely shared 2026 article argues that hunters automate the wrong layer. Public programs get hit by hundreds of hunters running the *same* subfinder → httpx → nuclei pipeline within hours of launch, so a stock pipeline produces duplicates. The leverage is in *deciding* what to look at. → This roadmap is built around **prioritisation and explanation**, not more sources.
2. **Recon over time beats one-shot recon.** Bugcrowd's "recon over time" guidance and many hunter pipelines (`anew` + `notify` on a cron) all do the same thing: re-run on a schedule, diff the results, and alert only on new assets. New hosts are the least-tested surface, and you see them first. → **Diff/monitor mode is a high-impact feature.** v3's diff idea was right; the implementation was wrong.
3. **Accurate DNS comes first.** puredns validates answers against trusted resolvers and filters wildcard responses. Without that, brute-force and permutation results are mostly false. dnsx gives fast multi-record resolution. → Add **resolve + wildcard-filter** before anything touches HTTP.
4. **Cluster before you review.** Praetorian reported roughly a **75× reduction** in screenshots to review after grouping by perceptual hash. Favicon-hash grouping (favfreak, favirecon) clusters hosts by stack or owner, with the caveat that a shared hash is a hint, not proof. → **Group hosts by response fingerprint** and review one representative per cluster. This is the single biggest noise reducer available.
5. **Parse JavaScript; don't just grep it.** jsluice (Bishop Fox) uses a real parser to pull URLs, paths, parameters and secrets with their surrounding context. Regex tools miss much of that and produce more junk. Katana's `-jc` and `-headless` modes find *different* endpoints. → Use **katana for collection and jsluice for extraction**, and deduplicate JS by content hash.
6. **Validate takeover candidates.** OWASP WSTG and HackerOne's takeover guide both describe the same flow: enumerate, fingerprint, then validate manually. Censys treats only **NXDOMAIN** on the CNAME target as dangling, because SERVFAIL is often transient. Subzy and nuclei's takeover templates have *different* fingerprint sets. Wildcard DNS produces false positives. → **Check the CNAME chain and NXDOMAIN first, then match fingerprints**, and label results "candidate" rather than "vulnerable".
7. **Run nuclei by technology, not as a spray.** Nuclei's `-as` mode maps Wappalyzer-detected technology to template tags. Practitioners report that filtering by tech first "reduces noise dramatically and increases finding density". Nuclei supports `-rl`/`-rlm` and `-H` for program-mandated headers. → Make nuclei **opt-in, tech-targeted, run on cluster representatives, with info severity off by default**.
8. **Merge and normalise URL sources.** gau, waymore and urlfinder overlap but use different source mixes. urlfinder emits JSONL tagged with the source. The standard practice is to merge, deduplicate or normalise (uro/urldedupe), and *then* probe only the survivors. → Collect from 1–2 passive sources, **normalise aggressively**, and probe only the interesting subset.
9. **Automate scope.** bbscope and the bounty-targets-data dumps extract in-scope and out-of-scope assets from H1, Bugcrowd, Intigriti and YesWeHack. Program scope tables are inconsistent, so treat parsing as an aid, not an authority. → **A scope file is mandatory**. Importing it from a platform is optional.
10. **Lessons from the frameworks.** BBOT's strength is recursion: new data triggers new modules. reNgine and Osmedeus add databases, web UIs and distributed workers. That is a lot of operational weight for a solo hunter. → **Borrow the ideas** (a structured event store, profiles, recursion limited to "new subdomain from JS or TLS goes back into resolution") **and skip the platform weight** (web UI, database server, distributed workers).

---

## 3. Phase 3 — The plan

### 3.1 Design principles

1. **Signal density over volume.** Every output line should earn its place. If a section of the report is rarely acted on, cut it.
2. **Explain every ranking.** A score without reasons is noise. Every lead carries `reasons: ["401 on /admin", "Jenkins detected", "new since last run"]`.
3. **Scope is enforced at every stage boundary,** not just at the input.
4. **Polite by default.** There is a global rate limit and an identifying header. Active stages are opt-in through profiles.
5. **Use existing tools; build only the glue.** The value of this project is orchestration, correlation, prioritisation and diffing. Reimplementing DNS or HTTP clients in Bash is not.
6. **Resumable and scriptable.** Every stage is idempotent, can be skipped with a flag, and writes a completion marker. No interactive menus, and no animations on stdout.
7. **One product.** One entrypoint, one data model, one report.

### 3.2 Target architecture

```
recon.sh  (Bash orchestrator: flags, profile, stage runner, resume markers)
  │
  ├─ 0 scope      scope.txt (+include/exclude) → every stage filters through it
  ├─ 1 passive    subfinder -all (+ crt.sh fallback)            → raw/subs.txt
  ├─ 2 resolve    dnsx / puredns (trusted resolvers, wildcard)   → dns.jsonl  (A/AAAA/CNAME)
  ├─ 3 expand*    alterx (bounded) → resolve again               → dns.jsonl  (append)
  ├─ 4 probe      httpx -json (status,title,tech,cdn,favicon,hash,location) → http.jsonl
  ├─ 5 urls       urlfinder/gau + katana -jc on cluster reps     → urls.jsonl
  ├─ 6 js         download unique JS (by hash) → jsluice urls/secrets → js.jsonl
  ├─ 7 checks*    takeover (CNAME NXDOMAIN + fingerprint), nuclei -as on reps → findings.jsonl
  │
  └─ analyze      ONE program: merge → cluster → score → diff vs state/ → outputs
                    ├─ TRIAGE.md      (top leads, reasons, next manual step)
                    ├─ hosts.csv      (one row per host, cluster id, score)
                    ├─ new.md         (only what changed since last run)
                    ├─ report.html    (self-contained, escaped, no CDN)
                    └─ notify hook    (new high-signal items only)

  * = opt-in or "deep" profile
```

**Key decision: what runs the analysis step.** Recommendation: **one Python 3 script that uses only the standard library** (`json`, `csv`, `html`, `hashlib`, `sqlite3` optional). Reasons:

- It removes the whole bug class behind C3, C7, C8, C9 and C11 (string-built JSON, O(n²) dedupe, unescaped HTML, races).
- Python 3 is already present on every Kali/Ubuntu box, so there is nothing to install.
- Clustering, scoring and diffing are about 300–500 readable lines in Python and would be fragile in Bash/jq.

Alternative: stay pure Bash + `jq`. That works for merge and diff, but clustering, scoring and HTML escaping in jq are hard to maintain. **This is the one decision you should make before implementation starts** (see §7).

### 3.3 Data model (replaces `assets.jsonl` + `.index/` + `cache/`)

Every tool writes its own native JSONL. The analysis step joins them by `host`/`url`. Persistent state per target:

```
recon_target.com/
├── scope.txt                 # input: in/out of scope
├── raw/                      # untouched tool output (debuggable, re-analyzable)
│   ├── subs.txt  dns.jsonl  http.jsonl  urls.jsonl  js.jsonl  findings.jsonl
├── state/
│   ├── seen_hosts.txt        # sorted; diff base for "new"
│   ├── seen_urls.txt
│   └── runs.jsonl            # one line per run: time, counts, tool versions, profile
├── .done/                    # stage completion markers → resume
├── TRIAGE.md                 # ← the file you open first
├── new.md
├── hosts.csv
├── report.html
└── logs/run.log
```

Keeping `raw/` intact means the analysis can be re-run (`recon.sh --analyze-only`) after a scoring rule changes, without sending a single packet.

### 3.4 What to improve

| Area | Now | Improved |
|---|---|---|
| Subdomain collection | subfinder with default sources (v2); unrunnable multi-source (v3) | `subfinder -all` with provider API keys (by far the biggest coverage gain per unit of effort), crt.sh as a fallback, results passed through scope |
| Live detection | `httpx -silent` URLs only, or sequential `host` lookups | dnsx/puredns resolution first, then `httpx -json` with status, title, tech, web server, CDN, content length, body hash, favicon hash and redirect location |
| URL intel | One unbounded Wayback curl, then a crude regex | 1–2 passive sources with timeouts, normalisation, categorisation (params, sensitive extensions, API-like paths, docs), liveness check on the interesting subset only |
| JS analysis | regex on `.js"`, 4 API prefixes, wrong host attribution | katana `-jc` collection, deduplication by content hash, jsluice URLs and secrets, endpoints attributed to the **page host** that loaded the script |
| Scoring | Hard-coded type score, mostly empty inputs | Rule table with weights and **reasons**, inputs from real httpx/jsluice data (§3.7) |
| Diff | Partial set, destructive file moves | Append-only `state/seen_*`. "New" means not in state. History is never overwritten |
| Nuclei | Every template on every host, or on JS URLs | Opt-in, `-as`/tech tags, cluster representatives only, `-rl` and `-H` from config, `-es info` |
| Report | Stat cards and raw lists, CDN dependencies, XSS | `TRIAGE.md` first. HTML is self-contained and escaped, with sort and filter on hosts and leads |
| UX | Banner, animation, countdown, interactive menu | One-line stage progress on stderr, clean files, `--only/--skip/--resume/--profile` flags |

### 3.5 What to add

Only items with a concrete payoff. §4 prioritises them.

- **Scope file and enforcement**, plus optional bbscope import.
- **Wildcard-aware resolution** using trusted resolvers.
- **Host clustering** by `(status, title, body-hash, favicon)`. Review one representative per cluster.
- **Explainable lead scoring** and `TRIAGE.md`.
- **Recon-over-time state** with a `new.md` output and a notify hook.
- **Validated takeover candidates**: CNAME → NXDOMAIN → provider fingerprint.
- **JS intelligence** with jsluice, including secrets marked *unverified*.
- **Profiles**: `passive`, `standard` (default), `deep`.
- **Global politeness config**: rate limit, header, user agent, concurrency.
- **Resume markers** and `--analyze-only`.
- **Tests**: shellcheck, plus a fixtures-based test of the analysis step.

### 3.6 What to remove or simplify

Do not delete it yet: move it to `legacy/` once the new entrypoint reaches parity (§5, M4). This list is what the new tool *won't* carry forward.

| Remove | Why |
|---|---|
| Both TUI dashboards (`ultimate-recon.sh:56-448`, `lib/dashboard_v3.sh`) | Broken (B3, C15), fight with the logs, and burn CPU. A one-line status per stage on stderr carries the same information |
| Animations, countdowns, celebration messages, random closings, ASCII art (`:450-674`, `:591-627`, `:1682-1690`) | They add wall-clock time and pollute stdout. One version line is enough |
| Interactive menu (`:1697-1766`) | Blocks automation and cron. Option 6 does nothing. Replace with `--only`/`--skip` |
| `lib/streaming.sh` (FIFOs, `parallel_stream`, `stream_*`) | Mostly dead. Real "streaming" comes from tools writing JSONL as they go |
| `lib/caching.sh` | Caches `host` lookups and pages that nothing reads. Resume markers plus `raw/` give the real benefit (no re-running finished stages) |
| `lib/noise-filter.sh` substring blacklists | Actively harmful (C5). Noise reduction moves to wildcard filtering, CDN tagging and clustering, which are evidence-based rather than name-based |
| File-locking helpers (`:1145-1216`) | Unused. The new design has no concurrent writers to one file |
| `generate_report_template` | A template with no content. Platforms provide their own report forms |
| CDN-loaded Bootstrap/jQuery/DataTables/Chart.js in the report | Breaks offline and leaks that you're viewing a report. Charts of "asset types" don't drive decisions |
| "Confidence" field (`calculate_confidence`) | It just restates the status code. Replace it with scoring reasons |

**Keep and evolve:** v2's linear phase order (it works), argument parsing and validation (fixed), tool checks with install hints, the *concepts* behind scoring, quick wins, diff and JS/API extraction, and `install.sh` (updated).

### 3.7 Reducing noise and improving finding quality

Noise is removed in layers, cheapest first. Each layer is evidence-based.

1. **Scope filter.** Out-of-scope names never enter the pipeline.
2. **Wildcard filter.** Names that only resolve because of `*.target.com` are dropped, with the wildcard noted once.
3. **CDN/WAF tagging (not dropping).** Hosts behind Cloudflare or Akamai are tagged, so port scans skip their IPs. They stay in the HTTP layer.
4. **Clustering.** 400 hosts returning the same "Default Parking Page" become one cluster of 400, and you see it once.
5. **URL normalisation.** `/item?id=1` … `/item?id=9999` becomes one entry with parameter `id`. Static extensions are dropped.
6. **Scored ranking with a cut-off.** `TRIAGE.md` shows the top N (default 25). Everything else stays in `hosts.csv`.

**Scoring: a transparent rule table**, kept in one place and easy to tune:

| Signal (from data actually collected) | Weight | Reason string shown |
|---|---:|---|
| New since last run | +30 | `new since <date>` |
| Takeover candidate (CNAME → NXDOMAIN + provider fingerprint) | +50 | `dangling CNAME → <target>` |
| Title/tech matches admin/CI/observability (Jenkins, Grafana, Kibana, Argo, phpMyAdmin, …) | +25 | `<tech> exposed` |
| 401/403 on a host in a cluster of size 1 | +15 | `auth wall on unique host` |
| API docs reachable (Swagger/OpenAPI/GraphQL introspection page) | +25 | `API docs at <path>` |
| Non-production naming *and* unique cluster (`dev`, `staging`, `uat`, `internal`) | +15 | `non-prod environment` |
| JS reveals endpoints on this host not seen in crawl/archive | +10 per 10 | `<n> hidden endpoints from JS` |
| jsluice secret pattern in JS served by this host | +20 | `possible <kind> key (unverified)` |
| Directory listing / default install page | +15 | `directory listing` |
| Nuclei medium+ (tech-targeted) | +20/+35 | `<template-id>` |
| Member of a large cluster (≥20 identical) | −20 | `1 of <n> identical hosts` |
| Parked, third-party SaaS landing page, or CDN default error | −30 | `parked/3rd-party` |

Example `TRIAGE.md` entry, which is the format the whole tool works toward:

```markdown
## 1. jenkins-old.staging.target.com   score 85   🆕 new since 2026-11-21
- Jenkins 2.346 (title: "Dashboard [Jenkins]"), 200 OK, not behind CDN
- non-prod environment · unique cluster
- Next: check anonymous read (/script, /asynchPeople/), version CVEs
- Evidence: raw/http.jsonl#L231
```

### 3.8 Making results actionable

- **One file to start with.** `TRIAGE.md` is ranked, short, and gives a *next manual step* per lead type. Those hints live in a small lookup table (Jenkins → `/script`, GraphQL → introspection, S3 → listing/ACL, and so on).
- **`new.md` for monitoring runs.** Only the deltas, so a daily cron produces a 5-line message, not a 5,000-line file.
- **Links back to evidence.** Each lead points at its raw JSONL line, so you can always check why it scored the way it did.
- **Machine-friendly exports.** `hosts.csv` and `urls-interesting.txt` feed directly into Burp, ffuf and nuclei.

### 3.9 Performance and usability

- **Remove artificial waits.** Banner, transitions, countdown and `sleep 2` add a few seconds per run and break piping.
- **Batch, don't loop.** Replace per-line `curl`/`host`/`jq`/`md5sum` subprocesses (`recon-engine.sh:142-174`, `:201-237`; `asset-metadata.sh:132`) with tools that take a list (`dnsx -l`, `httpx -l`, `katana -list`). This is the biggest speedup on large scopes, often 10–100× on the DNS stage alone.
- **Probe less.** Clustering lets katana, screenshots and nuclei run on representatives only. On scopes with large parked or SaaS clusters, this cuts active requests by an order of magnitude.
- **Bounded concurrency from one config.** `RATE`, `THREADS` and `HEADER` are applied to every active tool.
- **Resume.** `.done/<stage>` markers let `--resume` continue after a crash, and `--analyze-only` re-ranks without network traffic.
- **Platform.** Target Linux and WSL explicitly. Remove GNU-only constructs where it's cheap (`date -d` → epoch seconds from `date +%s` at start), and document the rest. You're developing on Windows, so run and test it under WSL.
- **Help that matches reality.** README, `--help` and `examples.sh` should come from the same flags.

### 3.10 What makes this better than an ordinary recon tool

An ordinary tool answers *"what exists?"*. This one should answer *"what should I test first, and why, and what changed since yesterday?"* Concretely:

1. **Ranked, explained leads** instead of lists. No mainstream one-liner pipeline does this.
2. **Clustering**, so a 2,000-host scope becomes perhaps 60 distinct things to look at.
3. **Diff-first monitoring**, so you reach new assets before the crowd that re-runs the same pipeline.
4. **Validated candidates, not raw matches**, for takeovers and secrets, reducing the false-positive reports that hurt your reputation with triagers.
5. **Scope and politeness built in**, so the tool is safe to run on a cron without supervision.
6. **Small and auditable.** One orchestrator and one analysis script. No database server, web UI or distributed workers to maintain (the weight that makes reNgine and Osmedeus heavy for a solo hunter).

---

## 4. Phase 4 — Prioritised roadmap

Complexity: **S** ≈ under a day · **M** ≈ 1–3 days · **L** ≈ about a week (one developer, familiar with the tools).

### P0 — Foundations (prerequisite; without these nothing else is trustworthy)

| # | Item | Real value | Complexity | Impact |
|---|---|---|---|---|
| P0.1 | **Single entrypoint `recon.sh` with a stage runner** (`--only/--skip/--resume/--profile`), no interactive menu, no animations. v2 and v3 stay untouched until parity | One product, scriptable, cron-safe. Fixes B1–B4, B10 and C1 by construction | M | Critical |
| P0.2 | **Scope file and enforcement** at every stage boundary (wildcards and exclusions) | Prevents out-of-scope testing, which is a ban risk. Required for unattended runs | S | Critical |
| P0.3 | **Politeness config**: global rate limit, `-H "X-Bug-Bounty: <handle>"`, user agent and concurrency passed to every active tool | Complies with common program rules. Fixes B5 | S | Critical |
| P0.4 | **Structured data path**: every tool writes JSONL to `raw/`, and one analysis step does all merging and escaping | Removes C3, C7, C8, C9 and C11 as a class, and enables everything in P1 | M | Critical |
| P0.5 | **Smoke test plus shellcheck**: run against a fixture or a domain you own, and assert that the key files exist and are valid JSON | C1 would never have shipped | S | High |

### P1 — High-impact improvements

| # | Item | Real value | Complexity | Impact |
|---|---|---|---|---|
| H1 | **Resolution with wildcard filtering** (dnsx, or puredns with trusted resolvers). Keep A/AAAA/CNAME | Removes false hosts before any HTTP request. Supplies the CNAME data takeover checks need. Fixes C5 and C6 | S | High: everything downstream gets cleaner |
| H2 | **Rich httpx probe plus clustering** (status, title, tech, CDN, body hash, favicon hash, location → cluster id) | The biggest noise reduction available (~75× in Praetorian's screenshot case). Makes every later active stage cheaper | M | Very high |
| H3 | **Explainable scoring and `TRIAGE.md`** (rule table §3.7, top-N, next-step hints, evidence links) | Turns data into decisions. This is the feature that sets the tool apart | M | Very high |
| H4 | **Recon over time**: `state/` seen sets, `new.md`, `--notify` hook (`notify` or webhook) on new high-signal only | You reach new assets first. Makes cron monitoring useful instead of spammy. Replaces broken C4 | M | Very high for repeat targets |
| H5 | **JS intelligence**: katana `-jc` on representatives, deduplicate JS by hash, jsluice URLs and secrets, attribute endpoints to the page host, feed new subdomains back into H1 (one level of recursion) | Hidden endpoints and leaked keys are among the most consistent recon-to-bounty paths. Fixes C12 and C13 | M | High |
| H6 | **Validated takeover candidates**: CNAME chain → NXDOMAIN on target → provider fingerprint (nuclei `http/takeovers` + a small known-provider list). Labelled *candidate* | High-payout bug class with a low false-positive rate when checked this way. Replaces impossible C14 | S–M | High |
| H7 | **URL intelligence**: 1–2 passive sources (urlfinder/gau) with timeouts → normalise (strip static files, collapse parameter values) → categorise (params, sensitive extensions such as `.bak .env .sql .zip`, API-like paths, docs) → liveness check of the interesting subset only | Turns 500k archived URLs into ~200 worth a look. Fixes B6 | M | High |

### P2 — Important improvements

| # | Item | Real value | Complexity | Impact |
|---|---|---|---|---|
| I1 | **Targeted nuclei** (opt-in): `-as` or tech-tag mapping, cluster representatives only, `-es info`, honours P0.3 | Keeps the useful part of nuclei, cuts duplicates and request volume. Fixes B5 and C16 | S | Medium–high |
| I2 | **Profiles**: `passive` (no requests to target), `standard` (default: resolve, probe, crawl reps, takeover), `deep` (+permutations, ports, nuclei, screenshots) | One flag fits program rules and time budget | S | Medium |
| I3 | **Bounded permutations** (alterx on resolved names → resolve with wildcard filter). Cap candidate count. `deep` only | Finds `api-v2-staging`-style hosts passive sources miss. Bounded to avoid resolver abuse | S | Medium |
| I4 | **Self-contained HTML report**: inline CSS/JS, everything escaped, sortable leads/hosts tables, cluster drill-down. Generated by the analysis step | A browsable view for large scopes, works offline. Fixes B7, C10 and C11 | M | Medium |
| I5 | **Provider API key setup guidance and check** (subfinder `provider-config.yaml`): warn when no keys are configured | API keys are the largest passive-coverage lever, and most users never set them | S | Medium–high |
| I6 | **Installer refresh**: current Go, only the tools actually used, `pdtm` for ProjectDiscovery tools, version print. Fixes C17 | A fresh install works first time | S | Medium |
| I7 | **Non-standard web ports** (naabu top web ports on non-CDN IPs only → httpx) | Admin consoles on :8080/:8443/:9000 are a classic high-value find. CDN filtering keeps it cheap | S–M | Medium |
| I8 | **Screenshots of cluster representatives only** (gowitness), linked from `TRIAGE.md` and the report | Visual triage of 60 shots instead of 2,000 | S | Medium |
| I9 | **README/help rewrite** to match real behaviour (fixes C18). Includes an "ethics and scope" note | Trust and onboarding | S | Medium |

### P3 — Optional (only if a real need appears)

| # | Item | Value / caveat | Complexity |
|---|---|---|---|
| O1 | ASN / IP-range expansion (asnmap → reverse DNS / TLS SANs via tlsx) | Useful for wide "any asset owned by X" programs. Many programs are domain-scoped, so it's off by default and gated by scope | M |
| O2 | Scope import from platforms (bbscope / bounty-targets-data) | Saves typing. Scope tables are inconsistent, so always review before running | S |
| O3 | Favicon-hash pivot (Shodan/FOFA query generation) | Finds origin IPs and sibling hosts. Needs API keys. A shared hash is a hint, not proof | S |
| O4 | Cloud storage enumeration (bucket name permutations) | Occasional high-impact finds. Noisy; keep it opt-in | M |
| O5 | Parameter discovery (x8/arjun) on top-scored endpoints only | Good input for manual testing. Expensive, so never run it on the whole surface | S |
| O6 | LLM summary of `TRIAGE.md` | Low value over a well-designed rule table. Risk of sending target data to a third party. **Not recommended** unless it runs locally | M |

### Explicit non-goals

These were considered and rejected for now, because they add weight without adding findings for a solo hunter:

- Web UI, database server, distributed workers, Docker orchestration (reNgine/Osmedeus territory)
- Automatic exploitation or automatic secret validation against live third-party APIs (program-policy risk: validate manually, harmlessly)
- Running every enumeration tool available (amass + assetfinder + findomain + …). Subfinder with API keys, plus crt.sh, covers most of the value. More sources mostly add duplicates and runtime
- Real-time TUI dashboards

---

## 5. Implementation sequence

Each milestone leaves the tool usable. v2 and v3 stay untouched and runnable until M4.

| Milestone | Contents | Exit criterion |
|---|---|---|
| **M1: Correct and safe** | P0.1–P0.5, H1, basic httpx JSON | `recon.sh -d owned.example --profile standard` completes, respects scope and rate limits, and writes valid `raw/*.jsonl` |
| **M2: Signal** | H2, H3, H6, I5 | `TRIAGE.md` with clustered, scored, explained leads. Takeover candidates validated |
| **M3: Depth and time** | H4, H5, H7, I1, I2 | Second run produces a correct `new.md`. JS and URL intelligence feed the scores |
| **M4: Polish and parity** | I3, I4, I6–I9. Move v2/v3 to `legacy/` | README/help match behaviour. Fresh install works. Legacy scripts kept for reference |
| **Later** | P3 items as needed | — |

### How to know it's working

Track these per run in `state/runs.jsonl`:

- **Leads reviewed vs. leads worth it.** Keep a quick personal note. If fewer than 30% of the top 10 are worth opening, tune the weights.
- **Distinct clusters / live hosts.** Shows how much review work clustering saves.
- **Requests sent per stage.** Should drop as clustering and targeting improve.
- **Time to first useful lead.** Matters more than total runtime.
- **New assets per monitoring run,** and how often they become findings.

---

## 6. Risk notes

- **Legal and program rules.** Active stages (probing, crawling, nuclei, permutations, ports) send traffic to the target. The tool should refuse active stages without a scope file, and the README should say so plainly.
- **Secrets.** Treat jsluice hits as *unverified*. Never auto-validate keys against third-party services. Store `raw/` with care, because it may contain live credentials.
- **Resolver use.** Mass resolution and permutations can be abusive to public resolvers. Use a maintained resolver list and keep candidate counts bounded.

---

## 7. Decisions needed from you before implementation

1. **Analysis layer language:** Python 3 stdlib (recommended, §3.2) or pure Bash + jq.
2. **Entrypoint name and legacy handling:** new `recon.sh`, with v2/v3 kept as-is and moved to `legacy/` at M4 (recommended), or evolve v2 in place.
3. **Default profile:** `standard` (resolve, probe, crawl reps, takeover; no nuclei) is recommended as the safest useful default.

---

## Sources

- Medium (R.H. Rizvi), [Everyone Is Automating Bug Bounty Recon in 2026 — Almost Nobody Is Automating the Right Things](https://medium.com/@R.H_Rizvi/everyone-is-automating-bug-bounty-recon-in-2026-almost-nobody-is-automating-the-right-things-feafb1b500f2)
- Bugcrowd, [Implementing recon over time](https://www.bugcrowd.com/resources/levelup/implementing-recon-over-time/)
- Medium, [How I Built an Automated Recon Pipeline for Bug Bounty Hunting](https://medium.com/@atnoforcybersecurity/how-i-built-an-automated-recon-pipeline-for-bug-bounty-hunting-bed3cb545317)
- Intigriti, [7 overlooked recon techniques](https://www.intigriti.com/researchers/blog/hacking-tools/7-overlooked-recon-techniques-to-find-more-vulnerabilities)
- YesWeHack, [Recon series recap](https://www.yeswehack.com/learn-bug-bounty/recon-series-recap-reconnaissance-footprinting) and [Wayback / web-archive recon](https://www.yeswehack.com/learn-bug-bounty/recon-wayback-machine-web-archive)
- YesWeHack, [How LLMs are changing bug bounty: interview with Aituglo](https://www.yeswehack.com/community/llms-bug-bounty-interview-aituglo)
- d3mondev, [puredns](https://www.GitHub.com/d3mondev/puredns); sidxparab, [DNS bruteforcing guide](https://sidxparab.gitbook.io/subdomain-enumeration-guide/active-enumeration/dns-bruteforcing)
- ProjectDiscovery, [dnsx](https://github.com/projectdiscovery/dnsx), [katana](https://github.com/projectdiscovery/katana), [open-source tools docs](https://docs.projectdiscovery.io/opensource/), [Ultimate Nuclei guide](https://projectdiscovery.io/blog/ultimate-nuclei-guide), [Running nuclei](https://docs.projectdiscovery.io/tools/nuclei/running)
- Thunderbit, [Katana review: `-jc` and `-headless` find different endpoints](https://thunderbit.com/blog/katana-review)
- Bishop Fox, [jsluice technical deep dive](https://bishopfox.com/blog/jsluice-javascript-technical-deep-dive) and [On favicons](https://bishopfox.com/blog/on-favicons-from-browser-icons-to-attack-surface-intelligence)
- OWASP WSTG, [Test for subdomain takeover](https://owasp.org/www-project-web-security-testing-guide/latest/4-Web_Application_Security_Testing/02-Configuration_and_Deployment_Management_Testing/10-Test_for_Subdomain_Takeover); HackerOne, [A guide to subdomain takeovers 2.0](https://www.hackerone.com/community/guide-subdomain-takeovers); Censys, [Dangling DNS risks](https://docs.censys.com/docs/asm-dangling-dns-risks); Trickest, [Subdomain takeover scanner](https://trickest.com/library/subdomain-takeover-scanner)
- Praetorian, [Screenshotting in Chariot](https://praetorian.com/blog/screenshotting-in-chariot); SANS ISC, [Automating the favicon.ico method](https://isc.sans.edu/diary/33110); [favirecon](https://github.com/edoardottt/favirecon)
- Trickest, [urlfinder](https://trickest.com/tools/urlfinder); [waymore (PyPI)](https://pypi.org/project/waymore/)
- sw33tLie, [bbscope](https://sw33tlie.github.io/bbscope); arkadiyt, [bounty-targets-data](https://github.com/arkadiyt/bounty-targets-data)
- six2dez, [Recon suites review](https://six2dez.gitbook.io/others/recon-suites-review) and [reconFTW](https://github.com/six2dez/reconftw); [Recon frameworks overview](https://guptadeepak.com/recon-atlas/categories/frameworks/)
