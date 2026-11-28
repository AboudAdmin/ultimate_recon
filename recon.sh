#!/usr/bin/env bash
# Ultimate Recon v4: bug bounty recon orchestrator.
# Bash runs the tools; lib/analyze.py does all merging, scoring, diffing and reporting.
set -uo pipefail

VERSION="4.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANALYZE="$SCRIPT_DIR/lib/analyze.py"

ALL_STAGES=(passive asn resolve permute probe ports archive crawl js feedback urlcheck params takeover buckets nuclei screens analyze llm)
ACTIVE_STAGES=" permute probe ports crawl js feedback urlcheck params takeover buckets nuclei screens "
declare -A PROFILE_STAGES=(
    [passive]="passive resolve archive analyze"
    [standard]="passive resolve probe archive crawl js feedback urlcheck takeover analyze"
    [deep]="passive resolve permute probe ports archive crawl js feedback urlcheck takeover nuclei screens analyze"
)
EXTRA_PORTS="8000,8008,8080,8081,8443,8888,9000,9090,9443,3000,5000,7001,10000"
SCOPE_AUTO_MARK="# auto-generated for passive runs only"

# ---- defaults (recon.conf may override; CLI overrides both) ----
DOMAIN="" SCOPE_FILE="" OUT="" PROFILE="standard"
RATE=50 THREADS=25 HEADER="" USER_AGENT="" TOP=25 NOTIFY_MIN=40
ONLY="" SKIP="" RESUME=false ANALYZE_ONLY=false NUCLEI=false NOTIFY=false WEBHOOK=""
ASN=false BUCKETS=false PARAMS=false LLM=false
PERM_MAX=20000 URL_CAP=500 JS_CAP=500 PASSIVE_TIMEOUT=900
LOG_FILE=""

usage() {
    cat <<EOF
Ultimate Recon v$VERSION: ranked, explained, diffed bug bounty recon.

Usage: ./recon.sh -d example.com -s scope.txt [options]

Target:
  -d, --domain DOMAIN     Root domain to enumerate (optional if the scope file has *.roots)
  -s, --scope FILE        Scope file: '*.example.com', 'example.com', '!excluded.example.com'
                          Required for every profile except 'passive'.
  -o, --output DIR        Workspace directory (default: recon_<domain>)

What to run:
  -p, --profile NAME      passive | standard (default) | deep
      --nuclei            Add targeted nuclei (-as, cluster representatives only)
      --asn               Add ASN/IP-range expansion (asnmap). Only IPs inside scope CIDRs are used;
                          other ranges are listed in TRIAGE.md, never scanned
      --buckets           Add name-guessed S3/GCS bucket checks (requests go to AWS/Google only)
      --params            Add hidden-parameter discovery (Arjun) on the top-scored endpoints
      --llm-summary       Write SUMMARY.md with an LLM. LLM_PROVIDER=ollama (default, local) or
                          anthropic (sends TRIAGE.md to Anthropic; needs ANTHROPIC_API_KEY)
      --only LIST         Run only these stages (comma list) on the existing workspace
      --skip LIST         Skip these stages
      --resume            Continue an interrupted run (skip stages marked done)
      --analyze-only      Re-score and re-render from raw/ without network traffic

Politeness (applied to every active tool):
      --rate N            Max requests/second (default $RATE)
      --threads N         Concurrency (default $THREADS)
      --header 'K: V'     Extra header, e.g. 'X-Bug-Bounty: yourhandle'
      --ua STRING         User-Agent

Output:
      --top N             Leads in TRIAGE.md (default $TOP)
      --notify            Send new high-signal items via ProjectDiscovery 'notify'
      --webhook URL       Send them as JSON ({content,text}) to a Slack/Discord-style webhook
  -h, --help              This help      -V, --version   Print version

Stages: ${ALL_STAGES[*]}
Profiles:
  passive   ${PROFILE_STAGES[passive]}
  standard  ${PROFILE_STAGES[standard]}
  deep      ${PROFILE_STAGES[deep]}

Config: KEY=VALUE lines in \$RECON_CONF, ./recon.conf or ~/.config/ultimate-recon/recon.conf
        (keys: RATE THREADS HEADER USER_AGENT PROFILE TOP NOTIFY_MIN WEBHOOK)

Start with TRIAGE.md in the workspace; new.md lists changes since the previous run.
EOF
}

