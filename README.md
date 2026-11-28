<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <img src="docs/assets/banner-light.svg" alt="Ultimate Recon: attack surface reconnaissance that ranks what to test first" width="100%">
</picture>

<p align="center">
  <a href="#how-it-works">How it works</a> &nbsp;·&nbsp;
  <a href="#quick-start">Quick start</a> &nbsp;·&nbsp;
  <a href="#profiles">Profiles</a> &nbsp;·&nbsp;
  <a href="#the-report">Report</a> &nbsp;·&nbsp;
  <a href="docs/USAGE.md">Usage reference</a> &nbsp;·&nbsp;
  <a href="#legal-disclaimer">Disclaimer</a>
</p>

<p align="center">
  <img alt="Bash 4+" src="https://img.shields.io/badge/bash-4%2B-2b56c9?style=flat-square&logo=gnubash&logoColor=white">
  <img alt="Python 3.8+, standard library only" src="https://img.shields.io/badge/python-3.8%2B%20·%20stdlib%20only-2b56c9?style=flat-square&logo=python&logoColor=white">
  <img alt="Runs on Linux, macOS and WSL" src="https://img.shields.io/badge/runs%20on-linux%20·%20macos%20·%20wsl-2b56c9?style=flat-square">
</p>

<br>

**Ultimate Recon** is an attack surface discovery pipeline for bug bounty hunters and security teams. It chains
established tools for subdomain enumeration, DNS resolution, HTTP probing, crawling and JavaScript analysis. One
analysis step then turns their output into a short, ranked list of leads. Each lead has a score, the reasons behind
it, a next step and the evidence, and you can see what changed since your last run.

