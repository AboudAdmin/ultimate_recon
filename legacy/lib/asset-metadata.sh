#!/bin/bash

# ==========================================
# Asset Metadata & Tagging System
# Part of Ultimate Recon Framework v3.0
# ==========================================

# Asset database file (JSON Lines format)
ASSETS_DB="assets.jsonl"

# Source intelligence module if available
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SCRIPT_DIR/intelligence.sh" ]]; then
    source "$SCRIPT_DIR/intelligence.sh"
    INTEL_LOADED=true
fi

# Initialize asset database
init_asset_db() {
    mkdir -p "$(dirname "$ASSETS_DB")"
    touch "$ASSETS_DB"
    
    # Create index files for quick lookups
    mkdir -p .index
    touch .index/urls.idx
    touch .index/high_value.idx
}

# Classify asset type based on URL pattern
classify_asset() {
    local url="$1"
    local type="unknown"
    
    case "$url" in
        */api/*|*/v1/*|*/v2/*|*/v3/*|*/graphql*|*/rest/*) 
            type="api" ;;
        */login*|*/signin*|*/auth*|*/oauth*|*/sso*)
            type="login" ;;
        */admin*|*/dashboard*|*/panel*|*/console*|*/management*)
            type="admin" ;;
        *.js|*/js/*|*/javascript*)
            type="javascript" ;;
        *.json|*.xml|*/data/*|*/export*)
            type="data" ;;
        */upload*|*/file*|*/media*)
            type="upload" ;;
        */user*|*/account*|*/profile*)
            type="user" ;;
        */search*|*/query*)
            type="search" ;;
        *.css|*.png|*.jpg|*.jpeg|*.gif|*.svg|*.ico|*.woff|*.ttf)
            type="static" ;;
        *)
            type="unknown" ;;
    esac
    
    echo "$type"
}

# Calculate confidence score
calculate_confidence() {
    local source="$1"
    local http_status="${2:-0}"
    local asset_type="${3:-unknown}"
    
    # High confidence: Live + verified + valuable type
    if [[ "$http_status" =~ ^2 ]] && [[ "$asset_type" =~ ^(api|login|admin|upload)$ ]]; then
        echo "high"
        return
    fi
    
    # High confidence: Live response
    if [[ "$http_status" =~ ^2 ]]; then
        echo "high"
        return
    fi
    
    # Medium: Referenced but not verified, or non-200 responses
    if [[ "$source" =~ ^(wayback|js-extraction|crt)$ ]]; then
        echo "medium"
        return
    fi
    
    # Low: Passive discovery only
    echo "low"
}

# Check if asset is interesting/valuable
is_interesting() {
    local url="$1"
    local status="${2:-0}"
    local asset_type="${3:-unknown}"
    
    # Drop common noise immediately
    if [[ "$url" =~ (fonts\.google|jquery|bootstrap|cdn\.|cloudflare|ajax\.googleapis) ]]; then
        return 1
    fi
    
    # Drop common static files
    if [[ "$url" =~ \.(css|png|jpg|jpeg|gif|svg|ico|woff|woff2|ttf|eot)$ ]]; then
        return 1
    fi
    
    # Drop error pages (unless admin/login which might be interesting)
    if [[ "$status" =~ ^(404|500|502|503) ]] && [[ ! "$asset_type" =~ ^(admin|login)$ ]]; then
        return 1
    fi
    
    # Keep high-value asset types
    if [[ "$asset_type" =~ ^(api|login|admin|upload|user|search)$ ]]; then
        return 0
    fi
    
    # Keep live assets
    if [[ "$status" =~ ^(200|201|301|302) ]]; then
        return 0
    fi
    
    # Default: not interesting
    return 1
}

# Tag asset with metadata and add to database
tag_asset() {
    local url="$1"
    local source="$2"
    local http_status="${3:-0}"
    local tech_stack="${4:-[]}"
    local extra_tags="${5:-[]}"
    
    # Skip if already recorded (deduplication)
    local url_hash=$(echo -n "$url" | md5sum | cut -d' ' -f1)
    if grep -q "\"url_hash\":\"$url_hash\"" "$ASSETS_DB" 2>/dev/null; then
        return 1
    fi
    
    # Classify asset
    local asset_type=$(classify_asset "$url")
    
    # Calculate confidence
    local confidence=$(calculate_confidence "$source" "$http_status" "$asset_type")
    
    # Calculate asset score
    local score=0
    if [[ "$INTEL_LOADED" == "true" ]]; then
        score=$(score_asset "$url" "$asset_type" "$http_status" "" "$tech_stack")
    fi
    
    # Check if interesting
    local interesting="false"
    if is_interesting "$url" "$http_status" "$asset_type"; then
        interesting="true"
    fi
    
    # Create JSON record
    local timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    local json_record=$(cat <<EOF
{"url":"$url","url_hash":"$url_hash","source":"$source","confidence":"$confidence","score":$score,"asset_type":"$asset_type","discovered_at":"$timestamp","http_status":$http_status,"tech_stack":$tech_stack,"interesting":$interesting,"tags":$extra_tags}
EOF
)
    
    # Append to database (atomic operation)
    echo "$json_record" >> "$ASSETS_DB"
    
    # Update indices
    echo "$url" >> .index/urls.idx
    if [[ "$interesting" == "true" ]] && [[ "$confidence" == "high" ]]; then
        echo "$url" >> .index/high_value.idx
    fi
    
    return 0
}

# Get assets by filter
get_assets() {
    local filter="${1:-}"
    
    if [[ ! -f "$ASSETS_DB" ]]; then
        return 1
    fi
    
    if command -v jq &>/dev/null; then
        if [[ -z "$filter" ]]; then
            cat "$ASSETS_DB" | jq -r '.'
        else
            cat "$ASSETS_DB" | jq -r "$filter"
        fi
    else
        # Fallback without jq
        cat "$ASSETS_DB"
    fi
}

# Get high-value assets
get_high_value_assets() {
    get_assets 'select(.confidence == "high" and .interesting == true) | .url'
}

# Get assets by type
get_assets_by_type() {
    local type="$1"
    get_assets "select(.asset_type == \"$type\") | .url"
} 

# Get asset count
count_assets() {
    local filter="${1:-}"
    
    if [[ ! -f "$ASSETS_DB" ]]; then
        echo "0"
        return
    fi
    
    if [[ -z "$filter" ]]; then
        wc -l < "$ASSETS_DB" 2>/dev/null || echo "0"
    else
        get_assets "$filter" | wc -l
    fi
}

# Get statistics
get_asset_stats() {
    if [[ ! -f "$ASSETS_DB" ]]; then
        echo "No assets discovered yet"
        return
    fi
    
    local total=$(count_assets)
    local high_value=$(count_assets 'select(.confidence == "high" and .interesting == true)')
    local apis=$(count_assets 'select(.asset_type == "api")')
    local logins=$(count_assets 'select(.asset_type == "login")')
    local admins=$(count_assets 'select(.asset_type == "admin")')
    
    cat <<EOF
Total Assets: $total
High-Value: $high_value
APIs: $apis
Logins: $logins
Admin Panels: $admins
EOF
}

# Export functions for use in main script
export -f init_asset_db
export -f classify_asset
export -f calculate_confidence
export -f is_interesting
export -f tag_asset
export -f get_assets
export -f get_high_value_assets
export -f get_assets_by_type
export -f count_assets
export -f get_asset_stats
