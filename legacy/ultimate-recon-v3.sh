#!/bin/bash

# ==========================================
# Ultimate Recon Framework v3.0
# Ultra-Fast Bug Bounty Reconnaissance
# Speed-Optimized Intelligence Gathering
# Author: Abdullah (AboudAdmin)
# ==========================================

set -o pipefail

# Script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ================== COLORS ==================
GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
PURPLE='\033[0;35m'
GRAY='\033[0;90m'
NC='\033[0m'

# Enhanced colors
BRAND_CYAN='\033[38;5;51m'
BRAND_PURPLE='\033[38;5;141m'
SUCCESS='\033[38;5;46m'
PROGRESS='\033[38;5;39m'
WARNING='\033[38;5;220m'
ERROR='\033[38;5;196m'
INFO='\033[38;5;153m'
DIM='\033[2m'
BOLD='\033[1m'
UNDER='\033[4m'

# ================== GLOBAL VARIABLES ==================
DOMAIN=""
OUTPUT_DIR=""
THREADS=50
QUIET_MODE=false
ENABLE_NUCLEI=false
START_TIME=""
END_TIME=""
FAST_MODE=true  # v3.0 is fast by default
FAST_MODE=true  # v3.0 is fast by default
STREAM_MODE=true  # Enable real-time streaming
USE_DASHBOARD=true # Enable TUI Dashboard by default

