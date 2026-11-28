#!/usr/bin/env bash
# Ultimate Recon v4 installer: system packages, a current Go toolchain, and exactly the tools recon.sh uses.
# Usage: ./install.sh [--minimal]    (--minimal = subfinder, dnsx, httpx only)
set -uo pipefail

MIN_GO_MINOR=24   # current ProjectDiscovery releases need Go 1.24+
MINIMAL=false
[[ "${1:-}" == "--minimal" ]] && MINIMAL=true

info() { printf '[*] %s\n' "$*"; }
ok() { printf '[+] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }

SUDO=""
[[ $EUID -ne 0 ]] && have sudo && SUDO=sudo

# ---- 1. system packages (python3 for lib/analyze.py, gcc for jsluice's CGO build)
if have apt-get; then
    info "Installing packages with apt"
    $SUDO apt-get update -y && $SUDO apt-get install -y curl git python3 gcc tar
elif have dnf; then
    info "Installing packages with dnf"
    $SUDO dnf install -y curl git python3 gcc tar
elif have brew; then
    info "Installing packages with brew"
    brew install curl git python3
else
    warn "Unknown package manager: install curl, git, python3 (3.8+) and gcc yourself"
fi

# ---- 2. Go toolchain
go_ok() {
    have go || return 1
    local v
    v=$(go env GOVERSION 2>/dev/null)   # e.g. go1.24.3
    v=${v#go}
    [[ ${v%%.*} -gt 1 || ( ${v%%.*} -eq 1 && $(echo "$v" | cut -d. -f2) -ge $MIN_GO_MINOR ) ]]
}
if ! go_ok; then
    os=$(uname -s | tr '[:upper:]' '[:lower:]')
    arch=$(uname -m); case $arch in x86_64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; esac
    if [[ "$os" == linux ]]; then
        ver=$(curl -fsSL 'https://go.dev/VERSION?m=text' | head -1)
        [[ "$ver" == go1.* ]] || { warn "Could not look up the latest Go version"; exit 1; }
        info "Installing $ver ($os/$arch) to /usr/local/go"
        tmp=$(mktemp -d)
        curl -fsSL "https://go.dev/dl/$ver.$os-$arch.tar.gz" -o "$tmp/go.tgz" || { warn "Go download failed"; exit 1; }
        $SUDO rm -rf /usr/local/go && $SUDO tar -C /usr/local -xzf "$tmp/go.tgz"
        rm -rf "$tmp"
        export PATH="/usr/local/go/bin:$PATH"
    else
        warn "Install Go 1.$MIN_GO_MINOR+ from https://go.dev/dl/ (or 'brew install go'), then rerun"
        exit 1
    fi
fi
ok "Go: $(go env GOVERSION)"
GOBIN_DIR="$(go env GOPATH)/bin"
export PATH="$GOBIN_DIR:$PATH"

# ---- 3. tools used by recon.sh
TOOLS=(
    "subfinder github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest"
    "dnsx github.com/projectdiscovery/dnsx/cmd/dnsx@latest"
    "httpx github.com/projectdiscovery/httpx/cmd/httpx@latest"
)
if [[ "$MINIMAL" == false ]]; then
    TOOLS+=(
        "katana github.com/projectdiscovery/katana/cmd/katana@latest"
        "urlfinder github.com/projectdiscovery/urlfinder/cmd/urlfinder@latest"
        "alterx github.com/projectdiscovery/alterx/cmd/alterx@latest"
        "nuclei github.com/projectdiscovery/nuclei/v3/cmd/nuclei@latest"
        "notify github.com/projectdiscovery/notify/cmd/notify@latest"
        "gowitness github.com/sensepost/gowitness@latest"
        "jsluice github.com/BishopFox/jsluice/cmd/jsluice@latest"
    )
fi
failed=()
for entry in "${TOOLS[@]}"; do
    name=${entry%% *} pkg=${entry#* }
    info "go install $name"
    if [[ "$name" == jsluice ]]; then
        CGO_ENABLED=1 go install "$pkg" || failed+=("$name (needs gcc: CGO tree-sitter)")
    else
        go install "$pkg" || failed+=("$name")
    fi
done

# ---- 4. checks
chmod +x recon.sh 2>/dev/null
if have httpx && ! httpx -version 2>&1 | grep -qi projectdiscovery; then
    warn "'httpx' on PATH is not ProjectDiscovery httpx (likely Python httpx)."
    warn "Put $GOBIN_DIR first in PATH, or run recon.sh with HTTPX_BIN=$GOBIN_DIR/httpx"
fi
case ":$PATH:" in *":$GOBIN_DIR:"*) ;; *) warn "Add to your shell profile: export PATH=\"$GOBIN_DIR:\$PATH\"" ;; esac
if [[ ! -f "$HOME/.config/subfinder/provider-config.yaml" ]] || ! grep -Eq '^[[:space:]]*-[[:space:]]*[^[:space:]]' "$HOME/.config/subfinder/provider-config.yaml"; then
    warn "No subfinder API keys yet: add them to ~/.config/subfinder/provider-config.yaml (biggest coverage win)."
fi

echo
for entry in "${TOOLS[@]}"; do
    name=${entry%% *}
    if [[ -x "$GOBIN_DIR/$name" ]]; then ok "$name"; else warn "$name missing"; fi
done
if [[ ${#failed[@]} -gt 0 ]]; then
    warn "Failed: ${failed[*]} (recon.sh skips missing tools and says so in TRIAGE.md)"
fi
ok "Done. Try: ./recon.sh -d example.com -s scope.txt   (see ./recon.sh --help)"
