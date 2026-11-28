# Recon Gap Analysis — Ultimate Recon v4

> Where the tool stands against a professional bug bounty recon workflow, and what is worth adding next.
> Assessed 2026-11-28 against `recon.sh` + `lib/analyze.py` as implemented (TASKS.md: P0–P2 + O1–O6).
> **Nothing in this document is implemented.** Every item is a recommendation for a later decision.

Ranking rule: an item ranks high only if it plausibly **leads to vulnerabilities a hunter would report**, not
because it collects more data. P1 = high value per effort, P2 = valuable but heavier or narrower, P3 = situational.

---

## 1. Current capabilities

| Area | What exists | Strength | Known limits |
|---|---|---|---|
| Scope & safety | Hostname + IP/CIDR scope with exclusions, enforced at every stage; active stages refused without a scope file; global rate/threads/header/UA | Strong | One extra header only (no cookie + header pair); no per-host rate |
| Subdomains | subfinder `-all`, crt.sh, permutations (alterx, deep), PTR names (`--asn`), feedback from URLs/JS | Good | No DNS brute force with a wordlist; crt.sh is often unreliable |
| DNS | dnsx A/AAAA/CNAME, dangling-CNAME pass, wildcard filtering per zone | Good | Wildcards served from a large IP pool can slip through (2 probes); default public resolvers |
| HTTP | httpx JSON (status/title/tech/CDN/favicon/hash), extra ports on non-CDN hosts (deep) | Good | Default ports only in `standard`; no TLS certificate data |
| Noise reduction | Clustering, representative-only crawling/scanning, URL normalisation, soft-404 checks, library-JS skip | Strong | Size bucket by power of two; no perceptual (screenshot) grouping |
| URL intel | urlfinder/gau/Wayback, categorisation (sensitive/docs/api/redirect/params), liveness of the interesting subset | Good | No `robots.txt`/`sitemap.xml`/`.well-known` harvesting; archived responses not mined |
| JS intel | katana `-jc`, dedupe by hash, jsluice/regex endpoints + secrets, page-host attribution | Good | No source maps, no webpack chunk discovery, no headless crawl, no JS change diff |
| API intel | Swagger/GraphQL detection by title/path, API-path category, Arjun params (`--params`) | Weak | Specs are found but not parsed; no GraphQL introspection; no route brute force |
| Vuln signals | takeover (DNS + nuclei templates), nuclei `-as` on reps (opt-in), buckets (opt-in) | Adequate | No CORS/redirect/header misconfiguration checks; no 403-bypass |
| Prioritisation | Explainable rule table, top-N TRIAGE.md, hints, evidence links | Strong | Weights are hand-set; no feedback from what you actually reported |
| Monitoring | Append-only state, `new.md`, notify/webhook on new high-signal items | Strong | Diffs hosts/URLs/findings only, not content changes (JS, titles, tech) |
| Output | TRIAGE.md, new.md, hosts.csv, report.html, SUMMARY.md (opt-in LLM) | Strong | No Burp/Caido import file |

---

## 2. Missing capabilities and pipeline weaknesses

### 2.1 Missing stages

1. **API specification harvesting and parsing.** The tool *notices* `/swagger.json` or a "Swagger UI" title but never
   fetches the spec, so documented-but-unlinked endpoints (the classic IDOR/BOLA surface) stay invisible. Guides
   consistently start API recon by checking common spec paths and then mapping undocumented routes.
2. **GraphQL handling.** No engine fingerprint (graphw00f), no introspection attempt, no schema recovery when
   introspection is off (clairvoyance).
3. **Known-file harvesting.** `robots.txt`, `sitemap.xml`, `/.well-known/*` (security.txt, openid-configuration,
   assetlinks.json, apple-app-site-association) list paths, OAuth endpoints and app IDs for a few requests per host.
4. **Targeted content discovery.** No ffuf stage. Hidden paths on the *few* high-scored hosts (Jenkins, unique 403s,
   non-prod) are where manual work starts; today the hint says "run ffuf" but the tool does not.
5. **JavaScript source maps and chunk discovery.** `sourceMappingURL` comments pointing at public `.map` files
   expose original source, internal routes and sometimes keys. Webpack chunk files that are never directly
   linked are also missed.
6. **JS content monitoring.** Run-over-run diffing covers hosts and URLs but not script *content*; new endpoints in an
   existing bundle are a strong early signal of fresh, untested features (jsmon-style approach).

### 2.2 Missing integrations

- **TLS certificate data (tlsx):** SANs on IP-only services and non-standard ports reveal names subdomain sources miss,
  and are the first step of origin-IP discovery behind a CDN.