# ---------------------------------------------------------------- helpers

# Colour only on a terminal and never with NO_COLOR (https://no-color.org); logs/run.log stays plain.
if [[ -t 2 && -z "${NO_COLOR:-}" ]]; then
    C_DIM=$'\e[2m' C_BOLD=$'\e[1m' C_RED=$'\e[31m' C_YEL=$'\e[33m' C_GRN=$'\e[32m' C_RST=$'\e[0m'
else
    C_DIM="" C_BOLD="" C_RED="" C_YEL="" C_GRN="" C_RST=""
fi

emit() {  # emit COLOUR MESSAGE
    local ts
    ts=$(date +%H:%M:%S)
    printf '%s[%s]%s %s%s%s\n' "$C_DIM" "$ts" "$C_RST" "$1" "$2" "${1:+$C_RST}" >&2
    if [[ -n "$LOG_FILE" ]]; then printf '[%s] %s\n' "$ts" "$2" >>"$LOG_FILE"; fi
}
log() { emit "" "$*"; }
warn() { emit "$C_YEL" "WARN: $*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# Records a skipped/degraded stage so TRIAGE.md can say what is missing.
note_skip() {
    warn "$1"
    printf '%s\n' "$1" >>raw/skipped.txt
}

run_to() {  # run_to SECONDS cmd...  (timeout when available)
    local secs=$1; shift
    if have timeout; then timeout "$secs" "$@"; else "$@"; fi
}

py() { "$PY" "$ANALYZE" "$1" . "${@:2}"; }

is_int() { [[ "$1" =~ ^[0-9]+$ ]]; }

find_python() {
    local c
    for c in python3 python; do
        # the Windows Store 'python3' stub exists but exits non-zero
        if have "$c" && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
            PY=$c; return 0
        fi
    done
    die "Python 3.8+ is required (lib/analyze.py)"
}

# ProjectDiscovery httpx, not the Python 'httpx' CLI that shares its name.
find_httpx() {
    HTTPX=""
    local c
    for c in "${HTTPX_BIN:-}" httpx "$HOME/go/bin/httpx"; do
        if [[ -z "$c" ]] || ! have "$c"; then continue; fi
        if "$c" -version 2>&1 | grep -qi projectdiscovery; then HTTPX=$c; return 0; fi
    done
    if have httpx; then warn "'httpx' on PATH is not ProjectDiscovery httpx (Python httpx?). Set HTTPX_BIN or fix PATH."; fi
    return 1
}

load_config() {
    local f key val line
    for f in "${RECON_CONF:-}" ./recon.conf "$HOME/.config/ultimate-recon/recon.conf"; do
        [[ -n "$f" && -f "$f" ]] || continue
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ "$line" =~ ^[[:space:]]*(RATE|THREADS|HEADER|USER_AGENT|PROFILE|TOP|NOTIFY_MIN|WEBHOOK)=(.*)$ ]] || continue
            key=${BASH_REMATCH[1]} val=${BASH_REMATCH[2]}
            val=${val#\"}; val=${val%\"}; val=${val#\'}; val=${val%\'}
            printf -v "$key" '%s' "$val"   # assignment only; the file is never executed
        done <"$f"
        CONFIG_USED=$f
        return 0
    done
}

