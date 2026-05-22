#!/bin/bash

# ==========================================
# Ultimate Recon Framework v3.0 - Installer
# Author: Abdullah (AboudAdmin)
# ==========================================

# Colors
GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
dNC='\033[0m'

echo -e "${CYAN}"
cat <<'EOF'
  _    _ _ _   _                 _          
 | |  | | | | (_)               | |         
 | |  | | | |_ _ _ __ ___   __ _| |_ ___    
 | |  | | | __| | '_ ` _ \ / _` | __/ _ \   
 | |__| | | |_| | | | | | | (_| | ||  __/   
  \____/|_|\__|_|_| |_| |_|\__,_|\__\___|   
                                            
      RECON FRAMEWORK INSTALLER v3.0
EOF
echo -e "${NC}"

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# 1. Check OS
if [[ -f /etc/os-release ]]; then
    source /etc/os-release
    OS=$ID
else
    log_error "Unsupported OS. This script is designed for Linux (Debian/Ubuntu/Kali)."
    exit 1
fi

log_info "Detected OS: $PRETTY_NAME"

# 2. Install System Dependencies
log_info "Installing system dependencies..."
if [[ "$OS" == "kali" || "$OS" == "ubuntu" || "$OS" == "debian" ]]; then
    sudo apt-get update -y
    sudo apt-get install -y curl jq git gcc make libpcap-dev unzip
else
    log_warn "Manual dependency installation required for non-Debian based systems."
    log_warn "Please ensure you have: curl, jq, git, gcc, make, libpcap-dev"
fi

# 3. Check/Install Golang
if ! command -v go &>/dev/null; then
    log_info "Golang not found. Installing latest version..."
    wget https://go.dev/dl/go1.21.6.linux-amd64.tar.gz
    sudo rm -rf /usr/local/go && sudo tar -C /usr/local -xzf go1.21.6.linux-amd64.tar.gz
    rm go1.21.6.linux-amd64.tar.gz
    
    # Update Path
    echo 'export PATH=$PATH:/usr/local/go/bin:$HOME/go/bin' >> ~/.bashrc
    echo 'export PATH=$PATH:/usr/local/go/bin:$HOME/go/bin' >> ~/.zshrc
    export PATH=$PATH:/usr/local/go/bin:$HOME/go/bin
else
    log_success "Golang is already installed: $(go version)"
fi

# 4. Install Go Tools
log_info "Installing Go-based Recon Tools..."
GO_TOOLS=(
    "github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest"
    "github.com/projectdiscovery/httpx/cmd/httpx@latest"
    "github.com/projectdiscovery/nuclei/v3/cmd/nuclei@latest"
    "github.com/projectdiscovery/notify/cmd/notify@latest"
    "github.com/tomnomnom/anew@latest"
    "github.com/tomnomnom/waybackurls@latest"
)

for tool in "${GO_TOOLS[@]}"; do
    tool_name=$(echo $tool | awk -F/ '{print $NF}' | cut -d@ -f1)
    log_info "Installing $tool_name..."
    go install -v "$tool"
    if [ $? -eq 0 ]; then
        log_success "$tool_name installed."
    else
        log_error "Failed to install $tool_name"
    fi
done

# 5. Setup Permissions
log_info "Setting up permissions..."
chmod +x ultimate-recon-v3.sh
chmod +x lib/*.sh

# 6. Final Check
log_success "Installation Complete! 🚀"
echo -e "${YELLOW}NOTE:${NC} Please run 'source ~/.bashrc' or 'source ~/.zshrc' to update your PATH if you just installed Go."
echo -e "${GREEN}Usage:${NC} ./ultimate-recon-v3.sh -d example.com"
