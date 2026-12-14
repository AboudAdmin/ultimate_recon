# Ultimate Recon

<div align="center">

<img src="docs/assets/readme-hero.svg" alt="Ultimate Recon — Evidence-driven reconnaissance and intelligence" width="100%">

### Discover more. Understand better. Prioritize smarter.

An evidence-driven reconnaissance pipeline built for bug bounty hunters and security professionals.

[Overview](#overview) · [Features](#features) · [Workflow](#reconnaissance-workflow) · [Installation](#installation) · [Usage](#usage) · [Documentation](#documentation) · [Responsible Use](#responsible-use)

<br>

**ASSET DISCOVERY** &nbsp; ◆ &nbsp; **INTELLIGENCE** &nbsp; ◆ &nbsp; **PRIORITIZATION** &nbsp; ◆ &nbsp; **CHANGE TRACKING**

</div>

---

> [!CAUTION]
> **Authorized security testing only.**
>
> Ultimate Recon must only be used against assets you own or are explicitly authorized to assess. Active reconnaissance can generate traffic and interact with third-party infrastructure. Always verify the applicable scope, program rules, and rate limits before running a scan.
>
> See [Responsible Use & Legal Disclaimer](#responsible-use) before using this software.

## Overview

Reconnaissance is one of the most important stages of a security assessment. However, collecting thousands of subdomains, URLs, endpoints, and technologies does not automatically lead to useful discoveries.

The real challenge is turning that information into actionable intelligence.

**Ultimate Recon** is a modular reconnaissance pipeline that combines established security tools with a dedicated analysis and prioritization engine.

Instead of simply generating large lists of assets, it helps researchers:

- Discover and organize assets within an authorized scope.
- Identify exposed services and interesting technologies.
- Collect URLs, JavaScript files, and potential endpoints.
- Reduce noise through filtering and host clustering.
- Identify potentially interesting security signals.
- Prioritize investigation targets using explainable scoring.
- Preserve evidence and compare results across multiple runs.

The goal is simple:

**Spend less time sorting reconnaissance output and more time investigating meaningful security leads.**

## Why Ultimate Recon?

Traditional reconnaissance workflows often leave researchers with fragmented tool output, duplicated assets, noisy results, and little context about what deserves attention.

Ultimate Recon addresses these problems through an integrated workflow.

| Challenge | How Ultimate Recon helps |
|---|---|
| Too much reconnaissance noise | Filtering, normalization, and host clustering |
| Thousands of discovered assets | Organized inventory and categorized results |
| Unclear investigation priorities | Explainable lead-scoring engine |
| Difficult evidence tracking | Raw output references attached to leads |
| Repeated reconnaissance work | Historical state and change detection |
| Expensive repeated collection | Offline analysis of previously collected data |
| Fragmented results | Consolidated HTML report |

## Features

### 01. Asset Discovery

Build an organized inventory of assets associated with an authorized target.

- Passive subdomain enumeration.
- DNS resolution and record collection.
- Wildcard DNS detection and filtering.
- Subdomain permutation support.
- Certificate transparency sources.
- Optional ASN-based expansion, constrained by configured scope information.

### 02. HTTP Intelligence

Discover and characterize accessible web services.

- HTTP and HTTPS probing.
- Status-code collection.
- Page title extraction.
- Technology identification.
- CDN detection.
- Favicon hashing.
- Similar-host clustering.
- Representative-host selection.

Host clustering helps reduce redundant crawling and scanning of websites that appear to share the same infrastructure or content.

### 03. URL & Endpoint Intelligence

Collect and organize historical and discovered web resources.

- Archived URL collection.
- URL normalization and deduplication.
- Endpoint categorization.
- JavaScript file discovery.
- JavaScript endpoint extraction.
- Endpoint-to-source attribution.
- Sensitive-value redaction.
- Optional hidden-parameter discovery.

### 04. Security Signals

Identify potential investigation opportunities through selected checks.

- Potential dangling CNAME detection.
- Technology-aware Nuclei checks.
- Optional cloud bucket checks for guessed names.
- Screenshot collection.
- Additional indicators derived from collected reconnaissance data.

These checks identify candidates for manual investigation. They do not establish that a vulnerability exists.

### 05. Intelligent Prioritization

Turn collected information into ranked investigation leads.

- Explainable scoring rules.
- Positive and negative scoring factors.
- Suggested next investigation steps.
- Evidence references.
- Prioritized triage output.

### 06. Historical Intelligence

Maintain context between reconnaissance runs.

- Historical host tracking.
- URL change detection.
- Finding history.
- New asset identification.
- Change summaries.
- Optional notifications for high-signal discoveries.

### 07. Reporting

Generate a consolidated, self-contained HTML report.

- Overview metrics.
- Prioritized leads.
- Findings.
- Host inventory.
- URL inventory.
- Historical changes.
- Execution details.

The report works offline and does not require external CDNs or remote resources.

---

## Reconnaissance Workflow

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/pipeline-dark.svg">
  <img src="docs/assets/pipeline-light.svg" alt="Ultimate Recon pipeline architecture" width="100%">
</picture>

Ultimate Recon separates data collection from analysis.

Bash orchestrates the reconnaissance stages, while the Python analysis engine processes the collected information, evaluates leads, compares historical data, and generates reports.

### Pipeline breakdown

| Stage | Process | Main outputs |
|---|---|---|
| 01 — Discover | Subdomains, DNS, passive sources, filtering | Asset inventory |
| 02 — Probe | HTTP checks, technologies, host clustering | HTTP intelligence |
| 03 — Extract | URLs, JavaScript, endpoints, parameters | Endpoint intelligence |
| 04 — Check | Security signals and optional checks | Potential leads |
| 05 — Analyze | Filtering, correlation, scoring | Prioritized leads |
| 06 — Track | Historical comparisons and notifications | Change intelligence |
| 07 — Report | Consolidation and presentation | HTML dashboard |

### Evidence-first architecture

An important design principle is that analysis should not destroy or replace the original collection data.

- Original tool output is preserved in `raw/`.
- Analysis operates on collected data.
- Leads reference their supporting evidence.
- Historical state enables comparisons.
- Existing data can be re-analyzed without repeating network activity.

This makes investigations easier to reproduce, review, and validate.

---

## Prioritization Engine

One of Ultimate Recon's central features is its evidence-based prioritization system.

A reconnaissance tool can discover thousands of assets, but not all assets deserve equal attention.

The analysis engine assigns scores to potential leads using named scoring rules.

<details>
<summary><strong>How the scoring system works</strong></summary>

The documented scoring range is **-30 to +50**.

Positive signals increase investigation priority, while negative signals reduce the priority of potentially noisy or less interesting results.

Examples of relevant signals include:

| Signal | Interpretation |
|---|---|
| Potential dangling CNAME | Infrastructure configuration worth investigating |
| Exposed Jenkins instance | Potentially interesting administrative service |
| Non-production hostname | May indicate a development or staging environment |
| Parked or low-value page | May reduce investigation priority |

The final score helps organize investigation work. It is not a probability of compromise, a severity rating, or proof of a vulnerability.

Actual scoring weights and conditions are defined in the analysis implementation.

</details>

### Example triage output

A simplified example of how an investigation lead may appear:

```text
1. gone.example.com                         SCORE: 50

   +50  Potential dangling CNAME
        oldapp.herokuapp.com

   Next:
   Verify the DNS record and investigate the
   provider's current ownership and claim rules.

   Evidence:
   raw/dns_clean.jsonl#L5


2. jenkins.staging.example.com               SCORE: 40

   +25  Jenkins detected
   +15  Non-production environment

   HTTP: 200
   Technology: Jenkins

   Next:
   Investigate exposed functionality and
   authentication boundaries within scope.

   Evidence:
   raw/http.jsonl#L3
```

<sub>Illustrative example based on the documented output format, not a confirmed vulnerability report.</sub>

**The researcher makes the final decision.** A high score indicates that a lead may deserve attention, not that it is exploitable.

---

## Installation

### Requirements

| Component | Requirement |
|---|---|
| Operating system | Linux, macOS, or WSL |
| Shell | Bash 4+ |
| Python | Python 3.8+ |
| Network utility | `curl` |
| External tools | Optional, depending on selected stages |

Ultimate Recon uses external reconnaissance utilities rather than bundling every dependency into the project.

### 1. Clone the repository

```bash
git clone https://github.com/AboudAdmin/ultimate_recon.git

cd ultimate_recon
```

### 2. Run the installer

```bash
chmod +x install.sh
./install.sh
```

The installer prepares Go 1.24+ and supported external reconnaissance tools, including selected ProjectDiscovery utilities, `jsluice`, and `gowitness`.

Some integrations require additional configuration.

Missing optional dependencies may result in reduced coverage or skipped stages.

### 3. Check available tools

```bash
./examples.sh
```

Review the available dependencies and configure any additional tools required by your intended workflow.

### 4. Configure provider credentials

Some passive reconnaissance sources support broader coverage through provider API keys.

For Subfinder, configure:

```text
~/.config/subfinder/provider-config.yaml
```

Follow the relevant upstream tool documentation for provider-specific configuration.

---

## Scope Configuration

Before starting a scan, define the assets that are explicitly authorized for testing.

Create a `scope.txt` file:

```text
example.com
*.example.com
!corp.example.com
```

This is an illustrative configuration. Verify the exact scope syntax supported by the current implementation and make sure it matches the engagement's authorization.

Important:

- A wildcard does not grant permission to test unrelated infrastructure.
- Exclusions must be reviewed carefully.
- Third-party hosting and service providers may have separate restrictions.
- Never assume that ownership of a parent domain automatically authorizes every associated asset.

Always verify the final scope before enabling active reconnaissance.

---

## Usage

### Basic reconnaissance

```bash
./recon.sh -d example.com -s scope.txt
```

### Add a custom header

```bash
./recon.sh -d example.com -s scope.txt \
  --header 'X-Bug-Bounty: yourhandle'
```

### Passive reconnaissance

```bash
./recon.sh -d example.com -p passive
```

### Standard profile

```bash
./recon.sh -d example.com -s scope.txt -p standard
```

### Deep profile

```bash
./recon.sh -d example.com -s scope.txt -p deep
```

Only use deeper profiles when the engagement explicitly permits the additional traffic and checks.

### Reduce request rate

```bash
./recon.sh -d example.com -s scope.txt --rate 10
```

### Resume an interrupted run

```bash
./recon.sh -d example.com --resume
```

### Analyze previously collected data

```bash
./recon.sh -d example.com --analyze-only
```

Offline analysis is especially useful when reviewing previous results without generating additional target traffic.

For the complete list of supported options, configuration keys, environment variables, and scope syntax, see the [Usage Guide](docs/USAGE.md).

---

## Collection Profiles

Choose a profile based on the authorization and requirements of the assessment.

| Profile | Coverage | Activity |
|---|---|---|
| `passive` | Passive discovery, DNS, archived URLs | No direct HTTP target probing intended |
| `standard` | Standard discovery, probing, crawling, and analysis | Moderate active activity |
| `deep` | Extended discovery, additional ports, Nuclei and screenshots | Highest activity |

**Important:** Profile names do not determine authorization. Review the stages and restrictions of every engagement before execution.

---

## Reports & Dashboard

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/report-dark.png">
  <img src="docs/images/report-light.png" alt="Ultimate Recon HTML dashboard showing reconnaissance metrics, leads, hosts, technologies and findings" width="100%">
</picture>

The generated `report.html` provides a centralized view of reconnaissance results.

### Dashboard sections

| Section | Description |
|---|---|
| Overview | Main metrics and execution summary |
| Leads | Prioritized investigation opportunities |
| Findings | Detected security signals |
| Hosts | Discovered and probed assets |
| URLs | Collected and categorized URLs |
| Changes | Differences between historical runs |
| Run | Execution details and stage status |

### Report capabilities

- Searchable tables.
- Filtering.
- Pagination.
- Detailed lead inspection.
- Scoring explanations.
- Evidence references.
- Offline accessibility.

The HTML report is self-contained and does not depend on external CDN resources.

---

## Project Structure

```text
ultimate_recon/
│
├── recon.sh
│
├── lib/
│   └── analyze.py
│
├── docs/
│   ├── USAGE.md
│   ├── assets/
│   └── images/
│
├── tests/
│   └── stubs/
│
├── legacy/
│
├── scope.txt
├── recon.conf
├── install.sh
├── examples.sh
│
├── TASKS.md
├── RECON_IMPROVEMENT_ROADMAP.md
│
├── raw/
├── state/
│
└── README.md
```

| Component | Responsibility |
|---|---|
| `recon.sh` | Main pipeline orchestration |
| `lib/analyze.py` | Analysis, filtering, clustering, scoring, history, reporting |
| `docs/` | Documentation and visual assets |
| `tests/` | Tests and offline tool stubs |
| `legacy/` | Previous implementations |
| `scope.txt` | Authorized asset scope |
| `recon.conf` | Optional configuration |
| `raw/` | Preserved collection output |
| `state/` | Historical reconnaissance data |

Generated data and reports are organized within the relevant target workspace. See the [Usage Guide](docs/USAGE.md) for the exact workspace layout.

---

## Testing & Project Maturity

The project includes an automated test suite and offline execution checks.

Run:

```bash
bash tests/run.sh
```

The documented development verification includes:

| Area | Status |
|---|---|
| Python unit tests | Verified in the reported test run |
| Shell checks | ShellCheck verification reported clean |
| Offline end-to-end tests | 53/53 reported checks passed |
| External tool integrations | Requires environment-specific verification |
| Full installation on Linux | Not yet independently verified |
| Complete live bug bounty assessment | Not yet independently verified |

These results describe the reported development test state, not a guarantee that every integration works in every environment.

### Known limitations

- Results depend on installed external tools.
- Passive coverage depends on available providers and API configuration.
- Live target responses may differ from offline test environments.
- Some optional integrations may be skipped.
- Scoring prioritizes leads but cannot establish exploitability.
- Real-world testing remains necessary to validate integrations and coverage.

Ultimate Recon is a personal open-source development project and is not a commercially supported security product.

---

## Documentation

Explore the project documentation:

| Document | Purpose |
|---|---|
| [Usage Guide](docs/USAGE.md) | CLI options, configuration, scope, scoring, workspace and troubleshooting |
| [Implementation Tasks](TASKS.md) | Development tasks and implementation progress |
| [Improvement Roadmap](RECON_IMPROVEMENT_ROADMAP.md) | Project evolution and future improvements |

---

## Responsible Use

<details open>
<summary><strong>⚖ Legal, Ethical & Responsible Use Policy</strong></summary>

### Purpose

Ultimate Recon is developed for:

- Authorized security research.
- Defensive security assessments.
- Legitimate bug bounty participation.
- Educational cybersecurity activities.
- Security testing conducted with appropriate permission.

It is a reconnaissance and analysis tool. It does not grant permission to interact with any system.

### 1. Authorization is mandatory

You must:

- Obtain explicit authorization before testing systems belonging to others.
- Follow the exact scope published by bug bounty programs.
- Respect all program-specific restrictions and testing policies.
- Verify that every target is covered by your authorization.
- Obtain separate permission when required for third-party infrastructure.
- Stop testing when authorization is withdrawn or becomes unclear.

A company domain, public IP address, or accessible service is not automatically an authorized target.

### 2. Prohibited activities

Using Ultimate Recon for any of the following is prohibited:

- Unauthorized scanning or reconnaissance.
- Unauthorized access or exploitation.
- Attempting to compromise systems outside approved scope.
- Denial of service or disruptive traffic generation.
- Collecting or exposing private or confidential information without authorization.
- Bypassing security controls or program restrictions.
- Harassment, surveillance, or malicious targeting.
- Any activity that violates applicable laws or regulations.

### 3. Operational responsibility

When conducting authorized assessments:

- Prefer passive reconnaissance when appropriate.
- Verify scope before executing active stages.
- Use conservative request rates.
- Respect rate limits and testing windows.
- Avoid unnecessary requests.
- Do not perform destructive tests without explicit permission.
- Secure collected data, reports, and credentials.
- Redact sensitive information before sharing results.
- Never publish confidential findings without permission.
- Immediately stop if unexpected disruption occurs.

### 4. Third-party tools and services

Ultimate Recon orchestrates external tools and may interact with external data providers and infrastructure.

Each dependency and service has its own terms, policies, and limitations.

Users are responsible for understanding the implications of using those services and ensuring that their activity remains authorized.

### 5. Disclaimer and limitation of liability

This software is provided on an "AS IS" basis, without warranties of any kind, to the extent permitted by applicable law.

The author and contributors:

- Do not authorize or encourage illegal activity.
- Do not grant permission to test any target.
- Are not responsible for how users operate the software.
- Are not responsible for unauthorized use, misuse, damages, or legal consequences arising from user activities, to the extent permitted by applicable law.

**You are solely responsible for your actions, your testing environment, and compliance with applicable laws, regulations, authorization agreements, and bug bounty program policies.**

Using this software means accepting responsibility for its proper and lawful use.

</details>

---

## Contributing

Contributions that improve reliability, maintainability, documentation, and useful reconnaissance capabilities are welcome.

Before submitting a contribution:

1. Review the existing architecture and documentation.
2. Run the current test suite.
3. Add tests for new functionality.
4. Keep `lib/analyze.py` dependent on the Python standard library only.
5. Preserve scope enforcement.
6. Document new configuration options and dependencies.
7. Avoid introducing unnecessary network activity or destructive behavior.

For security-related issues, do not publish sensitive vulnerability details in public issues. Use GitHub's private vulnerability reporting feature if available, or request a private reporting channel.

---

## Built With

Ultimate Recon integrates established open-source tools and services.

| Project | Purpose |
|---|---|
| [ProjectDiscovery](https://github.com/projectdiscovery) | Reconnaissance, probing, crawling and security checks |
| [Subfinder](https://github.com/projectdiscovery/subfinder) | Subdomain discovery |
| [DNSX](https://github.com/projectdiscovery/dnsx) | DNS resolution |
| [HTTPX](https://github.com/projectdiscovery/httpx) | HTTP probing |
| [Katana](https://github.com/projectdiscovery/katana) | Web crawling |
| [Nuclei](https://github.com/projectdiscovery/nuclei) | Template-based security checks |
| [Jsluice](https://github.com/BishopFox/jsluice) | JavaScript analysis |
| [Gowitness](https://github.com/sensepost/gowitness) | Screenshots |
| [GAU](https://github.com/lc/gau) | Archived URL collection |
| [Arjun](https://github.com/s0md3v/Arjun) | Parameter discovery |
| [crt.sh](https://crt.sh/) | Certificate transparency |
| [Wayback Machine](https://web.archive.org/) | Historical web resources |

Ultimate Recon orchestrates these tools; it does not claim ownership of their implementations.

Review the licensing and terms of every dependency independently.

---

## License

There is currently no `LICENSE` file in the repository.

Consequently, no open-source license has been formally granted. Do not assume that the project is MIT-licensed or that unrestricted redistribution and modification are permitted.

Refer to the repository owner for licensing information.

---

<div align="center">

<img src="docs/assets/logo-light.svg" alt="Ultimate Recon logo" width="112">

### Discover broadly. Prioritize intelligently. Investigate responsibly.

Evidence-driven reconnaissance for security researchers.

**Built with a focus on signal, evidence, and responsible security research.**

[Back to top](#ultimate-recon)

</div>