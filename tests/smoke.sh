#!/usr/bin/env bash
# End-to-end test of recon.sh against stub tools (tests/stubs). No network traffic:
# curl is stubbed, JS is served by a local server, DNS answers come from the dnsx stub.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
FAIL=0
PY=python3; python3 -c 1 >/dev/null 2>&1 || PY=python

export STUB_DIR="$T/stubdata" STUB_LOG="$T/stubdata/calls.log" HOME="$T/home"
mkdir -p "$STUB_DIR" "$HOME"
unset RECON_CONF HTTPX_BIN

JS_PORT=$("$PY" -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
export JS_PORT
# self-terminating server so a killed test never leaves it running
"$PY" -c "
import functools,http.server,threading,sys
class Q(http.server.SimpleHTTPRequestHandler):
    def log_message(self,*a): pass
h=functools.partial(Q,directory=sys.argv[2])
s=http.server.ThreadingHTTPServer(('127.0.0.1',int(sys.argv[1])),h)
threading.Timer(300,s.shutdown).start();s.serve_forever()" "$JS_PORT" "$ROOT/tests/fixtures/web" &
SRV=$!
trap 'kill $SRV 2>/dev/null; rm -rf "$T"' EXIT
sleep 1

pass() { printf '  ok   %s\n' "$1"; }
fail() { printf '  FAIL %s\n' "$1"; FAIL=1; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi; }
contains() { grep -qF -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }
json_valid() {  # every line of every raw/*.jsonl parses
    "$PY" - "$1" <<'EOF'
import glob, json, os, sys
bad = 0
for p in glob.glob(os.path.join(sys.argv[1], "raw", "**", "*.jsonl"), recursive=True):
    for line in open(p, encoding="utf-8"):
        if line.strip():
            try: json.loads(line)
            except ValueError: bad += 1; print("bad line in", p)
sys.exit(1 if bad else 0)
EOF
}
recon() { PATH="$ROOT/tests/stubs:$PATH" timeout 120 bash "$ROOT/recon.sh" "$@"; }

cd "$T" || exit 1
printf '*.example.com\nexample.com\n!corp.example.com\n!*.corp.example.com\n' >scope.txt
W="$T/ws"

echo "1. standard profile"
recon -d example.com -s scope.txt -o "$W" --rate 7 --header 'X-Bug-Bounty: smoke' --ua 'smoke-ua' >"$T/run1.log" 2>&1
check "exit status 0" test $? -eq 0
check "TRIAGE.md written" test -s "$W/TRIAGE.md"
check "takeover candidate is the top lead" sh -c "sed -n '/^## 1\\./,/^## 2\\./p' '$W/TRIAGE.md' | grep -q 'dangling CNAME → oldapp.herokuapp.com (Heroku)'"
check "Jenkins lead with reason" contains "$W/TRIAGE.md" "Jenkins exposed"
check "JS endpoints attributed to the page host" sh -c "grep -A8 '^## .*https://app.example.com' '$W/TRIAGE.md' | grep -q 'endpoints only seen in JS'"
check "secret redacted, raw kept" sh -c "! grep -rq AKIAABCDEFGHIJKLMNOP '$W/TRIAGE.md' '$W/report.html' '$W/hosts.csv' && grep -q AKIAABCDEFGHIJKLMNOP '$W/raw/js_secrets.jsonl'"
check "sensitive archived file confirmed live" contains "$W/TRIAGE.md" "sensitive file reachable: /db.sql"
check "feedback: hidden-api from crawl resolved + probed" contains "$W/hosts.csv" "https://hidden-api.example.com"
check "crt.sh names merged" contains "$W/raw/subs.txt" "api.example.com"
check "out-of-scope never in outputs" sh -c "! grep -rq 'corp.example.com' '$W/TRIAGE.md' '$W/hosts.csv' '$W/raw/subs.txt' '$W/raw/probe_in.txt' '$W/raw/urls_norm.jsonl' '$W/raw/urls_interesting.txt'"
check "out-of-scope not probed by httpx" sh -c "! grep '^httpx' '$STUB_LOG' | grep -q corp"
check "header passed to httpx/katana/nuclei" sh -c "for t in httpx katana nuclei; do grep \"^\$t .*-l\" '$STUB_LOG' | grep -q 'X-Bug-Bounty: smoke' || exit 1; done"
check "User-Agent passed" sh -c "grep '^katana' '$STUB_LOG' | grep -q 'User-Agent: smoke-ua'"
check "rate passed to httpx/katana/nuclei" sh -c "for t in httpx katana nuclei; do grep \"^\$t .*-l\" '$STUB_LOG' | grep -q -- '-rl 7' || exit 1; done"
check "takeover templates run, full nuclei not run" sh -c "grep -q -- '-tags takeover' '$STUB_LOG' && ! grep -q -- ' -as ' '$STUB_LOG'"
check "jsluice missing -> fallback noted" contains "$W/TRIAGE.md" "jsluice not found"
check "all raw JSONL valid" json_valid "$W"
check "report.html self-contained (no external scripts)" sh -c "! grep -Eq '<script[^>]+src=|<link[^>]+href=\"http' '$W/report.html'"
check "stage timings recorded for the report" sh -c "grep -q '\"stage\":\"probe\",\"status\":\"ok\"' '$W/raw/stages.jsonl'"
check "terminal progress + summary, run.log free of colour codes" sh -c "grep -q '\[1/' '$W/logs/run.log' && grep -q 'finished in' '$W/logs/run.log' && ! grep -q \"\$(printf '\033')\" '$W/logs/run.log'"
check "first run is a baseline" contains "$W/new.md" "First run"
check "stage markers written" test -f "$W/.done/analyze"

echo "2. second run: new host + webhook"
echo grafana.example.com >"$STUB_DIR/extra"
recon -d example.com -o "$W" --webhook http://127.0.0.1:9/hook --notify >"$T/run2.log" 2>&1
check "exit status 0 (scope reused from workspace)" test $? -eq 0
check "new.md lists only the new host" sh -c "grep -q 'grafana.example.com' '$W/new.md' && ! grep -q 'www.example.com' '$W/new.md'"
check "new host flagged in TRIAGE" sh -c "grep '^## .*grafana' '$W/TRIAGE.md' | grep -q 'new'"
check "webhook payload sent with the new host" contains "$STUB_DIR/webhook.json" "grafana.example.com"
check "previous raw kept as raw.prev" test -d "$W/raw.prev"
check "notify tool got the same items" contains "$STUB_DIR/notify.txt" "grafana.example.com"

echo "3. --analyze-only sends nothing"
before=$(wc -l <"$STUB_LOG")
recon -d example.com -o "$W" --analyze-only >"$T/run3.log" 2>&1
check "exit status 0" test $? -eq 0
check "no tool invoked except version probes" sh -c "[ \"\$(tail -n +$((before + 1)) '$STUB_LOG' | grep -vc -- '-version')\" -eq 0 ]"
check "diff stays stable on re-analysis" contains "$W/new.md" "grafana.example.com"

echo "4. scope safety"
recon -d example.com -o "$T/passive" -p passive >"$T/run4.log" 2>&1
check "passive profile runs without a scope file" test $? -eq 0
check "passive profile does not probe" sh -c "! grep -q '^httpx .*passive' '$STUB_LOG' && ! grep -q 'web services' '$T/run4.log'"
recon -d example.com -o "$T/passive" >"$T/run5.log" 2>&1
check "active profile refused without scope file" test $? -ne 0
check "refusal explains how to fix" contains "$T/run5.log" "pass a scope file"

echo "5. input validation"
recon -d 'not_a_domain;rm' >"$T/run6.log" 2>&1
check "invalid domain exits non-zero" test $? -ne 0
check "no workspace created for invalid domain" sh -c "! ls -d '$T'/recon_* 2>/dev/null"
recon -d example.com -s scope.txt --rate abc >"$T/run7.log" 2>&1
check "non-numeric rate rejected" test $? -ne 0
recon -d example.com -s scope.txt --only nosuchstage -o "$T/x" >"$T/run8.log" 2>&1
check "unknown stage rejected" test $? -ne 0

echo "6. deep profile"
rm -f "$STUB_DIR/extra"
recon -d example.com -s scope.txt -o "$T/deep" -p deep >"$T/run9.log" 2>&1
check "exit status 0" test $? -eq 0
check "permutations resolved (dev.example.com)" contains "$T/deep/hosts.csv" "https://dev.example.com"
check "permutations scoped" sh -c "! grep -q corp-dev '$T/deep/raw/perm_candidates.txt'"
check "extra ports probed on non-CDN hosts" contains "$T/deep/hosts.csv" "https://jenkins.staging.example.com:8080"
check "nuclei -as on reps, finding scored" contains "$T/deep/TRIAGE.md" "nuclei medium: jenkins-panel"
check "missing gowitness noted, run continues" contains "$T/deep/TRIAGE.md" "gowitness not found"

echo "7. resume / only"
rm -f "$T/deep/.done/analyze" "$T/deep/TRIAGE.md"
before=$(wc -l <"$STUB_LOG")
recon -d example.com -o "$T/deep" -p deep --resume >"$T/run10.log" 2>&1
check "resume reruns only unfinished stages" sh -c "test -s '$T/deep/TRIAGE.md' && [ \"\$(tail -n +$((before + 1)) '$STUB_LOG' | grep -vc -- '-version')\" -eq 0 ]"
recon -d example.com -o "$T/deep" --only probe >"$T/run11.log" 2>&1
check "--only probe runs just httpx" sh -c "tail -n +$((before + 1)) '$STUB_LOG' | grep -v -- '-version' | grep -q '^httpx' && ! tail -n +$((before + 1)) '$STUB_LOG' | grep -v -- '-version' | grep -qE '^(subfinder|katana|dnsx)'"

echo "8. Python httpx on PATH is not mistaken for ProjectDiscovery httpx"
PATH="$ROOT/tests/stubs_pyhttpx:$ROOT/tests/stubs:$PATH" timeout 120 bash "$ROOT/recon.sh" -d example.com -s scope.txt -o "$T/pyhttpx" >"$T/run12.log" 2>&1
check "run completes" test $? -eq 0
check "clash explained" contains "$T/run12.log" "not ProjectDiscovery httpx"
check "probe skip noted in TRIAGE" contains "$T/pyhttpx/TRIAGE.md" "ProjectDiscovery httpx not found"

echo "9. jsluice path (when installed)"
PATH="$ROOT/tests/stubs_jsluice:$ROOT/tests/stubs:$PATH" timeout 120 bash "$ROOT/recon.sh" -d example.com -s scope.txt -o "$T/jsl" >"$T/run13.log" 2>&1
check "run completes" test $? -eq 0
check "jsluice called for urls and secrets" sh -c "grep -q '^jsluice urls' '$STUB_LOG' && grep -q '^jsluice secrets' '$STUB_LOG'"
check "jsluice endpoints attributed to page host" sh -c "grep -A8 '^## .*https://app.example.com' '$T/jsl/TRIAGE.md' | grep -q 'endpoints only seen in JS'"
check "jsluice secret scored, value redacted" sh -c "grep -q 'possible AWSAccessKey' '$T/jsl/TRIAGE.md' && ! grep -q AKIAJSLUICEKEY000001 '$T/jsl/TRIAGE.md'"
check "no fallback note when jsluice exists" lacks "$T/jsl/TRIAGE.md" "jsluice not found"

echo "10. opt-in stages: --asn --buckets --params --llm-summary"
check "default runs never call asnmap/arjun" sh -c "! grep -qE '^(asnmap|arjun) ' '$STUB_LOG'"
printf '*.example.com
10.0.5.0/29
!corp.example.com
' >scope_ip.txt
BUCKET_URL_S3="http://127.0.0.1:$JS_PORT/s3/{}/" BUCKET_URL_GCS="http://127.0.0.1:$JS_PORT/gcs/{}/" LLM_BASE_URL=http://127.0.0.1:9     recon -d example.com -s scope_ip.txt -o "$T/opt" --asn --buckets --params --llm-summary --header 'X-Bug-Bounty: smoke' >"$T/run14.log" 2>&1
check "run completes even when the LLM endpoint is down" test $? -eq 0
check "asn: in-scope IP probed" contains "$T/opt/hosts.csv" "https://10.0.5.2"
check "asn: out-of-scope range listed, never probed" sh -c "grep -q '198.51.100.0/24' '$T/opt/TRIAGE.md' && ! grep '^httpx' '$STUB_LOG' | grep -q 198.51.100 && ! grep -q 198.51.100 '$T/opt/raw/probe_in.txt'"
check "asn: PTR name joined the subdomain list" contains "$T/opt/raw/subs.txt" "vpn.example.com"
check "buckets: public bucket reported as unverified" sh -c "grep -q 'public \`example-backups\`' '$T/opt/TRIAGE.md' && grep -q 'ownership unverified' '$T/opt/TRIAGE.md'"
check "params: arjun got rate + header, result scored" sh -c "grep '^arjun' '$STUB_LOG' | grep -q -- '--rate-limit 50' && grep '^arjun' '$STUB_LOG' | grep -q 'X-Bug-Bounty: smoke' && grep -q 'hidden parameters: admin, debug' '$T/opt/TRIAGE.md'"
check "params: only in-scope targets" sh -c "! grep -q corp '$T/opt/raw/params_in.txt'"
check "llm: failure warned, no SUMMARY.md" sh -c "grep -q 'llm failed' '$T/opt/logs/run.log' && test ! -f '$T/opt/SUMMARY.md'"
recon -d example.com -o "$T/passive2" -p passive --buckets >"$T/run15.log" 2>&1
check "passive profile refuses --buckets" test $? -ne 0

if [[ $FAIL -ne 0 ]]; then
    echo "SMOKE: FAILED (logs kept in $T)"; trap 'kill $SRV 2>/dev/null' EXIT; exit 1
fi
echo "SMOKE: all checks passed"
