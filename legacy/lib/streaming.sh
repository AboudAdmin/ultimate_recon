#!/bin/bash

# ==========================================
# Incremental Streaming System
# Part of Ultimate Recon Framework v3.0
# ==========================================

# Streaming configuration
STREAM_PIPE="/tmp/recon_stream_$$"
STREAM_ACTIVE=false

# Initialize streaming infrastructure
init_streaming() {
    # Create named pipe for streaming
    mkfifo "$STREAM_PIPE" 2>/dev/null || true
    
    # Create stream output directory
    mkdir -p results
    touch results/stream.txt
    
    STREAM_ACTIVE=true
}

# Cleanup streaming resources
cleanup_streaming() {
    STREAM_ACTIVE=false
    rm -f "$STREAM_PIPE" 2>/dev/null
}

# Stream a result (asset discovery)
stream_result() {
    local asset="$1"
    local source="${2:-unknown}"
    local http_status="${3:-0}"
    local extra_info="${4:-}"
    
    if [[ "$STREAM_ACTIVE" != "true" ]]; then
        return 1
    fi
    
    # Tag asset in database
    if command -v tag_asset &>/dev/null; then
        tag_asset "$asset" "$source" "$http_status" "[]" "[]" || return 1
    fi
    
    # Append to stream file immediately (no buffering)
    echo "$asset" >> results/stream.txt
    
    # Display in terminal if not quiet mode AND dashboard is not active
    # (If dashboard is active, it reads the stream file directly)
    if [[ "$QUIET_MODE" != "true" ]] && [[ "$USE_DASHBOARD" != "true" ]]; then
        local color="${SUCCESS}"
        local icon="▸"
        
        # Color based on asset type
        case "$source" in
            subdomain) icon="🌐" ;;
            live) icon="⚡"; color="${PROGRESS}" ;;
            api) icon="🔌"; color="${BRAND_PURPLE}" ;;
            js) icon="📜"; color="${INFO}" ;;
            wayback) icon="🕰️ "; color="${DIM}" ;;
        esac
        
        echo -e "${color}${icon}${NC} $asset ${DIM}[$source]${NC}"
    fi
    
    # Trigger dashboard update (if function exists)
    if command -v update_dashboard_incremental &>/dev/null; then
        update_dashboard_incremental "$asset" "$source" &
    fi
}

# Stream multiple results from a file
stream_from_file() {
    local file="$1"
    local source="$2"
    
    if [[ ! -f "$file" ]]; then
        return 1
    fi
    
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        stream_result "$line" "$source"
    done < "$file"
}

# Monitor file and stream new lines as they appear
stream_monitor_file() {
    local file="$1"
    local source="$2"
    
    # Create file if doesn't exist
    touch "$file"
    
    # Use tail -f to monitor file
    tail -f "$file" 2>/dev/null | while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        stream_result "$line" "$source"
    done &
    
    echo $!  # Return PID for cleanup
}

# Deduplicate and stream
stream_unique() {
    local input_stream="$1"
    local source="$2"
    
    declare -A seen
    
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        
        # Check if already seen
        local hash=$(echo -n "$line" | md5sum | cut -d' ' -f1)
        if [[ -n "${seen[$hash]}" ]]; then
            continue
        fi
        
        seen[$hash]=1
        stream_result "$line" "$source"
    done < <(cat "$input_stream")
}

# Parallel stream processor - fan out to multiple processors
parallel_stream() {
    local num_workers=${1:-4}
    local source="${2:-parallel}"
    
    local fifo_base="/tmp/recon_parallel_$$"
    
    # Create worker pipes
    for i in $(seq 1 "$num_workers"); do
        mkfifo "${fifo_base}_${i}" 2>/dev/null
    done
    
    # Round-robin distributor
    local worker_idx=1
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        
        # Send to worker
        echo "$line" > "${fifo_base}_${worker_idx}" &
        
        # Next worker
        worker_idx=$(( (worker_idx % num_workers) + 1 ))
    done
    
    # Cleanup
    for i in $(seq 1 "$num_workers"); do
        rm -f "${fifo_base}_${i}" 2>/dev/null
    done
}

# Get streaming statistics
get_stream_stats() {
    local total_streamed=$(wc -l < results/stream.txt 2>/dev/null || echo "0")
    local high_value=$(grep -c "api\|login\|admin" results/stream.txt 2>/dev/null || echo "0")
    local rate=0
    
    # Calculate discovery rate (assets per second)
    if [[ -f results/stream.txt ]] && [[ -n "$START_TIME" ]]; then
        local start_epoch=$(date -d "$START_TIME" +%s 2>/dev/null || date +%s)
        local current_epoch=$(date +%s)
        local elapsed=$((current_epoch - start_epoch))
        
        if [[ $elapsed -gt 0 ]]; then
            rate=$((total_streamed / elapsed))
        fi
    fi
    
    cat <<EOF
{
  "total": $total_streamed,
  "high_value": $high_value,
  "rate": $rate
}
EOF
}

# Export functions
export -f init_streaming
export -f cleanup_streaming
export -f stream_result
export -f stream_from_file
export -f stream_monitor_file
export -f stream_unique
export -f parallel_stream
export -f get_stream_stats