# ================== ENHANCED BANNER ==================
print_banner() {
    if [[ "$QUIET_MODE" == "false" ]]; then
        clear
        echo -e "${BRAND_CYAN}"
        cat <<'EOF'
                       $ cat fsociety00.dat

⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢀⣀⣤⣤⣤⣤⣤⣄⡀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣠⣴⣾⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣦⣄⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠐⡈⠐⠠⢁⠂⠐⢀⣾⣿⡿⠿⠿⠿⣿⣿⣿⣿⣿⡿⠟⠛⠛⠿⣷⡄⢀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠐⠠⢁⠂⠄⠀⣛⠀⡟⢁⣠⣄⠀⠀⠀⠙⢻⡟⠉⠀⠀⢀⣴⣦⣬⠃⣬⣅⠀⢂⠐⡀⢂⠐⠠⠀⠄⠠⠀⠄⠠⢀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⡁⢂⠈⠀⠾⡛⢱⡿⢿⣿⣿⣿⣦⣄⣠⣼⣷⣤⣤⣶⠿⠿⢿⣟⠆⢉⡛⠆⠀⢂⠐⠠⠈⠄⠡⠈⠄⠡⢈⠐⡀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⡐⢀⠂⢠⣾⡟⣸⣰⡿⠁⠀⠀⠙⣿⡇⣿⣿⠸⣿⠁⢀⣀⣀⣙⡸⠎⢿⡆⠀⠂⠌⠠⠁⠌⠠⠁⠌⡐⢀⠂⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠠⠀⠄⠀⠟⡸⢛⣤⣼⣿⣿⣿⣤⣼⠇⣿⣿⠀⢧⣿⣿⣿⣿⣿⣿⣧⣄⠃⠀⢃⠘⡀⢃⠘⡀⠃⠄⠠⢀⠘⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⢂⠡⠈⠄⢈⡾⠋⢹⣿⣿⣿⣿⡟⢡⣴⣿⣿⣷⣦⡙⢿⣿⣿⣿⣿⠀⠙⠀⠈⡀⢂⠐⡀⠂⠄⠡⢈⠐⡀⠂⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠄⢂⠡⠀⢸⠀⠀⢸⣿⣿⣿⣿⡀⣿⣿⣿⣿⣿⣿⡇⠸⢿⣿⣿⡟⠀⠀⠀⠀⡐⢀⠂⠄⠡⢈⠐⡀⢂⠐⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠈⠄⡐⠠⠀⠀⠀⠀⠙⠋⠉⠀⠀⠉⠉⠙⠛⠋⠉⠀⠀⠀⠀⠁⠀⠀⠀⠀⢀⠐⠠⠈⠄⡁⢂⠐⡀⠂⠄⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⢈⠐⠠⠁⠄⠀⠀⡀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢀⠀⠀⠀⢀⣀⠀⠀⢀⠂⠌⠠⢁⠂⡐⢀⠂⠄⠡⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠠⠈⠄⠡⢈⠐⡀⠸⣿⣦⡀⠀⠀⠛⠒⠚⠛⠛⠛⠛⠀⢀⣴⣿⠃⠀⠌⡀⠂⠌⡐⢀⠂⡐⠠⠈⠄⡁⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠡⢈⠐⡀⠂⠄⠀⢻⣿⣿⣷⣶⣦⣤⣤⣤⣤⣤⣶⣾⣿⣿⡿⠀⠐⠠⢀⠁⢂⠐⡀⠂⠄⠡⢈⠐⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠈⡐⢀⠂⠄⠡⠈⠄⠘⣿⣿⠿⣿⣿⣿⣿⣿⣿⣿⣿⡟⣿⡿⠃⠀⠌⡐⠠⠈⠄⠂⠄⠡⢈⠐⠠⠈⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⡐⠠⠈⠄⠡⢈⠐⠀⠀⠙⠃⣿⣿⣿⣿⣿⣿⣿⣿⡗⠋⠀⣤⠀⠀⠀⠡⠈⠄⠡⢈⠐⠠⠈⠄⡁⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠄⠡⠈⠄⡁⠂⠀⠀⣤⡀⠀⢻⣿⣿⣿⣿⣿⣿⣿⠇⣠⣾⣿⠀⣰⠀⠀⠀⣈⡀⠀⠈⠀⠁⠂⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⡈⠄⠁⠂⠀⠀⠀⠀⢻⣿⣷⠬⠉⠉⠉⠉⠉⠉⠀⠚⢿⣿⣿⢀⣿⡀⠀⠀⢹⣿⣿⣿⣿⣶⡶⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⢀⣀⣀⠀⠀⠀⠀⢸⣧⠘⣿⡇⠀⠀⠀⠀⠀⠀⠀⠀⠀⢸⣿⡇⣾⣿⡇⠀⠁⠀⢻⣿⣿⣿⣿⠇⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⢸⣟⡿⠀⠀⠀⠀⣿⣿⣦⠘⣿⣶⠖⣠⠆⠀⠀⢳⣤⡙⢿⣟⣼⣿⣿⡇⠀⠐⡀⠈⣿⣿⣿⣿⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠘⣿⠃⠀⠀⠀⠀⢿⣿⣿⣷⣌⣿⣾⠏⠀⡀⠀⠸⡿⠿⠾⠿⠿⠿⠿⠷⠀⠀⠄⠀⠸⣿⣿⡇⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⡇⠀⠀⢠⠀⠀⠈⠉⠉⠉⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⡄⢠⠀⡄⣴⠀⠀⡄⠐⠀⠀⢻⣿⠁⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠁⠀⠀⠠⠀⠀⠀⠀⢀⠀⠠⠀⠄⢂⠐⠠⢈⠐⡈⠐⡀⢂⠐⠘⢷⡭⠂⠄⡁⢂⠀⠈⡟⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠡⠐⠠⠈⡐⠠⠈⠄⠡⠈⠄⡈⠐⡀⠂⠄⠡⠐⠠⠨⠄⠆⠠⠌⠠⠐⠠⢀⠀⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⣿⡿⠿⠿⠀⣼⡿⠿⣿⡆⢠⣿⠿⢿⣷⠀⣼⡿⠿⣿⡆⢸⣿⠀⣿⡿⠿⠿⠀⠾⢿⣿⠿⠇⠘⣿⡄⣰⡿⠁⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⣿⣧⣤⡄⠀⢿⣧⣤⣤⡁⢨⣿⠀⢀⣿⠀⣿⡇⠀⠀⠁⢸⣿⠀⣿⣧⣤⡄⠀⠀⢸⣿⠀⠀⠀⠘⢿⣿⠁⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⣿⡏⠁⠁⠀⣤⣍⣈⣿⡇⢸⣿⣀⣀⣿⠀⣿⣇⣀⣤⡄⢸⣿⠀⣿⣇⣉⣀⠀⠀⢸⣿⠀⠀⠀⠀⢸⣯⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠛⠃⠀⠀⠀⠙⠛⠛⠛⠁⠀⠛⠛⠛⠋⠀⠘⠛⠛⠛⠁⠘⠛⠀⠛⠛⠛⠛⠀⠀⠘⠛⠀⠀⠀⠀⠘⠋⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀

                                                              
        echo -e "${NC}"
        echo ""
        echo -e "        ${BOLD}${BRAND_CYAN}╔══════════════════════════════════════════════════════╗${NC}"
        echo -e "        ${BOLD}${BRAND_CYAN}║${NC}  ${BRAND_PURPLE}${BOLD}ULTIMATE RECON FRAMEWORK${NC} ${BRAND_CYAN}${BOLD}v3.0 ⚡${NC}         ${BRAND_CYAN}${BOLD}║${NC}"
        echo -e "        ${BOLD}${BRAND_CYAN}║${NC}  ${DIM}Ultra-Fast Bug Bounty Intelligence${NC}           ${BRAND_CYAN}${BOLD}║${NC}"
        echo -e "        ${BOLD}${BRAND_CYAN}╚══════════════════════════════════════════════════════╝${NC}"
        echo -e "        ${DIM}by Abdullah (AboudAdmin)${NC}"
        echo ""
        echo -e "        ${SUCCESS}⚡ Speed-Optimized${NC} | ${INFO}📊 Signal-Focused${NC} | ${BRAND_PURPLE}🎯 Bug Bounty Ready${NC}"
        echo ""
        
        sleep 0.5
    fi
}

