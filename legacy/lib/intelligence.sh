#!/bin/bash

# ==========================================
# Asset Intelligence & Scoring System
# Part of Ultimate Recon Framework v3.0
# ==========================================

# Initialize intelligence
init_intelligence() {
    log_info "Initializing asset intelligence engine..."
}

# Calculate detailed asset score (0-100)
score_asset() {
    local url="$1"
    local type="$2"
    local status="$3"
    local title="$4"
    local tech="$5"
    
    local score=0 
    
    # 1. Type-based scoring (Base Score)
    case "$type" in
        "api") score=80 ;;
        "login") score=70 ;;
        "admin") score=90 ;;
        "upload") score=75 ;;
        "git") score=95 ;;
        "config") score=85 ;;
        "dev") score=60 ;;
        *) score=10 ;;
    esac
    
    # 2. Status-based modifiers
    case "$status" in
        200) score=$((score + 10)) ;;
        403) score=$((score + 5)) ;; # Forbidden might be interesting if bypassed
        401) score=$((score + 5)) ;; # Auth required = functional endpoint
        500) score=$((score + 2)) ;; # Server error = potential mishandling
    esac
    
    # 3. Keyword modifiers (Title/Content)
    if [[ "$title" =~ (Dashboard|Admin|Console|Management|Internal|Debug) ]]; then
        score=$((score + 15))
    fi
    
    if [[ "$title" =~ (Index\ of|Directory\ Listing) ]]; then
        score=$((score + 20))
    fi
    
    # 4. Tech stack modifiers
    if [[ "$tech" =~ (Jenkins|Grafana|Kibana|Prometheus|Swagger|Django|Laravel|Spring) ]]; then
        score=$((score + 10))
    fi
    
    # Cap at 100
    if [[ $score -gt 100 ]]; then score=100; fi
    
    echo "$score"
}

# Identify "Quick Win" opportunities
identify_quick_wins() {
    local assets_db="${ASSETS_DB:-assets.jsonl}"
    
    if [[ ! -f "$assets_db" ]]; then return 1; fi
    
    log_info "Analyzing assets for quick wins..."
    
    mkdir -p reports
    local report_file="reports/quick_wins.txt"
    echo "=== ⚡ QUICK WIN OPPORTUNITIES ===" > "$report_file"
    
    # 1. Exposed Configuration Files
    echo -e "\n[!] POTENTIALLY EXPOSED CONFIGURATION FILES:" >> "$report_file"
    grep -E "\.(env|git|yaml|yml|xml|config|conf|ini)$" "$assets_db" | grep "\"status\":200" >> "$report_file"
    
    # 2. Open Redirect Candidates
    echo -e "\n[!] POTENTIAL OPEN REDIRECT PARAMETERS:" >> "$report_file"
    grep -E "=(http|https|//|next|url|target|dest|redirect)" "$assets_db" >> "$report_file"
    
    # 3. Subdomain Takeover Candidates (Basic check)
    echo -e "\n[!] POTENTIAL SUBDOMAIN TAKEOVER (404s on Cloud Services):" >> "$report_file"
    # This usually requires more logic, but we can flag 404s on CNAMEs pointing to cloud
    # (Simplified for bash - real implemention would need DNS resolution check)
    grep "\"status\":404" "$assets_db" | grep -E "(herokuapp|s3|azure|github\.io)" >> "$report_file"
    
    # 4. API Documentation
    echo -e "\n[!] API DOCUMENTATION (Swagger/GraphiQL):" >> "$report_file"
    grep -iE "(swagger|graphql|graphiql|api-docs|/doc)" "$assets_db" >> "$report_file"
    
    log_success "Quick win analysis complete: $(wc -l < "$report_file") potential candidates found"
}

# Generate Bug Bounty Report Template
generate_report_template() {
    local url="$1"
    local vuln_type="$2"
    local output="reports/report_${vuln_type}_$(date +%s).md"
    
    cat <<EOF > "$output"
# Vulnerability Report: $vuln_type on $url

## Summary
I have discovered a $vuln_type vulnerability on $url. This vulnerability allows an attacker to...

## Impact
This vulnerability allows...

## Steps to Reproduce
1. Navigate to $url
2. ...

## Mitigation
It is recommended to...

EOF
    
    echo "$output"
}

export -f init_intelligence
export -f score_asset
export -f identify_quick_wins
export -f generate_report_template
