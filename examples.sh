#!/usr/bin/env bash
# Quick-start examples for Ultimate Recon v4, plus a check of which tools are installed.
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1

cat <<'EOF'
Ultimate Recon v4 — examples (replace example.com and scope.txt with your program's)

  printf '*.example.com\nexample.com\n!corp.example.com\n' > scope.txt

  ./recon.sh -d example.com -s scope.txt                       # standard profile
  ./recon.sh -d example.com -p passive                         # no traffic to the target, no scope file needed
  ./recon.sh -d example.com -s scope.txt -p deep --nuclei      # + permutations, ports, nuclei, screenshots
  ./recon.sh -d example.com -s scope.txt --rate 10 --header 'X-Bug-Bounty: yourhandle'
  ./recon.sh -d example.com --resume                           # continue an interrupted run
  ./recon.sh -d example.com --analyze-only                     # re-score without network traffic
  ./recon.sh -d example.com -s scope.txt --webhook URL         # alert on new high-signal items

Then open recon_example.com/TRIAGE.md

Installed tools:
EOF

if python3 -c 1 >/dev/null 2>&1 || python -c 'import sys; sys.exit(sys.version_info < (3, 8))' >/dev/null 2>&1; then
    echo "  ok python 3"
else
    echo "  -  python 3.8+ (required)"
fi
for t in curl subfinder dnsx httpx katana urlfinder gau jsluice nuclei alterx gowitness notify; do
    if ! command -v "$t" >/dev/null 2>&1; then
        printf '  -  %s\n' "$t"
    elif [[ $t == httpx ]] && ! httpx -version 2>&1 </dev/null | grep -qi projectdiscovery; then
        printf '  !  httpx (not ProjectDiscovery httpx: set HTTPX_BIN)\n'
    else
        printf '  ok %s\n' "$t"
    fi
done
echo "Missing tools are skipped; ./install.sh installs them."