- **Burp/Caido hand-off:** an importable list (top-lead URLs + interesting URLs) so the triage result lands where
  testing happens.
- **Authenticated crawling:** katana and httpx accept arbitrary headers, but recon.sh passes only one `--header`.
  Supporting a cookie/authorization header alongside the program header would let crawl/JS stages see the
  logged-in surface, where most access-control bugs live.

### 2.3 Weaknesses in the current pipeline

| Weakness | Effect | Fix direction |
|---|---|---|
| Wildcard check uses 2 random probes | Large load-balanced wildcard pools can leak junk hosts | More probes for zones that look wildcarded, or puredns when installed |
| Cluster size bucket = power of two | Near-identical pages near a boundary split into two clusters | Add body-hash equality and title+server as a first pass |
| Scoring weights are hand-set | Tuned to intuition, not results | Record which leads you reported (`state/outcomes`) and show hit rate per rule |
| `standard` probes ports 80/443 only | Admin panels on 8080/8443 found only in `deep` | Make a small port set (8080, 8443) part of `standard` on non-CDN hosts |
| No change detection for content | A changed title/tech on a known host (new deploy) is not flagged | Diff title/tech/body-hash per host between runs |
| crt.sh failures are only logged | Silent coverage drop on busy days | Retry with backoff; note it under Data quality |

### 2.4 Automation and prioritisation improvements

- **Diff-driven scoring:** "changed since last run" (new tech, new title, new JS endpoints) deserves weight close to
  "new host".
- **Outcome feedback:** a tiny `outcomes.txt` (lead id → reported / dead end) lets the tool show precision per rule
  and turns weight tuning into data instead of guesswork.
- **Per-lead next action as a command:** for top leads, print the exact ffuf/curl/graphql command with the
  program's header and rate already filled in.

---

## 3. Recommended additions (ranked)

