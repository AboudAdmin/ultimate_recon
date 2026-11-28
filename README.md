<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <img src="docs/assets/banner-light.svg" alt="Ultimate Recon: attack surface reconnaissance that ranks what to test first" width="100%">
</picture>

<p align="center">
  <a href="#how-it-works">How it works</a> &nbsp;·&nbsp;
  <a href="#quick-start">Quick start</a> &nbsp;·&nbsp;
  <a href="#profiles">Profiles</a> &nbsp;·&nbsp;
  <a href="#the-report">The report</a> &nbsp;·&nbsp;
  <a href="docs/USAGE.md">Usage reference</a> &nbsp;·&nbsp;
  <a href="#legal-disclaimer">Disclaimer</a>
</p>

**Ultimate Recon** is an attack surface discovery pipeline for bug bounty hunters and security teams. It chains
established tools for subdomain enumeration, DNS resolution, HTTP probing, crawling and JavaScript analysis. One
analysis step then turns their output into a short, ranked list of leads, each with its reasons, a next step and the
evidence. Runs on Bash and Python 3 (standard library only) on Linux, macOS and WSL.

> [!IMPORTANT]
> **For authorized testing only.** Active stages send traffic to the target. Use them only on assets you have explicit
> permission to test. Read the [legal disclaimer](#legal-disclaimer).

## Why it exists

Recon tools are good at *finding* things. What they leave you with is thousands of lines and no obvious place to
start.

- **Ranked.** Wildcard DNS answers are filtered, look-alike hosts collapse into clusters and parked pages sink. What's
  left is sorted by a 0–100 score.
- **Explained.** Every point has a named reason, such as `+25 Jenkins exposed`, plus a next step and evidence pointers
  like `raw/http.jsonl#L3`.
- **Remembered.** Every run is compared with all earlier runs, and `new.md` and the notifications only contain what
  is new.

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/pipeline-dark.svg">
  <img src="docs/assets/pipeline-light.svg" alt="How it works: the scope file feeds recon.sh, which runs discover, probe, extract and check stages and keeps raw tool output; lib/analyze.py filters, clusters, scores and diffs it against state/, and writes TRIAGE.md, report.html, new.md and hosts.csv" width="100%">
</picture>

<p align="center"><sub>Bash runs the tools; one Python module, standard library only, does all the thinking.</sub></p>

The scope file is enforced at every stage, and untouched tool output is kept in `raw/`. Because all analysis happens
afterwards, a run can be resumed or re-scored without sending any traffic. A missing tool never stops a run: its
stage falls back or is skipped, and the report says so.

| Stage | What it does | Built on / writes |
|:--|:--|:--|
| **Discover** | Passive subdomains, certificate transparency, A/AAAA/CNAME resolution, wildcard filtering, permutations, ASN ranges limited to the scope's CIDRs | `subfinder` `dnsx` `alterx` `asnmap` |
| **Probe** | Status, title, technologies, CDN and favicon hash. Look-alike hosts form clusters, and only one representative per cluster is crawled and scanned | `httpx` `katana` |
| **Extract** | Archived URLs normalised and categorised. JavaScript fetched once per file, endpoints credited to the page that loaded it, secrets redacted | `urlfinder` `gau` `jsluice` `Arjun` |
| **Check** | Dangling-CNAME takeover candidates, technology-selected nuclei templates, name-guessed S3/GCS buckets, screenshots | `nuclei` `gowitness` |
| **Prioritize** | Named rules from +50 (dangling CNAME to a known provider) to −30 (parked page). Every lead gets next steps and evidence | `TRIAGE.md` `report.html` |
| **Track** | Append-only memory of hosts, URLs and findings. Changes go to their own file; only new high-signal items trigger notifications | `new.md` `notify` |

## Quick start

Requires Bash 4+, Python 3.8+ and curl. Every external tool is optional.

```bash
git clone https://github.com/AboudAdmin/ultimate_recon.git && cd ultimate_recon
./install.sh                     # Go 1.24+, ProjectDiscovery tools, jsluice, gowitness
printf '*.example.com\nexample.com\n!corp.example.com\n' > scope.txt
./recon.sh -d example.com -s scope.txt --header 'X-Bug-Bounty: yourhandle'
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/terminal-dark.svg">
  <img src="docs/assets/terminal-light.svg" alt="Terminal excerpt of a standard run: numbered stages with timings, a summary line, then the paths to TRIAGE.md, report.html, new.md and hosts.csv" width="100%">
</picture>
<p align="center"><sub>Excerpt of a real run of that command against the offline test stubs in <code>tests/stubs</code>.</sub></p>

<details>
<summary>The resulting <code>TRIAGE.md</code></summary>

```markdown
## 1. gone.example.com   score 50
- +50 dangling CNAME → oldapp.herokuapp.com (Heroku)
- Next: Confirm with `dig CNAME <host>`; check the provider's claim rules (can-i-take-over-xyz). Claim only if the program allows a PoC.
- Evidence: `raw/dns_clean.jsonl#L5`

## 3. https://jenkins.staging.example.com   score 40
- +25 Jenkins exposed
- +15 non-prod environment name
- 200 · title "Dashboard \[Jenkins\]" · tech: Jenkins:2.346
- Next: Compare with production: debug endpoints, verbose errors, weaker auth.
- Evidence: `raw/http.jsonl#L3`
```

</details>

Passive coverage depends on subfinder API keys in `~/.config/subfinder/provider-config.yaml`. `./examples.sh` lists
which tools are installed.

## Profiles

| Profile | Adds | Traffic to the target |
|:--|:--|:--|
| `passive` | subdomains, DNS, archived URLs | None: third-party sources and DNS only |
| `standard` *(default)* | probing, crawling, JavaScript, URL checks, takeover candidates | Probing and crawling, rate-limited |
| `deep` | permutations, extra ports, nuclei, screenshots | The most: adds scanning and extra ports |

Opt-in flags add targeted nuclei, ASN expansion, hidden-parameter discovery, bucket checks, an LLM summary and
notifications. The rate, thread, header and user-agent settings apply to every active tool.

```bash
./recon.sh -d example.com -p passive                      # no traffic, no scope file
./recon.sh -d example.com -s scope.txt -p deep --nuclei   # everything, plus nuclei
./recon.sh -d example.com -s scope.txt --rate 10          # gentler: 10 requests/s
./recon.sh -d example.com --resume                        # continue an interrupted run
./recon.sh -d example.com --analyze-only                  # re-score raw/, no network
```

## The report

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/report-dark.png">
  <img src="docs/images/report-light.png" alt="report.html overview: headline numbers, top leads with their reasons, HTTP status, technologies and run summary" width="100%">
</picture>
<p align="center"><sub>The real <code>report.html</code>, shown with the synthetic 20,000-host test workspace.</sub></p>

`report.html` is one offline file, with no CDN and no external requests. It has Overview, Leads, Findings, Hosts,
URLs, Changes and Run tabs. Each table has search, filters and pagination, and each lead opens a panel with its score
breakdown, next steps and evidence paths.

## Documentation

- **[Usage reference](docs/USAGE.md)**: every option, the scope file syntax, `recon.conf`, environment variables,
  scoring weights, workspace layout, cron monitoring and troubleshooting.
- **[TASKS.md](TASKS.md)**: what is implemented and how each part was verified.
- **[Roadmap](RECON_IMPROVEMENT_ROADMAP.md)**: design decisions, and why v2/v3 were replaced (they are kept in `legacy/`).

## Project status

- **Verified:** unit tests and an offline end-to-end smoke test pass (`bash tests/run.sh`). Every flag passed to the
  external tools was checked against that tool's own `-h`.
- **Not yet verified:** a full `install.sh` run on Linux, real jsluice output, real gowitness screenshots, and a full
  scan of a live program.
- **Keep in mind:** findings are leads to confirm by hand, not confirmed vulnerabilities. This is a personal project,
  not a commercially supported product.

## Contributing

- **Pull requests:** run `bash tests/run.sh`, add tests for new behaviour, keep `lib/analyze.py` on the standard
  library only, and never add traffic outside the scope file.
- **Security issues:** please don't post details publicly. Use GitHub's private vulnerability reporting under the
  **Security** tab if it is enabled; otherwise open an issue asking for a private contact.
- **License:** the repository has no `LICENSE` file yet, so no license is formally granted. Earlier README versions
  stated MIT.

Built on [ProjectDiscovery](https://github.com/projectdiscovery)'s subfinder, dnsx, httpx, katana, urlfinder, alterx,
nuclei, notify and asnmap, as well as [jsluice](https://github.com/BishopFox/jsluice),
[gowitness](https://github.com/sensepost/gowitness), [gau](https://github.com/lc/gau),
[Arjun](https://github.com/s0md3v/Arjun), [crt.sh](https://crt.sh) and the [Wayback Machine](https://web.archive.org).
None of them are bundled.

## Legal disclaimer

Ultimate Recon is intended for **authorized security research, defensive testing and education** only.

- **Explicit authorization** from the system owner is required before testing any third-party system. For bug bounty
  programs, that means the program's published scope and rules.
- Unauthorized scanning, exploitation, disruption or data collection may violate computer misuse, privacy and other
  laws, both where you are and where the target is.
- **You are solely responsible** for your use of this software and its consequences.
- The author and contributors accept **no responsibility or liability** for misuse or for any damage it causes.
- This disclaimer **does not grant permission** to test any system. Only the system's owner can.

<br>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
    <img src="docs/assets/logo-light.svg" alt="Ultimate Recon" width="180">
  </picture>
</p>
