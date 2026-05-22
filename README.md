# ⚡ Ultimate Recon Framework v3.1
> **The Speed-First, Signal-Focused Reconnaissance Engine**

[![Version](https://img.shields.io/badge/version-3.1-00d2ff.svg)](https://github.com/AboudAdmin/ultimate_recon)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-linux-lightgrey.svg)](https://www.gnu.org/software/bash/)
[![Made with Bash](https://img.shields.io/badge/made%20with-bash-blue.svg)](https://www.gnu.org/software/bash/)

---

<p align="center">
  <img src="https://media.giphy.com/media/v1.Y2lkPTc5MGI3NjExMjR4MXZ4a3Z4a3Z4a3Z4a3Z4a3Z4a3Z4a3Z4a3Z4a3Z4a3Z4/3o7TKSjRrfIPjeiVyQ/giphy.gif" width="100%" height="200" alt="Cyberpunk Header" style="object-fit:cover; border-radius: 10px;">
</p>

## 🚀 Overview
**Ultimate Recon Framework** is an ultra-fast, automated reconnaissance engine designed for **Bug Bounty Hunters** and **Red Teamers**. 

Unlike traditional tools that dump millions of useless lines, Ultimate Recon focuses on **Signal over Noise**. It uses a parallel processing engine, smart asset scoring, and incremental diffing to tell you exactly *where* to look.

---

## 🔥 New in v3.1

### 📊 Interactive Cyberpunk Dashboard
Forget browsing text files. Detailed, interactive HTML reports with:
- **Charts & Graphs**: Asset distribution, tech stack analysis.
- **Smart Tables**: Sort by "Asset Score", filter live hosts, or find standard vulnerabilities.
- **Visualization**: Instant insight into the attack surface.

### 🔄 Incremental Diff Mode
Stop wasting time rescanning the same assets.
- **Diff Logic**: Automatically compares with previous scans.
- **New Assets Only**: The pipeline processes *only* what's new.
- **Alerting**: Know immediately when a *new* subdomain pops up.

### 🛠️ One-Click Header Installation
New `install.sh` script sets up your entire environment (Go, Tools, Dependencies) in seconds.

---

## ⚡ Features

### 🧠 Asset Intelligence
- **Automatic Scoring**: Assets are scored (0-100) based on value (API, Admin, Login).
- **Quick Wins**: Automatically flags exposed config files (`.env`, `.git`), open redirects, and API docs.
- **Smart Tagging**: Classifies assets as `api`, `login`, `admin`, `upload`, etc.

### 🛡️ Smart Noise Filtering
- **Garbage Removal**: Automatically filters out irrelevant subdomains and cloud noise.
- **Soft 404 Detection**: Identifies and removes fake "Live" pages.
- **Deduplication**: Ensures you only see unique, actionable results.

---

## 📥 Installation

Setup is now effortless. Works on Kali, Ubuntu, and Debian.

```bash
# 1. Clone the repository
git clone https://github.com/AboudAdmin/ultimate_recon.git
cd ultimate_recon

# 2. Run the Installer
chmod +x install.sh
./install.sh
```
*The installer automatically handles Go, Nuclei, Subfinder, and all dependencies.*

---

## 🚀 Usage

### 🏎️ Standard Scan (Fast Mode)
Best for first-time scans. Runs everything in parallel.
```bash
./ultimate-recon-v3.sh -d example.com
```

### 🔄 Incremental Scan (Diff Mode)
Best for monitoring. Only scans **new** subdomains found since the last run.
```bash
./ultimate-recon-v3.sh -d example.com --diff
```

### ☢️ Vulnerability Scan (Nuclei)
Enable the optional vulnerability scanner for high-value targets.
```bash
./ultimate-recon-v3.sh -d example.com --enable-nuclei
```

---

## 📂 Output & Reporting

Results are organized for maximum efficiency:

### 1. The Interactive Report 📊
Open `recon_example.com/report.html` in your browser.
- **View Assets**: Filter by status, tech, or tags.
- **Analyze**: See charts of technology usage.
- **Export**: detailed CSV exports.

### 2. Directory Structure
```text
recon_example.com/
├── report.html              # 🔥 Interactive Dashboard
├── assets.jsonl             # 🧠 Complete Asset Database (JSON Lines)
├── .index/
│   └── high_value.idx       # 🎯 High-Value Targets (APIs, Logins)
├── reports/
│   └── quick_wins.txt       # ⚡ Immediate Opportunities
├── subdomains/
│   ├── all.txt              # All discovered subdomains
│   ├── new.txt              # ✨ New subdomains (Diff Mode)
│   └── live.txt             # Live HTTP hosts
├── urls/
│   ├── js/                  # Extracted JavaScript files
│   └── api/                 # Extracted API endpoints
└── nuclei/
    └── results.txt          # Vulnerability findings
```

---

## 📊 Asset Database (`assets.jsonl`)
The core of v3.1 is the **Asset Database**. Every discovery is stored as a rich JSON object, ready for piping into other tools.

```json
{
  "url": "https://api.example.com/v1/user",
  "source": "api-extraction",
  "score": 85,
  "asset_type": "api",
  "http_status": 200,
  "tech_stack": ["nginx", "express"],
  "tags": ["authentication", "high-value"]
}
```

Query it like a pro with `jq`:
```bash
# Find all admin panels with status 200
cat assets.jsonl | jq 'select(.asset_type=="admin" and .http_status==200)'
```

---

## 🤝 Contributing
Contributions are welcome! Please feel free to submit a Pull Request.

## 📄 License
MIT License - See [LICENSE](LICENSE) file for details.

---

**Made with ❤️ for the Bug Bounty Community**  
*Happy Hunting! 🎯*