# ================== LOGGING ==================
log_info() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [INFO] $1" >> "logs/scan.log"
    
    if [[ "$QUIET_MODE" == "false" ]]; then
        echo -e "${INFO}⚡${NC} $1"
    fi
}

log_success() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [SUCCESS] $1" >> "logs/scan.log"
    
    if [[ "$QUIET_MODE" == "false" ]]; then
        echo -e "${SUCCESS}✔${NC} $1"
    fi
}

log_warning() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [WARNING] $1" >> "logs/scan.log"
    
    if [[ "$QUIET_MODE" == "false" ]]; then
        echo -e "${WARNING}⚠${NC} $1"
    fi
}

log_error() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [ERROR] $1" >> "logs/scan.log"
    echo "[$timestamp] [ERROR] $1" >> "logs/errors.log"
    
    echo -e "${ERROR}✗ ERROR:${NC} $1" >&2
}

# ================== HELP ==================
show_help() {
    cat <<EOF
${BRAND_CYAN}${BOLD}Ultimate Recon Framework v3.0${NC}

${YELLOW}Usage:${NC}
  ./ultimate-recon-v3.sh [OPTIONS]

${YELLOW}Required:${NC}
  -d, --domain DOMAIN       Target domain to scan

${YELLOW}Optional:${NC}
  -o, --output DIR          Custom output directory (default: recon_<domain>)
  -t, --threads NUM         Number of threads (default: 50)
  -q, --quiet               Minimal console output
  --enable-nuclei           Enable optional vulnerability scanning
  --clear-cache             Clear all caches before scanning
  -h, --help                Show this help message

${YELLOW}Examples:${NC}
  ./ultimate-recon-v3.sh -d example.com
  ./ultimate-recon-v3.sh -d example.com --enable-nuclei
  ./ultimate-recon-v3.sh -d example.com --diff  (Scan only new assets)
  ./ultimate-recon-v3.sh -d example.com -t 100 --quiet

${YELLOW}Speed Features:${NC}
  ⚡ Parallel subdomain discovery (multiple sources simultaneously)
  📊 Incremental streaming (results appear within seconds)
  🎯 Intelligent noise filtering (high-value assets only)
  💾 Smart caching (30-50% faster on repeat scans)
  🔌 Isolated vulnerability scanning (optional, non-blocking)

EOF
    exit 0
}

