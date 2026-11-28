<div align="center">

  <img src="docs/assets/readme-hero.svg" alt="Ultimate Recon — discover broadly, prioritize intelligently, investigate with evidence" width="100%">

  <p><strong>An evidence-led reconnaissance pipeline for bug bounty hunters and security teams.</strong></p>

  <p>
    <a href="#-at-a-glance">At a glance</a> &nbsp;·&nbsp;
    <a href="#-the-workflow">Workflow</a> &nbsp;·&nbsp;
    <a href="#-get-started">Get started</a> &nbsp;·&nbsp;
    <a href="#-profiles">Profiles</a> &nbsp;·&nbsp;
    <a href="#-inside-the-report">Report</a> &nbsp;·&nbsp;
    <a href="docs/USAGE.md">Full usage guide</a>
  </p>

  <p>
    <sub>ASSET DISCOVERY</sub> &nbsp; ◆ &nbsp;
    <sub>RECONNAISSANCE INTELLIGENCE</sub> &nbsp; ◆ &nbsp;
    <sub>CHANGE TRACKING</sub>
  </p>

</div>

> [!IMPORTANT]
> **Use only within an explicitly authorized scope.** Active stages send traffic to target systems. A tool disclaimer does not grant permission. Read the [legal and responsible-use notice](#-legal--responsible-use).

---

## ◈ At a glance

Reconnaissance can produce an overwhelming amount of data: subdomains, DNS records, live hosts, URLs, JavaScript files, technologies, and potential security signals. The hard part is not simply collecting more—it is deciding **where to look next**.

**Ultimate Recon** orchestrates established reconnaissance tools, preserves their raw output, and analyzes the results into a prioritized set of leads. Each lead is accompanied by the reason it was ranked, a suggested next step, and a pointer to its supporting evidence.

<table>
  <tr>
    <td width="33%" valign="top">
      <strong>01 / Discover</strong><br>
      <sub>Build an inventory of in-scope assets and exposed services.</sub>
    </td>
    <td width="33%" valign="top">
      <strong>02 / Understand</strong><br>
      <sub>Cluster related hosts and turn raw output into useful context.</sub>
    </td>
    <td width="33%" valign="top">
      <strong>03 / Prioritize</strong><br>
      <sub>Rank leads, explain the score, and preserve evidence.</sub>
    </td>
  </tr>
</table>

### What makes it useful?

- **Less noise:** wildcard DNS responses are filtered, look-alike hosts are clustered, and parked pages are deprioritized.
- **Clearer priorities:** named scoring rules produce a score from **−30 to +50**, rather than an unexplained ranking.
- **Evidence attached:** leads include next steps and references to the raw files behind them.
- **A memory between runs:** historical state makes newly observed hosts, URLs, and findings easier to identify.
- **Analysis without another scan:** preserved raw output can be re-analyzed without sending additional traffic.

<sub>Runtime: Bash 4+ and Python 3.8+ (standard library only) · Linux, macOS, and WSL · External tools are optional and not bundled.</sub>

---

## ◈ The workflow

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/pipeline-dark.svg">
  <img src="docs/assets/pipeline-light.svg" alt="Ultimate Recon workflow: scope, discovery, probing, extraction and checks, followed by filtering, clustering, scoring, change detection and reports" width="100%">
</picture>

<p align="center"><sub>Collection is orchestrated by Bash. Analysis and report generation are handled by <code>lib/analyze.py</code>.</sub></p>

The scope file is applied throughout the pipeline. Original tool output is retained in `raw/`; analysis runs afterwards, which allows an existing workspace to be resumed or rescored without repeating collection. Missing optional tools can cause a stage to be skipped or use its fallback, with the run details reflected in the output.

### Pipeline map

| Stage | What happens | Tools / outputs |
|:--|:--|:--|
| **01 · Discover** | Passive subdomains, certificate transparency, A/AAAA/CNAME resolution, wildcard filtering, permutations, and ASN ranges constrained to scope CIDRs. | `subfinder` · `dnsx` · `alterx` · `asnmap` |
| **02 · Probe** | HTTP status, title, technologies, CDN, and favicon hash. Similar hosts are clustered; one representative per cluster is crawled and scanned. | `httpx` · `katana` |
| **03 · Extract** | Archived URL normalization and categorization; JavaScript analysis; endpoint attribution to source pages; secret redaction. | `urlfinder` · `gau` · `jsluice` · `Arjun` |
| **04 · Check** | Dangling-CNAME takeover candidates, technology-selected Nuclei templates, name-guessed S3/GCS bucket checks, and screenshots. | `nuclei` · `gowitness` |
| **05 · Prioritize** | Named scoring rules, suggested next steps, and evidence pointers for each lead. | `TRIAGE.md` · `report.html` |
| **06 · Track** | Append-only history for hosts, URLs, and findings; change summaries and notifications for new high-signal items. | `new.md` · `notify` |

---

## ◈ Get started

### Requirements

| Required | Optional |
|:--|:--|
| Bash 4+ | External reconnaissance and scanning tools |
| Python 3.8+ | Provider API keys for broader passive coverage |
| `curl` | Tools installed by `install.sh` |

### 1 — Get the project

```bash
git clone https://github.com/AboudAdmin/ultimate_recon.git
cd ultimate_recon
./install.sh
```

The installer sets up Go 1.24+ and supported external tools, including ProjectDiscovery utilities, `jsluice`, and `gowitness`. The pipeline can still run with reduced coverage when optional tools are absent.

### 2 — Define the authorized scope

Create `scope.txt`:

```text
*.example.com
example.com
!corp.example.com
```

This example includes the root domain and its subdomains while excluding `corp.example.com`. Replace it with the exact assets permitted by your engagement.

### 3 — Launch a scan

```bash
./recon.sh -d example.com -s scope.txt \
  --header 'X-Bug-Bounty: yourhandle'
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/terminal-dark.svg">
  <img src="docs/assets/terminal-light.svg" alt="Terminal excerpt showing scan stages, timings, summary and generated report paths" width="100%">
</picture>

<p align="center"><sub>Example terminal output from the offline test stubs in <code>tests/stubs</code>.</sub></p>

**Where to look first:** open `TRIAGE.md` for ranked leads. Follow the evidence references before drawing conclusions.

<details>
  <summary><strong>Peek inside a triage result</strong></summary>

```markdown
## 1. gone.example.com   score 50
- +50 dangling CNAME → oldapp.herokuapp.com (Heroku)
- Next: Confirm with `dig CNAME <host>`; check the provider's claim rules
  (can-i-take-over-xyz). Claim only if the program allows a PoC.
- Evidence: `raw/dns_clean.jsonl#L5`

## 3. https://jenkins.staging.example.com   score 40
- +25 Jenkins exposed
- +15 non-prod environment name
- 200 · title "Dashboard [Jenkins]" · tech: Jenkins:2.346
- Next: Compare with production: debug endpoints, verbose errors, weaker auth.
- Evidence: `raw/http.jsonl#L3`
```

</details>

Passive coverage may require provider API keys in `~/.config/subfinder/provider-config.yaml`. Run `./examples.sh` to inspect which external tools are available.

---

## ◈ Profiles

Pick the collection depth that fits the engagement and its rules. More coverage can mean more traffic.

| Profile | Includes | Target traffic |
|:--|:--|:--|
| `passive` | Subdomains, DNS, archived URLs. | No direct target probing; third-party sources and DNS only. |
| `standard` · default | Probing, crawling, JavaScript, URL checks, takeover candidates. | Rate-limited probing and crawling. |
| `deep` | Permutations, extra ports, Nuclei, screenshots. | Highest traffic; adds scanning and extra ports. |

### Useful run modes

```bash
# Passive collection
./recon.sh -d example.com -p passive

# Deep profile with Nuclei checks
./recon.sh -d example.com -s scope.txt -p deep --nuclei

# Set a gentler request rate
./recon.sh -d example.com -s scope.txt --rate 10

# Resume an interrupted run
./recon.sh -d example.com --resume

# Re-analyze saved output without network activity
./recon.sh -d example.com --analyze-only
```

Optional flags also enable ASN expansion, hidden-parameter discovery, bucket checks, an LLM summary, and notifications. Rate, thread, header, and user-agent settings apply to active tools.

For every option, configuration key, environment variable, and scope syntax, see the **[complete usage reference](docs/USAGE.md)**.

---

## ◈ Inside the report

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/report-dark.png">
  <img src="docs/images/report-light.png" alt="Ultimate Recon HTML report showing overview metrics, prioritized leads, HTTP status, technologies and run summary" width="100%">
</picture>

<p align="center"><sub>Report preview generated from the synthetic 20,000-host test workspace.</sub></p>

`report.html` is a self-contained, offline report. It uses no CDN and makes no external requests.

| View | What it contains |
|:--|:--|
| **Overview** | Headline metrics and run summary. |
| **Leads** | Ranked leads, score breakdowns, next steps, and evidence paths. |
| **Findings** | Detected security signals. |
| **Hosts** | Discovered and probed hosts. |
| **URLs** | Collected and categorized URLs. |
| **Changes** | Differences from previous runs. |
| **Run** | Execution details and stage status. |

Tables include search, filters, and pagination. Open a lead to inspect its scoring rationale and evidence locations.

---

## ◈ Workspace & project layout

| Path | Role |
|:--|:--|
| `recon.sh` | Main Bash entry point and pipeline orchestration. |
| `lib/analyze.py` | Filtering, clustering, scoring, history comparison, and report generation. |
| `docs/` | Usage guide and README visual assets. |
| `tests/` | Test suite and offline tool stubs. |
| `legacy/` | Retained earlier implementations. |
| `scope.txt` | Target scope definition. |
| `recon.conf` | Optional configuration; see the usage guide. |
| `raw/` | Preserved external-tool output within a run workspace. |
| `state/` | Historical data used for comparisons. |

Generated reports and run data are stored in the target's workspace. See [Workspace layout](docs/USAGE.md) for the exact paths and structure.

---

## ◈ Project maturity

The project has a working test suite, but some integrations and live-environment scenarios have not yet been verified. The distinction matters.

| Area | Verification |
|:--|:--|
| Unit tests and offline end-to-end smoke test | Verified with `bash tests/run.sh`. |
| External-tool flags | Checked against the respective tools' `-h` output. |
| Full `install.sh` run on Linux | Not yet verified. |
| Real `jsluice` output and `gowitness` screenshots | Not yet verified. |
| Full scan against a live bug bounty program | Not yet verified. |

**Know the limits:** results are leads for manual verification, not confirmed vulnerabilities. Coverage depends on installed tools, provider configuration, target responses, and profile selection. Optional stages may be skipped when dependencies are missing. This is a personal project, not a commercially supported product.

---

## ◈ Documentation

- **[Usage reference](docs/USAGE.md)** — CLI options, scope syntax, `recon.conf`, environment variables, scoring weights, workspace layout, cron monitoring, and troubleshooting.
- **[Implementation tasks](TASKS.md)** — implemented work and verification notes.
- **[Improvement roadmap](RECON_IMPROVEMENT_ROADMAP.md)** — design decisions and the evolution from earlier versions.

---

## ◈ Contributing

Contributions that improve reliability, clarity, or useful reconnaissance coverage are welcome.

1. Run the test suite: `bash tests/run.sh`.
2. Add tests for new behavior.
3. Keep `lib/analyze.py` on the Python standard library only.
4. Ensure collection behavior respects the scope file and authorized-use requirements.

For security issues, avoid posting sensitive details publicly. Use GitHub's private vulnerability reporting under the **Security** tab if enabled; otherwise, open an issue asking for a private reporting channel.

## ◈ Built with

Ultimate Recon orchestrates external tools; it does not bundle them.

- **[ProjectDiscovery](https://github.com/projectdiscovery)** — `subfinder`, `dnsx`, `httpx`, `katana`, `urlfinder`, `alterx`, `nuclei`, `notify`, and `asnmap`.
- **[jsluice](https://github.com/BishopFox/jsluice)** · **[gowitness](https://github.com/sensepost/gowitness)**
- **[gau](https://github.com/lc/gau)** · **[Arjun](https://github.com/s0md3v/Arjun)**
- **[crt.sh](https://crt.sh)** · **[Wayback Machine](https://web.archive.org)**

Review the documentation and licensing terms of each upstream project.

## ◈ License

There is currently no `LICENSE` file in this repository, so no open-source license is formally granted. Earlier README versions mentioned MIT, but that statement does not replace an actual license file.

---

## ⚖ Legal & responsible use

Ultimate Recon is intended for **authorized security research, defensive testing, and education only**.

- Obtain **explicit authorization** from the system owner before testing third-party assets. For bug bounty programs, follow the published scope, rules, and restrictions.
- Unauthorized scanning, access attempts, exploitation, disruption, or data collection may violate applicable computer misuse, privacy, and other laws.
- You are **solely responsible** for your actions and for how you use this software.
- The author and contributors are not responsible for misuse, damage, or legal consequences resulting from unauthorized use.
- This notice **does not grant permission** to test any system. Authorization must come from the owner or another party legally entitled to grant it.

---

<div align="center">

  <img src="docs/assets/logo-light.svg" alt="Ultimate Recon" width="112">

  <h3>Discover broadly. Prioritize carefully. Test responsibly.</h3>

  <sub>Built for focused reconnaissance—not just bigger output.</sub>

</div>