| P | Addition | Why it finds bugs | Tools | Complexity | Dependencies |
|---|---|---|---|---|---|
| **P1** | API spec harvesting + parsing | Turns found Swagger/OpenAPI files into endpoint lists, including unlinked admin and internal routes → IDOR/BOLA, auth gaps | stdlib JSON/YAML-lite parser in analyze.py; probe common spec paths on reps | M | none new (httpx exists) |
| **P1** | Known-file harvesting (robots, sitemap, `.well-known`) | Cheap (≤10 requests/host); reveals hidden paths, OAuth/OIDC config, app links | katana `-kf` or httpx path list | S | none new |
| **P1** | Source-map detection | Public `.map` files = original source: routes, feature flags, sometimes secrets | analyze.py: find `sourceMappingURL` in fetched JS, check `.map` liveness | S | none new |
| **P1** | Authenticated mode (multiple headers / cookie file) | Logged-in surface holds most access-control bugs; crawl and JS stages already accept headers | recon.sh header array | S | none |
| **P1** | Content-change diffing (title/tech/body-hash, JS endpoints) | New code on old hosts is the least-tested surface after new hosts | state/ snapshots in analyze.py | M | none |
| **P2** | Targeted content discovery on top leads only | Hidden admin/debug paths on the few hosts that matter; capped, calibrated (`-ac`) | ffuf + small tech-specific wordlists | M | ffuf, wordlists |
| **P2** | GraphQL fingerprint + introspection | Introspection or schema recovery exposes mutations and auth gaps | graphw00f, clairvoyance (or a single introspection POST) | M | Python tools |
| **P2** | TLS SAN extraction (tlsx) | Hostnames on IP services and odd ports; origin-IP leads behind CDNs (verify, don't report as-is) | tlsx | S | tlsx |
| **P2** | Burp/Caido export | Removes copy-paste between triage and testing | text/XML export from analyze.py | S | none |
| **P2** | Outcome feedback + per-rule precision | Makes scoring improve with use | analyze.py | S | none |
| **P3** | JS chunk discovery (webpack) | Finds unlinked bundles; overlaps with source maps and headless crawl | regex on loaded bundles | M | none |
| **P3** | Headless crawl for SPAs | Runtime-only routes that `-jc` misses; heavy and slower | katana `-headless` | S | Chromium |
| **P3** | Mobile app endpoint extraction | APIs and staging hosts never referenced by the web app | apkleaks / apk2url (needs the APK) | M | jadx, Java |
| **P3** | GitHub / Postman leak search | Real payouts, but noisy and needs careful ownership checks and tokens | GitHub code search API, trufflehog | M | tokens |
| **P3** | Vhost fuzzing on in-scope IPs | Names only served by Host header; useful with `--asn` | ffuf Host-header mode with calibration | M | ffuf |
| **P3** | 403-bypass attempts on unique auth walls | Occasional wins; many programs consider it noisy | nomore403 (used by reconFTW) | S | tool |

---

## 4. What should NOT be added

| Rejected | Why |
|---|---|
| Automatic exploitation (sqlmap, dalfox, commix runs on every parameter) | Turns recon into unattended attack traffic; frequent policy violations; duplicates everyone else's automation |
| Automatic secret validation against third-party APIs | Using a found key can itself breach program rules and the law; validation stays manual and explicit |
| More passive enumeration tools (amass, assetfinder, findomain, …) | Large overlap with subfinder + API keys; adds runtime and duplicates, little new signal |
| Full-range port scans (all 65k ports, CDN IPs) | Slow, noisy, often against CDN infrastructure the program doesn't own |
| Wide brute force (login, large wordlists against every host) | High request volume for low hit rate; rate-limit and ban risk |
| Web UI, database server, distributed workers | Operational weight for a solo hunter; TRIAGE.md + report.html already cover review |
| Autonomous LLM agent that tests targets | Unbounded traffic and unverifiable claims; the opt-in summary is the right ceiling |
| Screenshot everything | Clustering + representatives already cut review volume; full screenshots add hours, little signal |

---

## 5. Suggested order if you approve additions

1. P1 items (all small or medium, no new dependencies): spec harvesting, known files, source maps, authenticated
   mode, content-change diffing.
2. Outcome feedback (P2, small): measure before adding heavier stages.
3. ffuf on top leads and GraphQL handling (P2), only if outcomes show API and admin leads convert.

---

## Sources

- API recon: [API fuzzing for bug bounty](https://skills.sh/zebbern/secops-cli-guides/api-fuzzing-for-bug-bounty), [Kiterunner endpoint discovery](https://infosecwriteups.com/api-endpoints-discovery-using-kiterunner-ded82e092543), [Hidden API endpoints deep dive](https://dev.to/securitytalent/mastery-hunt-hidden-api-endpoints-a-deep-dive-into-api-bug-bounty-recon-exploitation-db2), [awesome-bugbounty-tools](https://github.com/vavkamil/awesome-bugbounty-tools)
- JavaScript: [SPA source recovery from source maps](https://medium.com/@rarecoil/spa-source-code-recovery-by-un-webpacking-source-maps-ef830fc2351d), [Escape: exposed source maps](https://docs.escape.tech/documentation/reference/vulnerabilities/exposed_sourcemap/), [Escape: source map leak research](https://escape.tech/blog/apple-app-store-source-map-leak/), [jsmon](https://github.com/robre/jsmon), [Monitoring JS files](https://alexvec.github.io/posts/monitoring-js-files)
- Origin / vhost: [Intigriti: origin IP behind reverse proxies](https://www.intigriti.com/researchers/blog/hacking-tools/identifying-servers-origin-ip), [Trickest: origin IP finder](https://trickest.com/library/cloudflare-origin-ip-finder-waf-bypass), [Detectify: origin host discovery](https://labs.detectify.com/2022/05/09/discovering-the-origin-host-to-bypass-waf/), [tlsx overview](https://apify.com/rl1987/pd-tlsx.md), [vhost enumeration](https://vibehackers.io/claude-code/skills/vhost-enumeration)
- Leaks: [Truffle Security: Postman carries lots of secrets](https://trufflesecurity.com/blog/postman-carries-lots-of-secrets), [Kingfisher: scanning Postman](https://mongodb.github.io/kingfisher/blog/2026/04/29/scanning-postman-for-leaked-secrets--including-the-ones-the-ui-hides/), [Intigriti: GitHub dorking](https://www.intigriti.com/researchers/blog/hacking-tools/advanced-github-dorking-guide)
- Frameworks / content discovery: [reconFTW](https://github.com/six2dez/reconftw), [Help Net Security on reconFTW](https://www.helpnetsecurity.com/2024/12/30/reconftw-open-source-reconnaissance-automation/), [ffuf manpage](https://dyn.manpages.debian.org/unstable/ffuf/ffuf.1.en.html)
- Mobile: [YesWeHack: Android recon](https://www.yeswehack.com/learn-bug-bounty/android-recon-bug-bounty-guide), [apkleaks](https://pypi.org/project/apkleaks/), [Discovering secrets with APKLeaks](https://securityboulevard.com/2024/03/discovering-api-secrets-endpoints-using-apkleaks)