# ================== ARGUMENT PARSING ==================
parse_arguments() {
    if [[ $# -eq 0 ]]; then
        show_help
    fi
    
    while [[ $# -gt 0 ]]; do
        case $1 in
            -d|--domain)
                DOMAIN="$2"
                shift 2
                ;;
            -o|--output)
                OUTPUT_DIR="$2"
                shift 2
                ;;
            -t|--threads)
                THREADS="$2"
                shift 2
                ;;
            -q|--quiet)
                QUIET_MODE=true
                shift
                ;;
            --enable-nuclei)
                ENABLE_NUCLEI=true
                shift
                ;;
            --clear-cache)
                CLEAR_CACHE=true
                shift
                ;;
            --diff)
                DIFF_MODE=true
                shift
                ;;
            -h|--help)
                show_help
                ;;
            *)
                echo -e "${RED}Unknown option: $1${NC}"
                echo "Use -h or --help for usage information"
                exit 1
                ;;
        esac
    done
    
    if [[ -z "$DOMAIN" ]]; then
        echo -e "${RED}Error: Domain is required${NC}"
        echo "Use: ./ultimate-recon-v3.sh -d example.com"
        exit 1
    fi
    
    # Sanitize domain
    DOMAIN=$(echo "$DOMAIN" | sed 's~http[s]*://~~' | sed 's~/.*~~')
    
    if [[ -z "$OUTPUT_DIR" ]]; then
        OUTPUT_DIR="recon_$DOMAIN"
    fi
}

# ================== SETUP ==================
setup_directories() {
    log_info "Preparing workspace..."
    
    mkdir -p "$OUTPUT_DIR"/{subdomains,urls,nuclei,logs,meta,results,cache,.index}
    
    cd "$OUTPUT_DIR" || exit 1
    
    log_success "Workspace initialized: $OUTPUT_DIR"
}

# ================== CHECK TOOLS ==================
check_required_tools() {
    local required=(curl jq)
    local recon_tools=(subfinder httpx)
    local missing=()
    
    for tool in "${required[@]}" "${recon_tools[@]}"; do
        if ! command -v "$tool" &>/dev/null; then
            missing+=("$tool")
        fi
    done
    
    if [[ ${#missing[@]} -gt 0 ]]; then
        log_error "Missing required tools: ${missing[*]}"
        echo ""
        echo -e "${YELLOW}Install missing tools:${NC}"
        
        for tool in "${missing[@]}"; do
            case $tool in
                subfinder)
                    echo "  go install -v github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest"
                    ;;
                httpx)
                    echo "  go install -v github.com/projectdiscovery/httpx/cmd/httpx@latest"
                    ;;
                jq)
                    echo "  apt install jq  # or brew install jq"
                    ;;
            esac
        done
        
        exit 1
    fi
    
    log_success "All required tools ready"
}

