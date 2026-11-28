#!/bin/bash

# ==========================================
# Noise Elimination & Filtering System
# Part of Ultimate Recon Framework v3.0
# ==========================================

# Pattern definitions for noise
NOISE_PATTERNS=(
    "test" "dev" "staging" "demo" "beta" "prod" # Environments (useful but noisy if excessive)
    "mail" "email" "smtp" "pop" "imap" "exchange" "autodiscover" # Infrastructure
    "vpn" "citrix" "remote" "gateway" # Network
    "cdn" "assets" "static" "images" "img" "css" "js" # Content
    "shop" "store" "market" # E-commerce (often heavily protected/SaaS)
)

GARBAGE_PATTERNS=(
    "akamaitechnologies" "cloudfront" "amazonaws" "azure" "googleusercontent" # Cloud providers directly
    "ptr" "record" "mapping" "resolve" # DNS artifacts
)

# Initialize filters
init_filters() {
    log_info "Initializing noise filters..."
    # Nothing to load yet, but ready for expansion
}

# Check if subdomain is likely garbage/cloud noise
is_garbage_subdomain() {
    local domain="$1"
    
    for pattern in "${GARBAGE_PATTERNS[@]}"; do
        if [[ "$domain" == *"$pattern"* ]]; then
            return 0 # True, it is garbage
        fi
    done
    
    return 1 # False, it might be valid
}

# Smart duplicator detection (beyond simple string matching)
# Normalizes URLs to detect effectively same endpoints
normalize_url() {
    local url="$1"
    
    # Remove protocol
    local clean=$(echo "$url" | sed 's~http[s]*://~~')
    
    # Remove trailing slash
    clean=${clean%/}
    
    # Remove query parameters for structural comparison
    clean=$(echo "$clean" | cut -d'?' -f1)
    
    echo "$clean"
}

# Check if content is likely a "Soft 404"
is_soft_404() {
    local url="$1"
    local content_length="$2"
    local title="$3"
    
    # Check 1: Title indicates error
    if [[ "$title" =~ (Not\ Found|Error|404|Forbidden|Access\ Denied) ]]; then
        return 0
    fi
    
    # Check 2: Very small content often indicates empty/default pages
    if [[ "$content_length" -lt 50 ]]; then
        return 0
    fi
    
    return 1
}

# Apply aggressive filtering to a list of subdomains
filter_subdomains() {
    local input_file="$1"
    local output_file="$2"
    
    log_info "Applying aggressive noise filtering..."
    
    if [[ ! -f "$input_file" ]]; then
        return 1
    fi
    
    # Process line by line
    while IFS= read -r domain; do
        # 1. Skip if garbage
        if is_garbage_subdomain "$domain"; then
            continue
        fi
        
        # 2. Skip if it's just a permutation of the main domain without unique content
        # (This would need efficient fuzzy matching, skipped for bash speed for now)
        
        echo "$domain" >> "$output_file"
    done < "$input_file"
    
    local original=$(wc -l < "$input_file")
    local filtered=$(wc -l < "$output_file")
    local removed=$((original - filtered))
    
    log_success "Filtered $removed noisy subdomains"
}

export -f init_filters
export -f is_garbage_subdomain
export -f normalize_url
export -f is_soft_404
export -f filter_subdomains
