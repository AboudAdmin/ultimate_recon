#!/bin/bash

# ==========================================
# Parallel Reconnaissance Engine
# Part of Ultimate Recon Framework v3.0
# Speed-optimized discovery with streaming
# ==========================================

# Source required libraries
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/asset-metadata.sh"
source "$SCRIPT_DIR/streaming.sh"
source "$SCRIPT_DIR/caching.sh"
source "$SCRIPT_DIR/noise-filter.sh"

# Parallel subdomain enumeration
parallel_subdomain_discovery() {
    local domain="$1"
    local timeout="${2:-60}"  # Max wait for first results
    
    log_info "Launching parallel subdomain discovery..."
    
    # Create temporary directory for results
    mkdir -p subdomains/sources
    
    # Launch all discovery methods in parallel
    local pids=()
    
    # Subfinder
    if command -v subfinder &>/dev/null; then
        (
            subfinder -d "$domain" -silent -all -o subdomains/sources/subfinder.txt 2>/dev/null
            stream_from_file "subdomains/sources/subfinder.txt" "subfinder"
        ) &
        pids+=($!)
    fi
    
    # Assetfinder
    if command -v assetfinder &>/dev/null; then
        (
            assetfinder --subs-only "$domain" > subdomains/sources/assetfinder.txt 2>/dev/null
            stream_from_file "subdomains/sources/assetfinder.txt" "assetfinder"
        ) &
        pids+=($!)
    fi
    
    # Amass (passive only for speed)
    if command -v amass &>/dev/null; then
        (
            timeout 120 amass enum -passive -d "$domain" -o subdomains/sources/amass.txt 2>/dev/null
            stream_from_file "subdomains/sources/amass.txt" "amass"
        ) &
        pids+=($!)
    fi
    
    # Findomain
    if command -v findomain &>/dev/null; then
        (
            findomain -t "$domain" -u subdomains/sources/findomain.txt 2>/dev/null
            stream_from_file "subdomains/sources/findomain.txt" "findomain"
        ) &
        pids+=($!)
    fi
    
    # Certificate transparency (crt.sh)
    (
        curl -s "https://crt.sh/?q=%25.$domain&output=json" 2>/dev/null | \
            jq -r '.[].name_value' 2>/dev/null | \
            sed 's/\*\.//g' | \
            sort -u > subdomains/sources/crtsh.txt
        stream_from_file "subdomains/sources/crtsh.txt" "crtsh"
    ) &
    pids+=($!)
    
    # Wait for first results or timeout
    log_info "Waiting for initial discoveries (max ${timeout}s)..."
    local waited=0
    local interval=2
    
    while [[ $waited -lt $timeout ]]; do
        # Check if we have any results
        local total=$(cat subdomains/sources/*.txt 2>/dev/null | sort -u | wc -l)
        
        if [[ $total -gt 10 ]]; then
            log_success "Early results: $total subdomains discovered"
            break
        fi
        
        sleep $interval
        waited=$((waited + interval))
    done
    
    # Continue running in background, but proceed with what we have
    log_info "Continuing subdomain discovery in background..."
    
    # Merge and deduplicate all sources as they complete
    (
        # Wait for all to complete in background
        for pid in "${pids[@]}"; do
            wait "$pid" 2>/dev/null
        done
        
        # Final merge
        cat subdomains/sources/*.txt 2>/dev/null | sort -u > subdomains/all.txt
        log_success "Subdomain discovery complete: $(wc -l < subdomains/all.txt) total found"
    ) &
    
    # Return current results immediately (with filtering)
    log_info "Filtering noisy subdomains..."
    > subdomains/filtered.txt
    
    cat subdomains/sources/*.txt 2>/dev/null | sort -u | while read sub; do
        if ! is_garbage_subdomain "$sub"; then
            echo "$sub" >> subdomains/filtered.txt
        fi
    done
    
    cat subdomains/filtered.txt > subdomains/all.txt
    local count=$(wc -l < subdomains/all.txt 2>/dev/null || echo "0")
    
    log_success "Proceeding with $count subdomains (discovery continues in background)"
    
    return 0
}

# Streaming live host detection
streaming_http_probe() {
    local input_file="${1:-subdomains/all.txt}"
    local threads="${2:-50}"
    
    if [[ ! -f "$input_file" ]]; then
        log_warning "No input file for HTTP probing"
        return 1
    fi
    
    log_info "Starting streaming HTTP probe..."
    
    # Early DNS filtering - drop dead domains immediately
    local live_input="/tmp/dns_filtered_$$"
    > "$live_input"
    
    while IFS= read -r subdomain; do
        [[ -z "$subdomain" ]] && continue
        
        # Quick DNS check with caching
        if dns_resolves "$subdomain"; then
            echo "$subdomain" >> "$live_input"
        fi
    done < "$input_file"
    
    local dns_filtered=$(wc -l < "$live_input")
    log_success "DNS filtering: $dns_filtered/$(<"$input_file" wc -l) domains resolve"
    
    # Stream to httpx with real-time output
    cat "$live_input" | httpx \
        -silent \
        -threads "$threads" \
        -timeout 10 \
        -retries 1 \
        -status-code \
        -title \
        -tech-detect \
        -json \
        -o subdomains/live.json 2>/dev/null | \
    while IFS= read -r line; do
        # Parse JSON and stream
        local url=$(echo "$line" | jq -r '.url' 2>/dev/null)
        local status=$(echo "$line" | jq -r '.status_code' 2>/dev/null)
        local tech=$(echo "$line" | jq -r '.tech[]?' 2>/dev/null | tr '\n' ',')
        
        if [[ -n "$url" ]]; then
            stream_result "$url" "live" "$status" "$tech"
        fi
    done
    
    # Also create simple text version
    jq -r '.url' subdomains/live.json 2>/dev/null | sort -u > subdomains/live.txt
    
    local live_count=$(wc -l < subdomains/live.txt 2>/dev/null || echo "0")
    log_success "Live HTTP detection complete: $live_count active hosts"
    
    rm -f "$live_input"
    
    return 0
}

# JavaScript file discovery
discover_javascript_files() {
    local input_file="${1:-subdomains/live.txt}"
    
    if [[ ! -f "$input_file" ]]; then
        log_warning "No live hosts for JS discovery"
        return 1
    fi
    
    log_info "Discovering JavaScript files..."
    
    mkdir -p urls/js
    
    local count=0
    while IFS= read -r url; do
        [[ -z "$url" ]] && continue
        
        # Extract JS files from HTML
        (
            local js_files=$(curl -sL -m 10 "$url" 2>/dev/null | \
                grep -oE '(src|href)="[^"]*\.js"' | \
                sed 's/.*="//; s/"$//' | \
                while read js_path; do
                    # Make absolute URL
                    if [[ "$js_path" =~ ^http ]]; then
                        echo "$js_path"
                    elif [[ "$js_path" =~ ^// ]]; then
                        echo "https:$js_path"
                    elif [[ "$js_path" =~ ^/ ]]; then
                        local base_url=$(echo "$url" | grep -oP '^https?://[^/]+')
                        echo "${base_url}${js_path}"
                    else
                        echo "${url}/${js_path}"
                    fi
                done | sort -u)
            
            # Stream each JS file
            while IFS= read -r js_url; do
                [[ -z "$js_url" ]] && continue
                stream_result "$js_url" "js-discovery" "200"
                echo "$js_url" >> urls/js/all.txt
            done <<< "$js_files"
        ) &
        
        # Limit concurrent curl processes
        ((count++))
        if [[ $((count % 10)) -eq 0 ]]; then
            wait
        fi
        
    done < "$input_file"
    
    wait  # Wait for all JS discovery to complete
    
    if [[ -f urls/js/all.txt ]]; then
        sort -u urls/js/all.txt -o urls/js/all.txt
        local js_count=$(wc -l < urls/js/all.txt)
        log_success "JavaScript discovery complete: $js_count files found"
    fi
}

# API endpoint extraction from JS
extract_api_endpoints() {
    local js_file_list="${1:-urls/js/all.txt}"
    
    if [[ ! -f "$js_file_list" ]]; then
        log_warning "No JS files for API extraction"
        return 1
    fi
    
    log_info "Extracting API endpoints from JavaScript..."
    
    mkdir -p urls/api
    
    local count=0
    while IFS= read -r js_url; do
        [[ -z "$js_url" ]] && continue
        
        (
            # Download JS and search for API patterns
            local js_content=$(curl -sL -m 15 "$js_url" 2>/dev/null)
            
            # Extract API endpoints
            echo "$js_content" | \
                grep -oE '(["'"'"'])(\/api\/|\/v[0-9]\/|\/graphql|\/rest\/)[^"'"'"']+\1' | \
                tr -d '"'"'" | \
                sort -u | \
                while read endpoint; do
                    # Make absolute URL
                    local base_url=$(echo "$js_url" | grep -oP '^https?://[^/]+')
                    local full_url="${base_url}${endpoint}"
                    
                    stream_result "$full_url" "api-extraction" "0"
                    echo "$full_url" >> urls/api/extracted.txt
                done
        ) &
        
        ((count++))
        if [[ $((count % 5)) -eq 0 ]]; then
            wait
        fi
        
    done < "$js_file_list"
    
    wait
    
    if [[ -f urls/api/extracted.txt ]]; then
        sort -u urls/api/extracted.txt -o urls/api/extracted.txt
        local api_count=$(wc -l < urls/api/extracted.txt)
        log_success "API extraction complete: $api_count endpoints found"
    fi
}

# Technology fingerprinting
fingerprint_technology() {
    local input_file="${1:-subdomains/live.txt}"
    
    if [[ ! -f "$input_file" ]]; then
        return 1
    fi
    
    log_info "Fingerprinting technology stacks..."
    
    mkdir -p meta/tech
    
    # This is already done by httpx with -tech-detect
    # But we can enhance it with additional checks
    
    if [[ -f subdomains/live.json ]]; then
        jq -r '.url as $url | .tech[]? | "\($url),\(.)"' subdomains/live.json 2>/dev/null > meta/tech/fingerprints.csv
        
        local tech_count=$(wc -l < meta/tech/fingerprints.csv 2>/dev/null || echo "0")
        log_success "Technology fingerprinting complete: $tech_count detections"
    fi
}

# Export functions
export -f parallel_subdomain_discovery
export -f streaming_http_probe
export -f discover_javascript_files
export -f extract_api_endpoints
export -f fingerprint_technology
