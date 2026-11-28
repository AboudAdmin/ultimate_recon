# Shared helpers for test stubs: log every call, look up flag values.
printf '%s %s\n' "$(basename "$0")" "$*" >>"${STUB_LOG:-/dev/null}"
arg() { local f=$1; shift; while [[ $# -gt 0 ]]; do if [[ $1 == "$f" ]]; then printf '%s' "${2:-}"; return 0; fi; shift; done; return 1; }
has() { local f=$1; shift; local a; for a in "$@"; do [[ $a == "$f" ]] && return 0; done; return 1; }
