#!/bin/bash

# ==========================================
# Live Streaming Dashboard v3.0
# Real-time visualization for Ultimate Recon
# ==========================================

# Dashboard configuration
DASH_REFRESH_RATE=0.2
DASH_ACTIVE=false
DASH_PID=0

# Colors for dashboard
D_BORDER='\033[90m'      # Gray
D_TITLE='\033[1;36m'     # Bold Cyan
D_LABEL='\033[0;36m'     # Cyan
D_VALUE='\033[1;32m'     # Bold Green
D_WARN='\033[1;33m'      # Bold Yellow
D_ERR='\033[1;31m'       # Bold Red
D_INFO='\033[0;97m'      # White
D_DIM='\033[2m'          # Dim

# Initialize dashboard
init_dashboard() {
    # Store cursor position and hide cursor
    tput sc
    tput civis
    DASH_ACTIVE=true
}

# Draw the static frame of the dashboard
draw_dashboard_frame() {
    clear
    
    # Header
    echo -e "${D_BORDER}╔══════════════════════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${D_BORDER}║${NC} ${D_TITLE}ULTIMATE RECON v3.0${NC} ${D_DIM}::${NC} ${D_INFO}Live Intelligence Dashboard${NC}                        ${D_BORDER}║${NC}"
    echo -e "${D_BORDER}╠══════════════════════════════════════════════════════════════════════════════╣${NC}"
    
    # Stats Area (Lines 4-10)
    echo -e "${D_BORDER}║${NC} ${D_LABEL}Target:${NC}                                                                     ${D_BORDER}║${NC}"
    echo -e "${D_BORDER}║${NC} ${D_LABEL}Status:${NC}                                                                     ${D_BORDER}║${NC}"
    echo -e "${D_BORDER}║${NC}                                                                              ${D_BORDER}║${NC}"
    echo -e "${D_BORDER}║${NC} ${D_LABEL}Subdomains:${NC}          ${D_BORDER}│${NC} ${D_LABEL}Live Hosts:${NC}          ${D_BORDER}│${NC} ${D_LABEL}Technologies:${NC}          ${D_BORDER}║${NC}"
    echo -e "${D_BORDER}║${NC} ${D_LABEL}URLs/APIs:${NC}           ${D_BORDER}│${NC} ${D_LABEL}High Value:${NC}          ${D_BORDER}│${NC} ${D_LABEL}Vulnerabilities:${NC}       ${D_BORDER}║${NC}"
    echo -e "${D_BORDER}║${NC}                                                                              ${D_BORDER}║${NC}"
    
    # Log Area Header (Line 11)
    echo -e "${D_BORDER}╠══════════════════════════════════════════════════════════════════════════════╣${NC}"
    echo -e "${D_BORDER}║${NC} ${D_TITLE}LATEST DISCOVERIES${NC}                                                          ${D_BORDER}║${NC}"
    
    # Log Area (Lines 13-22) - 10 lines of logs
    for i in {1..10}; do
        echo -e "${D_BORDER}║${NC}                                                                              ${D_BORDER}║${NC}"
    done
    
    # Footer (Line 23)
    echo -e "${D_BORDER}╚══════════════════════════════════════════════════════════════════════════════╝${NC}"
}

# Update dynamic values
update_dashboard_values() {
    local target="$1"
    local status="$2"
    local start_time="$3"
    
    # Calculate elapsed time
    local elapsed="00:00:00"
    if [[ -n "$start_time" ]]; then
        local now=$(date +%s)
        local start=$(date -d "$start_time" +%s 2>/dev/null || echo "$now")
        local diff=$((now - start))
        local h=$((diff / 3600))
        local m=$(( (diff % 3600) / 60 ))
        local s=$((diff % 60))
        elapsed=$(printf "%02d:%02d:%02d" $h $m $s)
    fi
    
    # Get counts
    local subdomains=$(count_assets 'select(.source | contains("subdomain"))')
    local live=$(count_assets 'select(.http_status >= 200)')
    local urls=$(count_assets 'select(.asset_type == "api" or .asset_type == "javascript")')
    local high=$(wc -l < .index/high_value.idx 2>/dev/null || echo "0")
    local tech=$(wc -l < meta/tech/fingerprints.csv 2>/dev/null || echo "0")
    local vulns=$(wc -l < nuclei/results.txt 2>/dev/null || echo "0")
    
    # Update Target & Time (Line 4)
    tput cup 3 12
    printf "%-30s" "$target"
    tput cup 3 65
    printf "${D_DIM}Time:${NC} ${D_INFO}%s${NC}" "$elapsed"
    
    # Update Status (Line 5)
    tput cup 4 12
    printf "%-50s" "$status"
    
    # Update Stats Row 1 (Line 7)
    tput cup 6 16; printf "${D_VALUE}%-8s${NC}" "$subdomains"
    tput cup 6 42; printf "${D_VALUE}%-8s${NC}" "$live"
    tput cup 6 70; printf "${D_VALUE}%-8s${NC}" "$tech"
    
    # Update Stats Row 2 (Line 8)
    tput cup 7 16; printf "${D_VALUE}%-8s${NC}" "$urls"
    tput cup 7 42; printf "${D_WARN}%-8s${NC}" "$high"
    tput cup 7 73; printf "${D_ERR}%-5s${NC}" "$vulns"
}

# Update scrolling log
update_dashboard_log() {
    local log_file="results/stream.txt"
    if [[ ! -f "$log_file" ]]; then return; fi
    
    # Read last 10 lines
    local lines=()
    while IFS= read -r line; do
        lines+=("$line")
    done < <(tail -n 10 "$log_file")
    
    local row=12
    for line in "${lines[@]}"; do
        tput cup $row 2
        # Truncate to fit
        local clear_line="                                                                              "
        printf "%s" "$clear_line"
        tput cup $row 2
        
        # Format line simple
        local display_line="${line:0:76}"
        
        # Colorize based on content
        if [[ "$display_line" =~ "api" ]]; then
            printf "${D_WARN}⚡ %s${NC}" "${display_line}"
        elif [[ "$display_line" =~ "admin" ]]; then
            printf "${D_ERR}🛡️  %s${NC}" "${display_line}"
        else
            printf "${D_DIM}▸${NC} %s" "${display_line}"
        fi
        
        row=$((row + 1))
    done
}

# Main dashboard loop
start_dashboard_loop() {
    local domain="$1"
    
    DASH_ACTIVE=true
    draw_dashboard_frame
    
    while "$DASH_ACTIVE"; do
        update_dashboard_values "$domain" "Scanning..." "$START_TIME"
        update_dashboard_log
        sleep "$DASH_REFRESH_RATE"
    done
}

# Stop dashboard
stop_dashboard() {
    DASH_ACTIVE=false
    tput cnorm # Show cursor
    tput cup 24 0
    echo ""
}

export -f init_dashboard
export -f draw_dashboard_frame
export -f update_dashboard_values
export -f update_dashboard_log
export -f start_dashboard_loop
export -f stop_dashboard
