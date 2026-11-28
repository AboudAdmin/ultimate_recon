#!/bin/bash

# ==========================================
# Intelligent Caching System
# Part of Ultimate Recon Framework v3.0
# ==========================================

# Cache configuration
CACHE_DIR="cache"
DNS_CACHE_TTL=1440  # 24 hours in minutes
HTTP_CACHE_TTL=360  # 6 hours in minutes
CERT_CACHE_TTL=10080  # 7 days in minutes

# Initialize cache directories
init_cache() {
    mkdir -p "$CACHE_DIR"/{dns,http,certs,misc}
    
    # Create cache metadata
    touch "$CACHE_DIR/.cache_index"
}

# Clean stale cache entries
clean_stale_cache() {
    local cache_type="${1:-all}"
    
    case "$cache_type" in
        dns)
            find "$CACHE_DIR/dns" -type f -mmin +$DNS_CACHE_TTL -delete 2>/dev/null
            ;;
        http)
            find "$CACHE_DIR/http" -type f -mmin +$HTTP_CACHE_TTL -delete 2>/dev/null
            ;;
        certs)
            find "$CACHE_DIR/certs" -type f -mmin +$CERT_CACHE_TTL -delete 2>/dev/null
            ;;
        all)
            clean_stale_cache dns
            clean_stale_cache http
            clean_stale_cache certs
            ;;
    esac
}

# Safe filename generator
safe_filename() {
    local input="$1"
    echo -n "$input" | tr '/:?&=' '_' | tr -d '\n'
}

# DNS caching
dns_cached_resolve() {
    local domain="$1"
    local cache_file="$CACHE_DIR/dns/$(safe_filename "$domain").dns"
    
    # Check cache freshness
    if [[ -f "$cache_file" ]] && [[ -n "$(find "$cache_file" -mmin -$DNS_CACHE_TTL 2>/dev/null)" ]]; then
        cat "$cache_file"
        return 0
    fi
    
    # Resolve and cache
    local ip=$(host "$domain" 2>/dev/null | grep "has address" | awk '{print $4}' | head -1)
    
    if [[ -n "$ip" ]]; then
        echo "$ip" > "$cache_file"
        echo "$ip"
        return 0
    fi
    
    return 1
}

# Check if domain resolves (cached)
dns_resolves() {
    local domain="$1"
    dns_cached_resolve "$domain" >/dev/null 2>&1
    return $?
}

# HTTP response caching
cache_http_response() {
    local url="$1"
    local safe_name=$(safe_filename "$url")
    local cache_file="$CACHE_DIR/http/${safe_name}.http"
    
    # Check cache
    if [[ -f "$cache_file" ]] && [[ -n "$(find "$cache_file" -mmin -$HTTP_CACHE_TTL 2>/dev/null)" ]]; then
        cat "$cache_file"
        return 0
    fi
    
    # Fetch and cache
    local response=$(curl -sIL -m 10 "$url" 2>/dev/null)
    
    if [[ -n "$response" ]]; then
        echo "$response" > "$cache_file"
        echo "$response"
        return 0
    fi
    
    return 1
}

# Get HTTP status from cache or fetch
get_http_status() {
    local url="$1"
    local response=$(cache_http_response "$url")
    
    if [[ -n "$response" ]]; then
        echo "$response" | grep -i "^HTTP" | tail -1 | awk '{print $2}'
    else
        echo "0"
    fi
}

# Get HTTP title from cache or fetch
get_http_title() {
    local url="$1"
    local safe_name=$(safe_filename "$url")
    local cache_file="$CACHE_DIR/http/${safe_name}_title.http"
    
    # Check cache
    if [[ -f "$cache_file" ]] && [[ -n "$(find "$cache_file" -mmin -$HTTP_CACHE_TTL 2>/dev/null)" ]]; then
        cat "$cache_file"
        return 0
    fi
    
    # Fetch title
    local title=$(curl -sL -m 10 "$url" 2>/dev/null | grep -oP '(?<=<title>).*?(?=</title>)' | head -1)
    
    if [[ -n "$title" ]]; then
        echo "$title" > "$cache_file"
        echo "$title"
        return 0
    fi
    
    return 1
}

# Certificate caching
cache_cert_info() {
    local domain="$1"
    local cache_file="$CACHE_DIR/certs/$(safe_filename "$domain").cert"
    
    # Check cache
    if [[ -f "$cache_file" ]] && [[ -n "$(find "$cache_file" -mmin -$CERT_CACHE_TTL 2>/dev/null)" ]]; then
        cat "$cache_file"
        return 0
    fi
    
    # Fetch certificate info
    local cert_info=$(echo | timeout 5 openssl s_client -servername "$domain" -connect "${domain}:443" 2>/dev/null | \
        openssl x509 -noout -subject -issuer -dates 2>/dev/null)
    
    if [[ -n "$cert_info" ]]; then
        echo "$cert_info" > "$cache_file"
        echo "$cert_info"
        return 0
    fi
    
    return 1
}

# Technology stack caching
cache_tech_stack() {
    local url="$1"
    local tech="$2"
    local safe_name=$(safe_filename "$url")
    local cache_file="$CACHE_DIR/misc/${safe_name}_tech.txt"
    
    # Append tech to cache
    echo "$tech" >> "$cache_file"
}

# Get cached tech stack
get_cached_tech_stack() {
    local url="$1"
    local safe_name=$(safe_filename "$url")
    local cache_file="$CACHE_DIR/misc/${safe_name}_tech.txt"
    
    if [[ -f "$cache_file" ]]; then
        sort -u "$cache_file" | tr '\n' ',' | sed 's/,$//'
    fi
}

# Cache statistics
get_cache_stats() {
    local dns_count=$(find "$CACHE_DIR/dns" -type f 2>/dev/null | wc -l)
    local http_count=$(find "$CACHE_DIR/http" -type f 2>/dev/null | wc -l)
    local cert_count=$(find "$CACHE_DIR/certs" -type f 2>/dev/null | wc -l)
    local cache_size=$(du -sh "$CACHE_DIR" 2>/dev/null | awk '{print $1}')
    
    cat <<EOF
Cache Statistics:
  DNS Entries: $dns_count
  HTTP Entries: $http_count
  Certificate Entries: $cert_count
  Total Size: ${cache_size:-0}
EOF
}

# Clear all caches
clear_cache() {
    local cache_type="${1:-all}"
    
    case "$cache_type" in
        dns)
            rm -rf "$CACHE_DIR/dns"/*
            ;;
        http)
            rm -rf "$CACHE_DIR/http"/*
            ;;
        certs)
            rm -rf "$CACHE_DIR/certs"/*
            ;;
        all)
            rm -rf "$CACHE_DIR"/*
            init_cache
            ;;
    esac
}

# Export functions
export -f init_cache
export -f clean_stale_cache
export -f safe_filename
export -f dns_cached_resolve
export -f dns_resolves
export -f cache_http_response
export -f get_http_status
export -f get_http_title
export -f cache_cert_info
export -f cache_tech_stack
export -f get_cached_tech_stack
export -f get_cache_stats
export -f clear_cache