> [!IMPORTANT]
> **For authorized testing only.** Active stages send traffic to the target. Use them only on assets you have explicit
> permission to test. Read the [legal disclaimer](#legal-disclaimer).

<br>

## Ranked. Explained. Remembered.

<table>
<tr>
<td width="33%" valign="top">

### Ranked
Wildcard DNS answers are filtered, look-alike hosts collapse into clusters and parked pages sink. What's left is
sorted by a 0–100 score.

</td>
<td width="33%" valign="top">

### Explained
Every point has a named reason, such as `+25 Jenkins exposed`. Each lead also gets a next step and evidence pointers
like `raw/http.jsonl#L3`.

</td>
<td width="33%" valign="top">

### Remembered
Each run is compared with everything seen before. `new.md` and the notifications contain only what is new, so a run
from cron stays readable.

</td>
</tr>
</table>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/report-overview.png">
  <img src="docs/images/report-overview-light.png" alt="report.html overview: headline numbers, top leads with reasons, findings by kind, HTTP status and technologies" width="100%">
</picture>
<p align="center"><sub>The offline <code>report.html</code> dashboard on the synthetic 20,000-host test workspace (generated data).</sub></p>

<br>

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/pipeline-dark.svg">
  <img src="docs/assets/pipeline-light.svg" alt="Pipeline: scope.txt feeds the recon.sh stages (discover, probe, extract, check); raw output goes to lib/analyze.py, which uses state/ and writes TRIAGE.md, report.html, new.md and hosts.csv" width="100%">
</picture>

Bash runs the tools and keeps their untouched output in `raw/`. One Python module, which uses only the standard
library, does every merge, filter, score and diff. A run can therefore be resumed with `--resume`, and the analysis
can be redone without any traffic using `--analyze-only`. A missing tool never stops a run: its stage is skipped or
uses a fallback, and `TRIAGE.md` says so.

<table>
<tr>
<td width="33%" valign="top">

**Discover**<br>
<sub>Passive subdomains and certificate transparency logs, A/AAAA/CNAME resolution, wildcard filtering, permutations,
ASN ranges limited to your scope's CIDRs.</sub><br>
<sub><code>subfinder</code> <code>crt.sh</code> <code>dnsx</code> <code>alterx</code> <code>asnmap</code></sub>

</td>
<td width="33%" valign="top">

**Probe**<br>
<sub>Status, title, technologies, CDN and favicon hash. Look-alike hosts are clustered, so only one representative per
cluster is crawled. Archived URLs are normalised and sorted into categories.</sub><br>
<sub><code>httpx</code> <code>katana</code> <code>urlfinder</code> <code>gau</code> <code>Wayback</code></sub>

</td>
<td width="33%" valign="top">

**Extract**<br>
<sub>JavaScript is fetched once per file. Endpoints are credited to the page that loaded the script, and secrets are
redacted. New hostnames found there are fed back into resolution. Hidden parameters are opt-in.</sub><br>
<sub><code>jsluice</code> <code>regex fallback</code> <code>Arjun</code></sub>

</td>
</tr>
<tr>
<td valign="top">

**Check**<br>
<sub>Dangling-CNAME takeover candidates, nuclei with technology-selected templates on cluster representatives only,
name-guessed S3/GCS buckets, screenshots.</sub><br>
<sub><code>nuclei</code> <code>gowitness</code></sub>

</td>
<td valign="top">

**Prioritize**<br>
<sub>Named scoring rules with weights, from <code>+50</code> for a dangling CNAME to a known provider down to
<code>−30</code> for a parked page. Every lead has next steps and evidence.</sub><br>
<sub><code>TRIAGE.md</code> <code>report.html</code> <code>hosts.csv</code></sub>

</td>
<td valign="top">

**Track**<br>
<sub>Append-only memory of hosts, URLs and findings. Changes are written to their own file, and only new high-signal
items trigger alerts.</sub><br>
<sub><code>new.md</code> <code>notify</code> <code>webhook</code></sub>

</td>
</tr>
</table>

<br>

## Quick start

Requires Bash 4+, Python 3.8+ and curl on Linux, macOS or WSL. Everything else is optional.

```bash
git clone https://github.com/AboudAdmin/ultimate_recon.git && cd ultimate_recon
./install.sh                                    # Go 1.24+ and the ProjectDiscovery tools, jsluice, gowitness
printf '*.example.com\nexample.com\n!corp.example.com\n' > scope.txt
./recon.sh -d example.com -s scope.txt --header 'X-Bug-Bounty: yourhandle'
```

<p align="center">
  <img src="docs/assets/terminal-standard-run.svg" alt="Terminal output of a standard run: ten numbered stages with timings, then the paths to TRIAGE.md, report.html, new.md and hosts.csv" width="860">
  <br>
  <sub>Real output of that command against the offline test stubs in <code>tests/stubs</code>; workspace paths shortened.</sub>
</p>

<details>
<summary><b>What the resulting <code>TRIAGE.md</code> looks like</b></summary>

<br>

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

Add subfinder API keys to `~/.config/subfinder/provider-config.yaml`, because passive coverage depends on them. To
see which tools are installed, run `./examples.sh`.

<br>

## Profiles

| | Profile | Adds | Traffic to the target |
|:-:|---|---|---|
| ○ | `passive` | subdomains, DNS, archived URLs | **None.** Third-party sources and DNS only; no scope file needed |
| ◐ | `standard` *(default)* | probing, crawling, JavaScript, URL checks, takeover candidates | Moderate, rate-limited |
| ● | `deep` | permutations, extra ports, nuclei, screenshots | Highest |

Opt-in flags: `--nuclei` · `--asn` · `--params` · `--buckets` · `--llm-summary` · `--notify` / `--webhook`.
Politeness flags apply to every active tool: `--rate`, `--threads`, `--header`, `--ua`.

```bash
./recon.sh -d example.com -p passive                        # no traffic to the target
./recon.sh -d example.com -s scope.txt -p deep --nuclei     # everything, plus targeted nuclei
./recon.sh -d example.com --resume                          # continue an interrupted run
./recon.sh -d example.com --analyze-only                    # re-score from raw/, no network
```

Every option, the scope syntax, `recon.conf`, environment variables and cron monitoring are covered in the
**[usage reference](docs/USAGE.md)**.

<br>

## The report

`report.html` is one offline file, with no CDN and no external requests. It has Overview, Leads, Findings, Hosts,
URLs, Changes and Run tabs. Each table has search, filters, sorting and pagination, and it has light and dark themes.
Click a lead to see why it scored, what to try next and where the evidence is.

<p align="center">
  <img src="docs/images/report-lead-detail.png" alt="Lead detail panel: score breakdown, next steps, facts and findings for one host" width="100%">
</p>

<br>

## Documentation

| | |
|---|---|
| [Usage reference](docs/USAGE.md) | options · [scope file](docs/USAGE.md#scope-file) · [configuration](docs/USAGE.md#configuration) · [scoring weights](docs/USAGE.md#scoring) · [workspace layout](docs/USAGE.md#workspace-layout) · [troubleshooting](docs/USAGE.md#troubleshooting) |
| [TASKS.md](TASKS.md) | what is implemented and how each part was verified |
| [Roadmap](RECON_IMPROVEMENT_ROADMAP.md) | design decisions and why v2/v3 were replaced (kept in `legacy/`) |

## Project status

An actively developed personal project, not a commercially supported product.

| | |
|---|---|
| **Verified** | Unit tests and an offline end-to-end smoke test (`bash tests/run.sh`) pass. Every flag passed to subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei, notify, gowitness and asnmap was checked against the tool's own `-h`. |
| **Not yet verified** | A full `install.sh` run on Linux, real jsluice output, real gowitness screenshots, and a full scan of a live program. |
| **Keep in mind** | Findings are leads to confirm by hand, not confirmed vulnerabilities. The report is written at the end of a run; the terminal is the live view. |

## Contributing

Pull requests are welcome. Run `bash tests/run.sh` (unit tests, shellcheck and the offline smoke test), add tests for
new behaviour, keep `lib/analyze.py` on the standard library only, and never add traffic outside the scope file.

**Security issues in this project:** please don't post details publicly. Use GitHub's private vulnerability reporting
under the **Security** tab if it is enabled; otherwise open an issue asking for a private contact.

**License:** the repository does not contain a `LICENSE` file yet, so no license is formally granted. Earlier README
versions stated MIT. Each external tool keeps its own license.

## Acknowledgments

Built on, and bundling none of:
[ProjectDiscovery](https://github.com/projectdiscovery) (subfinder, dnsx, httpx, katana, urlfinder, alterx, nuclei,
notify, asnmap) · [jsluice](https://github.com/BishopFox/jsluice) · [gowitness](https://github.com/sensepost/gowitness)
· [gau](https://github.com/lc/gau) · [Arjun](https://github.com/s0md3v/Arjun) ·
[bbscope](https://github.com/sw33tLie/bbscope) · [crt.sh](https://crt.sh) ·
[Wayback Machine](https://web.archive.org) · [Ollama](https://ollama.com).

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
    <img src="docs/assets/logo-light.svg" alt="Ultimate Recon" width="200">
  </picture>
  <br>
  <sub>Built for hunters who would rather test than sort.</sub>
</p>