normalize_domain() {  # sets DOMAIN; exits the main shell on bad input
    local d=${1,,}
    d=${d#http://}; d=${d#https://}; d=${d%%/*}; d=${d%%:*}; d=${d%.}
    [[ "$d" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{1,62}$ ]] || die "invalid domain: '$1'"
    DOMAIN=$d
}

parse_args() {
    [[ $# -eq 0 ]] && { usage; exit 0; }
    while [[ $# -gt 0 ]]; do
        case $1 in
            -d|--domain) [[ $# -ge 2 ]] || die "$1 needs a value"; normalize_domain "$2"; shift 2 ;;
            -s|--scope) [[ $# -ge 2 ]] || die "$1 needs a value"; SCOPE_FILE=$2; shift 2 ;;
            -o|--output) [[ $# -ge 2 ]] || die "$1 needs a value"; OUT=$2; shift 2 ;;
            -p|--profile) [[ $# -ge 2 ]] || die "$1 needs a value"; PROFILE=$2; shift 2 ;;
            --rate) [[ $# -ge 2 ]] || die "$1 needs a value"; RATE=$2; shift 2 ;;
            --threads) [[ $# -ge 2 ]] || die "$1 needs a value"; THREADS=$2; shift 2 ;;
            --header) [[ $# -ge 2 ]] || die "$1 needs a value"; HEADER=$2; shift 2 ;;
            --ua) [[ $# -ge 2 ]] || die "$1 needs a value"; USER_AGENT=$2; shift 2 ;;
            --top) [[ $# -ge 2 ]] || die "$1 needs a value"; TOP=$2; shift 2 ;;
            --only) [[ $# -ge 2 ]] || die "$1 needs a value"; ONLY=$2; shift 2 ;;
            --skip) [[ $# -ge 2 ]] || die "$1 needs a value"; SKIP=$2; shift 2 ;;
            --webhook) [[ $# -ge 2 ]] || die "$1 needs a value"; WEBHOOK=$2; shift 2 ;;
            --resume) RESUME=true; shift ;;
            --analyze-only) ANALYZE_ONLY=true; ONLY=analyze; shift ;;
            --nuclei) NUCLEI=true; shift ;;
            --asn) ASN=true; shift ;;
            --buckets) BUCKETS=true; shift ;;
            --params) PARAMS=true; shift ;;
            --llm-summary) LLM=true; shift ;;
            --notify) NOTIFY=true; shift ;;
            -h|--help) usage; exit 0 ;;
            -V|--version) echo "ultimate-recon $VERSION"; exit 0 ;;
            *) die "unknown option: $1 (see --help)" ;;
        esac
    done
    [[ -n "${PROFILE_STAGES[$PROFILE]:-}" ]] || die "unknown profile '$PROFILE' (passive|standard|deep)"
    local n
    for n in RATE THREADS TOP NOTIFY_MIN; do is_int "${!n}" && [[ ${!n} -ge 1 ]] || die "$n must be a positive integer"; done
    [[ $THREADS -le 500 ]] || die "THREADS must be <= 500"
    if [[ -n "$HEADER" && "$HEADER" != *:* ]]; then die "--header must look like 'Name: value'"; fi
    if [[ -n "$SCOPE_FILE" ]]; then
        [[ -r "$SCOPE_FILE" ]] || die "scope file not readable: $SCOPE_FILE"
        SCOPE_FILE="$(cd "$(dirname "$SCOPE_FILE")" && pwd)/$(basename "$SCOPE_FILE")"
    fi
    if [[ "$PROFILE" == passive ]] && [[ "$NUCLEI" == true || "$BUCKETS" == true || "$PARAMS" == true ]]; then
        die "--nuclei/--buckets/--params send requests; not allowed with --profile passive"
    fi
    if [[ -z "$DOMAIN" && -n "$SCOPE_FILE" ]]; then  # first wildcard root in the scope file
        local root
        root=$(grep -Eo '^[[:space:]]*\*\.[A-Za-z0-9.-]+' "$SCOPE_FILE" | head -1 | sed 's/^[[:space:]]*\*\.//')
        [[ -n "$root" ]] && normalize_domain "$root"
    fi
    [[ -n "$DOMAIN" ]] || die "a domain is required (-d example.com, or a scope file with '*.example.com')"
    [[ -n "$OUT" ]] || OUT="recon_$DOMAIN"
}

stage_list() {  # prints the selected stages in pipeline order
    local wanted=" ${PROFILE_STAGES[$PROFILE]} " s
    [[ "$NUCLEI" == true ]] && wanted+=" nuclei "
    [[ "$ASN" == true ]] && wanted+=" asn "
    [[ "$BUCKETS" == true ]] && wanted+=" buckets "
    [[ "$PARAMS" == true ]] && wanted+=" params "
    [[ "$LLM" == true ]] && wanted+=" llm "
    if [[ -n "$ONLY" ]]; then wanted=" ${ONLY//,/ } "; fi
    for s in ${ONLY//,/ } ${SKIP//,/ }; do
        [[ " ${ALL_STAGES[*]} " == *" $s "* ]] || die "unknown stage '$s' (stages: ${ALL_STAGES[*]})"
    done
    for s in "${ALL_STAGES[@]}"; do
        if [[ "$wanted" == *" $s "* && ",$SKIP," != *",$s,"* ]]; then printf '%s\n' "$s"; fi
    done
}

setup_workspace() {
    mkdir -p "$OUT" || die "cannot create $OUT"
    cd "$OUT" || die "cannot enter $OUT"
    mkdir -p raw logs state .done
    LOG_FILE="$PWD/logs/run.log"

    if [[ -n "$SCOPE_FILE" ]]; then
        cp "$SCOPE_FILE" scope.txt || die "cannot copy scope file"
    elif [[ ! -f scope.txt ]]; then
        printf '%s\n*.%s\n%s\n' "$SCOPE_AUTO_MARK" "$DOMAIN" "$DOMAIN" >scope.txt
    fi
    grep -Eq '^[[:space:]]*[^#[:space:]!-]' scope.txt || die "scope.txt has no in-scope entries"
}

# Fresh run: keep the previous raw/ as raw.prev, snapshot state for diffing.
start_fresh_run() {
    rm -rf raw.prev
    if [[ -d raw ]]; then mv raw raw.prev; fi
    rm -rf .done
    mkdir -p raw .done
    py baseline
}

record_tools() {
    local t v
    : >raw/tools.txt
    for t in subfinder dnsx alterx katana urlfinder gau jsluice nuclei notify gowitness; do
        have "$t" || continue
        v=$(run_to 15 "$t" -version 2>&1 | grep -Eo 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1)
        printf '%s %s\n' "$t" "${v:-unknown}" >>raw/tools.txt
    done
    if [[ -n "$HTTPX" ]]; then
        v=$(run_to 15 "$HTTPX" -version 2>&1 | grep -Eo 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1)
        printf 'httpx %s\n' "${v:-unknown}" >>raw/tools.txt
    fi
}

check_provider_config() {
    local cfg="${SUBFINDER_PROVIDER_CONFIG:-$HOME/.config/subfinder/provider-config.yaml}"
    if [[ ! -f "$cfg" ]] || ! grep -Eq '^[[:space:]]*-[[:space:]]*[^[:space:]]' "$cfg"; then
        note_skip "passive: no subfinder API keys in $cfg (coverage is much lower without them)"
    fi
}

# resolve_file IN OUT_JSONL : dnsx when present, else the Python socket fallback
resolve_file() {
    local in=$1 out=$2 base=${2%.jsonl}
    if ! have dnsx; then py resolve --threads "$THREADS" <"$in" >"$out"; return; fi
    dnsx -l "$in" -a -aaaa -cname -json -silent -t "$THREADS" -o "$base.main.jsonl" >/dev/null 2>>logs/tools.log || return 1
    # dangling CNAMEs: dnsx drops NXDOMAIN answers when record types are given, so check them separately
    py dnsleft --main "${base#raw/}.main.jsonl" <"$in" >"$base.left.txt"
    : >"$base.cname.jsonl"; : >"$base.nx.jsonl"
    if [[ -s "$base.left.txt" ]]; then
        dnsx -l "$base.left.txt" -cname -json -silent -t "$THREADS" -o "$base.cname.jsonl" >/dev/null 2>>logs/tools.log
        py cnametargets --cname "${base#raw/}.cname.jsonl" | sort -u >"$base.targets.txt"
        if [[ -s "$base.targets.txt" ]]; then
            dnsx -l "$base.targets.txt" -rcode nxdomain -json -silent -t "$THREADS" -o "$base.nx.jsonl" >/dev/null 2>>logs/tools.log
        fi
    fi
    py dnsmerge --main "${base#raw/}.main.jsonl" --cname "${base#raw/}.cname.jsonl" --nx "${base#raw/}.nx.jsonl"         --output "${out#raw/}"
}

# probe_file IN OUT_JSONL [extra httpx args...]
probe_file() {
    local in=$1 out=$2; shift 2
    "$HTTPX" -l "$in" -json -silent -sc -title -td -server -cl -ct -cdn -favicon -hash sha256 -location -ip -cname \
        -rl "$RATE" -t "$THREADS" -timeout 10 -retries 1 "${HDR_ARGS[@]}" "$@" -o "$out" >/dev/null 2>>logs/tools.log
}

need_httpx() {
    [[ -n "$HTTPX" ]] && return 0
    note_skip "$1: ProjectDiscovery httpx not found"
    return 1
}

normalize_urls() { py urls --cap "$URL_CAP" >/dev/null 2>>logs/run.log; }

scope_roots() {  # -d plus every *.root in scope.txt
    { echo "$DOMAIN"; grep -Eo '^[[:space:]]*\*\.[A-Za-z0-9.-]+' scope.txt | sed 's/^[[:space:]]*\*\.//'; }         | tr '[:upper:]' '[:lower:]' | sort -u
}

# ---------------------------------------------------------------- stages

stage_passive() {
    local root
    : >raw/subs_raw.txt
    if have subfinder; then check_provider_config; else note_skip "passive: subfinder not found (crt.sh only)"; fi
    for root in $(scope_roots); do
        printf '%s\n' "$root" >>raw/subs_raw.txt
        if have subfinder; then
            run_to "$PASSIVE_TIMEOUT" subfinder -d "$root" -all -silent >>raw/subs_raw.txt 2>>logs/tools.log \
                || warn "subfinder failed for $root"
        fi
        if run_to 120 curl -sS --max-time 90 "https://crt.sh/?q=%25.$root&output=json" -o "raw/crtsh_$root.json" 2>>logs/tools.log; then
            py crtsh --file "crtsh_$root.json" >>raw/subs_raw.txt
        else
            warn "crt.sh unavailable for $root"
        fi
    done
    py scope <raw/subs_raw.txt | sort -u >raw/subs.txt
    log "   $(wc -l <raw/subs.txt | tr -d ' ') in-scope names"
}

stage_resolve() {
    [[ -s raw/subs.txt ]] || { warn "resolve: no names"; : >raw/dns_clean.jsonl; return 0; }
    have dnsx || note_skip "resolve: dnsx not found (socket fallback: no AAAA, no dangling-CNAME data for takeover checks)"
    resolve_file raw/subs.txt raw/dns.jsonl || return 1
    py wildcard --threads "$THREADS" 2>>logs/run.log
    log "   $(py hosts | wc -l | tr -d ' ') resolving hosts"
}

stage_permute() {
    have alterx || { note_skip "permute: alterx not found"; return 0; }
    py hosts >raw/perm_seed.txt
    alterx -l raw/perm_seed.txt -silent 2>>logs/tools.log | head -n "$PERM_MAX" | py scope | sort -u \
        | grep -vxFf raw/subs.txt >raw/perm_candidates.txt
    [[ -s raw/perm_candidates.txt ]] || { log "   no permutation candidates"; return 0; }
    resolve_file raw/perm_candidates.txt raw/perm_dns.jsonl || return 1
    py wildcard --input perm_dns.jsonl --output perm_dns_clean.jsonl --threads "$THREADS" 2>>logs/run.log
}

stage_probe() {
    need_httpx probe || return 0
    { py hosts; cat raw/asn_inscope_ips.txt 2>/dev/null; } | sort -u >raw/probe_in.txt
    [[ -s raw/probe_in.txt ]] || { warn "probe: no resolving hosts"; return 0; }
    probe_file raw/probe_in.txt raw/http.jsonl
    log "   $(wc -l <raw/http.jsonl | tr -d ' ') web services"
}

stage_ports() {
    need_httpx ports || return 0
    py noncdn >raw/ports_in.txt
    [[ -s raw/ports_in.txt ]] || return 0
    probe_file raw/ports_in.txt raw/ports_http.jsonl -ports "$EXTRA_PORTS"
}

stage_archive() {
    local root
    : >raw/urls_passive_raw.txt
    for root in $(scope_roots); do
        if have urlfinder; then
            run_to "$PASSIVE_TIMEOUT" urlfinder -d "$root" -silent >>raw/urls_passive_raw.txt 2>>logs/tools.log
        elif have gau; then
            run_to "$PASSIVE_TIMEOUT" gau --subs "$root" >>raw/urls_passive_raw.txt 2>>logs/tools.log
        else
            # legacy v2 behaviour, now bounded: Wayback CDX directly
            run_to 300 curl -sS --max-time 240 \
                "https://web.archive.org/cdx/search/cdx?url=*.$root/*&output=text&fl=original&collapse=urlkey&limit=200000" \
                >>raw/urls_passive_raw.txt 2>>logs/tools.log || warn "wayback query failed for $root"
        fi
    done
    have urlfinder || have gau || note_skip "archive: urlfinder/gau not found (Wayback CDX only)"
    py scope <raw/urls_passive_raw.txt | sort -u >raw/urls_passive.txt
    log "   $(wc -l <raw/urls_passive.txt | tr -d ' ') archived in-scope URLs"
}

stage_crawl() {
    have katana || { note_skip "crawl: katana not found"; return 0; }
    py reps >/dev/null
    [[ -s raw/reps.txt ]] || { warn "crawl: no web services"; return 0; }
    katana -list raw/reps.txt -jc -d 2 -jsonl -silent -rl "$RATE" -c "$THREADS" -timeout 10 "${HDR_ARGS[@]}" \
        -ef png,jpg,jpeg,gif,svg,ico,woff,woff2,ttf,eot,css,mp4,webp -o raw/katana.jsonl >/dev/null 2>>logs/tools.log
    log "   $(wc -l <raw/katana.jsonl 2>/dev/null | tr -d ' ') crawled endpoints from $(wc -l <raw/reps.txt | tr -d ' ') cluster representatives"
}

stage_js() {
    local hdr=()
    [[ -n "$HEADER" ]] && hdr=(--header "$HEADER")
    py jsurls --cap "$JS_CAP" >raw/js_urls.tsv
    [[ -s raw/js_urls.tsv ]] || { log "   no JavaScript files"; return 0; }
    py fetchjs --rate "$RATE" --threads "$THREADS" --ua "$USER_AGENT" "${hdr[@]}" <raw/js_urls.tsv 2>>logs/run.log
    if have jsluice && compgen -G 'raw/js/files/*.js' >/dev/null; then
        (cd raw/js/files && find . -name '*.js' -print0 | xargs -0 jsluice urls >../../js_urls.jsonl 2>>../../../logs/tools.log
         find . -name '*.js' -print0 | xargs -0 jsluice secrets >../../js_secrets.jsonl 2>>../../../logs/tools.log)
    else
        have jsluice || note_skip "js: jsluice not found (regex fallback extraction)"
        py jsfallback
    fi
}

stage_feedback() {
    normalize_urls
    py newsubs | head -n 500 >raw/feedback_subs.txt
    [[ -s raw/feedback_subs.txt ]] || { log "   no new names from URLs/JS"; return 0; }
    log "   $(wc -l <raw/feedback_subs.txt | tr -d ' ') new names from URLs/JS → resolve + probe"
    sort -u raw/subs.txt raw/feedback_subs.txt -o raw/subs.txt
    resolve_file raw/feedback_subs.txt raw/feedback_dns.jsonl || return 1
    py wildcard --input feedback_dns.jsonl --output feedback_dns_clean.jsonl --threads "$THREADS" 2>>logs/run.log
    need_httpx feedback || return 0
    py hosts | grep -xFf raw/feedback_subs.txt >raw/feedback_probe_in.txt
    [[ -s raw/feedback_probe_in.txt ]] && probe_file raw/feedback_probe_in.txt raw/feedback_http.jsonl
    return 0
}

stage_urlcheck() {
    normalize_urls
    [[ -s raw/urls_interesting.txt ]] || { log "   no interesting URLs"; return 0; }
    need_httpx urlcheck || return 0
    "$HTTPX" -l raw/urls_interesting.txt -json -silent -sc -cl -ct -title -rl "$RATE" -t "$THREADS" -timeout 10 \
        -retries 1 "${HDR_ARGS[@]}" -o raw/urls_live.jsonl >/dev/null 2>>logs/tools.log
}

stage_takeover() {
    py takeover-targets >raw/takeover_in.txt
    if ! have nuclei; then note_skip "takeover: nuclei not found (DNS-only dangling CNAME check)"; return 0; fi
    [[ -s raw/takeover_in.txt ]] || return 0
    nuclei -l raw/takeover_in.txt -tags takeover -jsonl -silent -rl "$RATE" -c "$THREADS" "${HDR_ARGS[@]}" \
        -o raw/takeover_nuclei.jsonl >/dev/null 2>>logs/tools.log
}

stage_nuclei() {
    have nuclei || { note_skip "nuclei: not found"; return 0; }
    py reps >/dev/null
    [[ -s raw/reps.txt ]] || return 0
    nuclei -l raw/reps.txt -as -es info -jsonl -silent -rl "$RATE" -c "$THREADS" "${HDR_ARGS[@]}" \
        -o raw/nuclei.jsonl >/dev/null 2>>logs/tools.log
}

stage_screens() {
    have gowitness || { note_skip "screens: gowitness not found"; return 0; }
    py reps >/dev/null
    [[ -s raw/reps.txt ]] || return 0
    mkdir -p raw/screens
    gowitness scan file -f raw/reps.txt -s raw/screens --write-none -t "$THREADS" >/dev/null 2>>logs/tools.log
}

stage_analyze() {
    local extra=()
    [[ "$ANALYZE_ONLY" == true ]] && extra=(--analyze-only)
    local summary
    summary=$(py finalize --top "$TOP" --profile "$PROFILE" --notify-min "$NOTIFY_MIN" "${extra[@]}") || return 1
    log "   $summary"
    if [[ -s raw/notify.txt ]]; then
        if [[ "$NOTIFY" == true ]]; then
            if have notify; then notify -silent -bulk -data raw/notify.txt >/dev/null 2>>logs/tools.log || warn "notify failed"
            else warn "--notify: 'notify' not installed"; fi
        fi
        if [[ -n "$WEBHOOK" ]]; then
            curl -sS -m 20 -H 'Content-Type: application/json' --data-binary @raw/notify.json "$WEBHOOK" >/dev/null \
                2>>logs/tools.log || warn "webhook delivery failed"
        fi
    fi
}

stage_asn() {
    have asnmap || { note_skip "asn: asnmap not found"; return 0; }
    local root
    : >raw/asn_cidrs.txt
    for root in $(scope_roots); do
        run_to 300 asnmap -d "$root" -silent >>raw/asn_cidrs.txt 2>>logs/tools.log \
            || warn "asnmap failed for $root (it needs a ProjectDiscovery Cloud key: asnmap -auth)"
    done
    py asn 2>>logs/run.log
    log "   $(wc -l <raw/asn_inscope_ips.txt | tr -d ' ') in-scope IPs, $(wc -l <raw/asn_candidates.txt | tr -d ' ') ranges outside scope"
    if [[ -s raw/asn_inscope_ips.txt ]] && have dnsx; then
        dnsx -l raw/asn_inscope_ips.txt -ptr -json -silent -t "$THREADS" -o raw/asn_ptr.jsonl >/dev/null 2>>logs/tools.log
        py ptrnames >raw/asn_ptr_names.txt
        if [[ -f raw/subs.txt ]]; then sort -u raw/subs.txt raw/asn_ptr_names.txt -o raw/subs.txt; fi
    fi
    return 0
}

stage_params() {
    have arjun || { note_skip "params: arjun not found (pip install arjun)"; return 0; }
    py paramtargets --cap 20 >raw/params_in.txt
    [[ -s raw/params_in.txt ]] || { log "   no endpoints for parameter discovery"; return 0; }
    local hdrs="" extra=()
    [[ -n "$HEADER" ]] && hdrs=$HEADER
    if [[ -n "$USER_AGENT" ]]; then hdrs=${hdrs:+$hdrs$'\n'}"User-Agent: $USER_AGENT"; fi
    [[ -n "$hdrs" ]] && extra=(--headers "$hdrs")
    rm -f raw/arjun.json
    arjun -i raw/params_in.txt -oJ raw/arjun.json -t "$THREADS" --rate-limit "$RATE" -q "${extra[@]}" \
        >/dev/null 2>>logs/tools.log
    return 0
}

stage_buckets() {
    py buckets --rate "$RATE" --threads "$THREADS" --ua "$USER_AGENT" 2>>logs/run.log
}

stage_llm() {
    local provider=${LLM_PROVIDER:-ollama}
    case $provider in ollama|anthropic) ;; *) warn "llm: LLM_PROVIDER must be ollama or anthropic"; return 1 ;; esac
    py llmrequest --provider "$provider" --model "${LLM_MODEL:-}" || return 1
    rm -f raw/llm_response.json SUMMARY.md
    if [[ $provider == anthropic ]]; then
        [[ -n "${ANTHROPIC_API_KEY:-}" ]] || { warn "llm: ANTHROPIC_API_KEY is not set"; return 1; }
        warn "llm: sending TRIAGE.md (target hostnames, redacted secrets) to Anthropic"
        curl -sS -m 600 "${LLM_BASE_URL:-https://api.anthropic.com}/v1/messages" \
            -H "x-api-key: $ANTHROPIC_API_KEY" -H "anthropic-version: 2026-10-21" \
            -H "anthropic-beta: server-side-fallback-2026-07-01" -H "content-type: application/json" \
            --data-binary @raw/llm_request.json -o raw/llm_response.json 2>>logs/tools.log || return 1
    else
        curl -sS -m 600 "${LLM_BASE_URL:-http://127.0.0.1:11434}/api/generate" -H "content-type: application/json" \
            --data-binary @raw/llm_request.json -o raw/llm_response.json 2>>logs/tools.log || return 1
    fi
    py llmparse --provider "$provider" 2>>logs/run.log || return 1
    log "   SUMMARY.md written ($provider)"
}

duration() { if (($1 >= 60)); then printf '%dm%02ds' $(($1 / 60)) $(($1 % 60)); else printf '%ds' "$1"; fi; }

run_stage() {  # run_stage NAME INDEX TOTAL
    local s=$1 tag="[$2/$3]" t0=$SECONDS secs status
    if [[ "$RESUME" == true && -f ".done/$s" ]]; then log "$tag $s: already done"; return 0; fi
    emit "$C_BOLD" "$tag $s"
    if "stage_$s"; then
        secs=$((SECONDS - t0)) status=ok
        touch ".done/$s"
        emit "$C_GRN" "   done $s ($(duration "$secs"))"
    else
        secs=$((SECONDS - t0)) status=failed
        emit "$C_RED" "   $s failed after $(duration "$secs") (details in logs/tools.log); continuing"
        FAILED+=("$s")
    fi
    # stage timings for report.html (Run tab); the last record per stage wins
    printf '{"stage":"%s","status":"%s","secs":%d}\n' "$s" "$status" "$secs" >>raw/stages.jsonl
}

main() {
    CONFIG_USED=""
    load_config
    parse_args "$@"
    find_python
    find_httpx || true

    HDR_ARGS=()
    [[ -n "$HEADER" ]] && HDR_ARGS+=(-H "$HEADER")
    [[ -n "$USER_AGENT" ]] && HDR_ARGS+=(-H "User-Agent: $USER_AGENT")

    local stages s
    stages=$(stage_list) || exit 1
    setup_workspace

    for s in $stages; do
        if [[ "$ACTIVE_STAGES" == *" $s "* ]] && head -1 scope.txt | grep -qF "$SCOPE_AUTO_MARK"; then
            die "stage '$s' sends traffic to the target: pass a scope file (-s scope.txt), e.g. echo '*.$DOMAIN' > scope.txt"
        fi
    done

    exec </dev/null  # ProjectDiscovery tools also read targets from a non-tty stdin and would hang
    if [[ -z "$ONLY" && "$RESUME" != true ]]; then start_fresh_run; fi
    record_tools
    trap 'log "interrupted: continue with --resume"; exit 130' INT TERM

    log "ultimate-recon $VERSION · $DOMAIN · profile $PROFILE · rate ${RATE}/s · threads $THREADS${CONFIG_USED:+ · config $CONFIG_USED}"
    local i=0 total t0=$SECONDS f
    total=$(wc -w <<<"$stages" | tr -d ' ')
    FAILED=()
    for s in $stages; do i=$((i + 1)); run_stage "$s" "$i" "$total"; done

    if ((${#FAILED[@]})); then
        emit "$C_RED" "finished in $(duration $((SECONDS - t0))) · failed: ${FAILED[*]}"
    else
        emit "$C_GRN" "finished in $(duration $((SECONDS - t0))) · $total stage(s) ok"
    fi
    for f in "TRIAGE.md:start here" "report.html:dashboard" "new.md:changes" "hosts.csv:all hosts"; do
        if [[ -f ${f%%:*} ]]; then log "   $(printf '%-11s' "${f#*:}") $PWD/${f%%:*}"; fi
    done
}

main "$@"