# ================== MAIN EXECUTION ==================
main() {
    START_TIME=$(date '+%Y-%m-%d %H:%M:%S')
    
    parse_arguments "$@"
    print_banner
    
    echo -e "${INFO}🎯 Target:${NC} ${BOLD}$DOMAIN${NC}"
    echo -e "${INFO}⚡ Mode:${NC} ${SUCCESS}Ultra-Fast Reconnaissance${NC}"
    echo ""
    
    check_required_tools
    setup_directories
    
    # Load v3.0 modules
    log_info "Loading speed-optimized modules..."
    source "$SCRIPT_DIR/lib/asset-metadata.sh"
    source "$SCRIPT_DIR/lib/streaming.sh"
    source "$SCRIPT_DIR/lib/caching.sh"
    source "$SCRIPT_DIR/lib/recon-engine.sh"
    source "$SCRIPT_DIR/lib/noise-filter.sh"
    source "$SCRIPT_DIR/lib/intelligence.sh"
    source "$SCRIPT_DIR/lib/dashboard_v3.sh"
    source "$SCRIPT_DIR/lib/reporting.sh"
    
    # Initialize systems
    init_asset_db
    init_streaming
    init_streaming
    init_cache
    init_filters
    init_intelligence
    
    # Clear cache if requested
    if [[ "$CLEAR_CACHE" == "true" ]]; then
        log_info "Clearing cache..."
        clear_cache
    fi
    
    log_success "Speed engine initialized"
    echo ""
    
    # ==================== FAST RECON PHASE ====================
    echo -e "${BRAND_CYAN}╔═══════════════════════════════════════════════════╗${NC}"
    echo -e "${BRAND_CYAN}║${NC}  ${BOLD}PHASE 1: ULTRA-FAST RECONNAISSANCE${NC}              ${BRAND_CYAN}║${NC}"
    echo -e "${BRAND_CYAN}╚═══════════════════════════════════════════════════╝${NC}"
    echo ""
    
    # Start Dashboard
    if [[ "$USE_DASHBOARD" == "true" ]] && [[ "$QUIET_MODE" == "false" ]]; then
        init_dashboard
        start_dashboard_loop "$DOMAIN" &
        DASH_PID=$!
        # Trap to ensure cleanup
        trap "kill $DASH_PID 2>/dev/null; stop_dashboard; exit" SIGINT SIGTERM
    fi
    
    # Step 1: Parallel subdomain discovery
    
    
    # ==================== DIFF MODE LOGIC ====================
    # Initialize Diff Mode
    if [[ "$DIFF_MODE" == "true" ]]; then
        if [[ -f "subdomains/all.txt" ]]; then
            log_info "Running in Incremental Diff Mode..."
            mv subdomains/all.txt subdomains/prev.txt
        else
            log_warning "No previous scan found for diff mode. Running full scan."
            DIFF_MODE=false
        fi
    fi

    # Step 1: Parallel subdomain discovery
    parallel_subdomain_discovery "$DOMAIN" 60
    
    # Process Diff Results
    if [[ "$DIFF_MODE" == "true" ]]; then
        log_info "Calculating new assets..."
        
        # Compare current all.txt with prev.txt
        # lines unique to file1 (all.txt)
        comm -23 <(sort -u subdomains/all.txt) <(sort -u subdomains/prev.txt) > subdomains/new.txt
        
        local new_count=$(wc -l < subdomains/new.txt)
        
        if [[ $new_count -eq 0 ]]; then
            log_success "No new subdomains found since last scan."
            echo ""
            echo -e "${YELLOW}No changes detected.${NC}"
            
            # Restore previous file
            mv subdomains/prev.txt subdomains/all.txt
            exit 0
        else
            log_success "Found $new_count NEW subdomains!"
            echo -e "${SUCCESS}✨ Identified $new_count new assets to scan.${NC}"
            cp subdomains/new.txt subdomains/diff_results.txt
            
            # Update all.txt to be ONLY the new ones for the pipeline
            cp subdomains/new.txt subdomains/all.txt
            
            # Create a combined file for history
            cat subdomains/prev.txt subdomains/new.txt | sort -u > subdomains/all_combined.txt
        fi
    fi

    
    # Step 2: Streaming HTTP probe (starts immediately)
    streaming_http_probe "subdomains/all.txt" "$THREADS"
    
    # Step 3: JavaScript discovery (parallel)
    discover_javascript_files "subdomains/live.txt"
    
    # Step 4: API endpoint extraction
    extract_api_endpoints "urls/js/all.txt"
    
    # Step 5: Technology fingerprinting
    # Step 5: Technology fingerprinting
    fingerprint_technology "subdomains/live.txt"
    
    # Step 6: Asset Intelligence Analysis (New in v3.1)
    echo -e "${INFO}🧠 Analyzing asset intelligence...${NC}"
    identify_quick_wins
    
    echo ""
     
    # Stop Dashboard
    if [[ -n "$DASH_PID" ]]; then
        kill "$DASH_PID" 2>/dev/null
        stop_dashboard
    fi
    
    echo -e "${SUCCESS}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${SUCCESS}✨ FAST RECON COMPLETE${NC}"
    echo -e "${SUCCESS}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo ""
    
    # Display asset statistics
    echo -e "${BRAND_CYAN}╔═══════════════════════════════════════════════════╗${NC}"
    echo -e "${BRAND_CYAN}║${NC}  ${BOLD}ASSET INTELLIGENCE SUMMARY${NC}                     ${BRAND_CYAN}║${NC}"
    echo -e "${BRAND_CYAN}╠═══════════════════════════════════════════════════╣${NC}"
    
    get_asset_stats | while IFS= read -r line; do
        printf "${BRAND_CYAN}║${NC}  %-50s${BRAND_CYAN}║${NC}\n" "$line"
    done
    
    echo -e "${BRAND_CYAN}╚═══════════════════════════════════════════════════╝${NC}"
    echo ""
    
    # High-value assets
    local high_value_count=$(wc -l < .index/high_value.idx 2>/dev/null || echo "0")
    if [[ $high_value_count -gt 0 ]]; then
        echo -e "${SUCCESS}🎯 HIGH-VALUE TARGETS IDENTIFIED: $high_value_count${NC}"
        echo -e "${DIM}   View: cat .index/high_value.idx${NC}"
        echo ""
    fi
    
    # ==================== OPTIONAL NUCLEI ====================
    if [[ "$ENABLE_NUCLEI" == "true" ]]; then
        echo ""
        echo -e "${WARNING}╔═══════════════════════════════════════════════════╗${NC}"
        echo -e "${WARNING}║${NC}  ${BOLD}OPTIONAL: VULNERABILITY SCANNING${NC}               ${WARNING}║${NC}"
        echo -e "${WARNING}╚═══════════════════════════════════════════════════╝${NC}"
        echo ""
        
        if command -v nuclei &>/dev/null; then
            log_info "Running Nuclei on high-value targets..."
            
            # Only scan high-value, live targets
            get_high_value_assets | nuclei \
                -silent \
                -severity critical,high,medium \
                -rate-limit 150 \
                -timeout 10 \
                -bulk-size 25 \
                -stats -si 10 \
                -retries 1 \
                -o nuclei/results.txt 2>>logs/errors.log
            
            local vuln_count=$(wc -l < nuclei/results.txt 2>/dev/null || echo "0")
            log_success "Vulnerability scan complete: $vuln_count findings"
        else
            log_warning "Nuclei not installed, skipping vulnerability scan"
        fi
    else
        log_info "Nuclei scanning disabled (use --enable-nuclei to enable)"
    fi
    
    # ==================== FINAL SUMMARY ====================
    END_TIME=$(date '+%Y-%m-%d %H:%M:%S')
    
    cleanup_streaming
    
    echo ""
    echo -e "${BRAND_PURPLE}╔═══════════════════════════════════════════════════╗${NC}"
    echo -e "${BRAND_PURPLE}║${NC}  ${BOLD}✨ RECONNAISSANCE COMPLETE ✨${NC}                ${BRAND_PURPLE}║${NC}"
    echo -e "${BRAND_PURPLE}╚═══════════════════════════════════════════════════╝${NC}"
    echo ""
    
    # Calculate duration
    local start_epoch=$(date -d "$START_TIME" +%s 2>/dev/null || date +%s)
    local end_epoch=$(date -d "$END_TIME" +%s 2>/dev/null || date +%s)
    local duration=$((end_epoch - start_epoch))
    local duration_fmt="${duration}s"
    if [[ $duration -ge 60 ]]; then
        duration_fmt="$((duration / 60))m $((duration % 60))s"
    fi
    
    # Generate HTML Report
    generate_html_report "$DOMAIN" "$OUTPUT_DIR"
    
    echo -e "  ${INFO}📊 Asset Database:${NC} assets.jsonl"
    echo -e "  ${INFO}📈 HTML Report:${NC} report.html"
    echo -e "  ${INFO}🎯 High-Value:${NC} .index/high_value.idx"
    echo -e "  ${INFO}⏱️  Duration:${NC} $duration_fmt"
    echo -e "  ${INFO}💾 Cache:${NC} $(du -sh cache 2>/dev/null | awk '{print $1}' || echo '0')"
    echo ""
    
    get_stream_stats | jq -r '"  ⚡ Discovered: \(.total) assets at \(.rate) assets/sec"'
    
    echo ""
    echo -e "  ${DIM}💡 Tip: Review high-value targets first for quick wins${NC}"
    echo ""
    
    log_success "Scan complete. Happy hunting! 🎯"
}

main "$@"
