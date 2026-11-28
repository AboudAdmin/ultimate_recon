#!/usr/bin/env python3
"""Analysis layer for recon.sh.

Scope filtering, DNS wildcard filtering, host clustering, URL and JS intelligence,
explainable scoring, run-over-run diffing and report generation.
Standard library only (Python >= 3.8).

Usage: analyze.py <command> <workspace> [options]   (see main() for commands)
"""
import argparse
import csv
import hashlib
import ipaddress
import html
import json
import os
import random
import re
import shutil
import socket
import string
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

# --------------------------------------------------------------------------- io

BAD_LINES = {}  # path -> count of unparseable JSONL lines (reported in TRIAGE.md)


def raw(w, *parts):
    return os.path.join(w, "raw", *parts)


def read_lines(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return [line.strip() for line in f if line.strip()]
    except (FileNotFoundError, NotADirectoryError):
        return []


def read_jsonl(path):
    """Yield (line_number, dict). Bad lines are skipped and counted, never fatal."""
    out = []
    try:
        f = open(path, encoding="utf-8", errors="replace")
    except (FileNotFoundError, NotADirectoryError):
        return out
    with f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except ValueError:
                BAD_LINES[path] = BAD_LINES.get(path, 0) + 1
                continue
            if isinstance(obj, dict):
                out.append((n, obj))
    return out


def write_lines(path, lines):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        for line in lines:
            f.write(line + "\n")


def write_jsonl(path, objs, mode="w"):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, mode, encoding="utf-8", newline="\n") as f:
        for o in objs:
            f.write(json.dumps(o, ensure_ascii=False) + "\n")


def stdin_lines():
    return [line.strip() for line in sys.stdin if line.strip()]


def now_iso():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


# ------------------------------------------------------------------------ scope

def norm_host(s):
    """Hostname from a host, host:port or URL; lowercase, no trailing dot."""
    s = (s or "").strip().lower()
    if not s:
        return ""
    if "://" in s:
        try:
            s = urllib.parse.urlsplit(s).hostname or ""
        except ValueError:
            return ""
    else:
        s = s.split("/")[0].split("?")[0]
        if s.count(":") == 1:  # host:port (leave bare IPv6 alone)
            s = s.split(":")[0]
    return s.strip(".")


def norm_pattern(token):
    token = token.strip().lower()
    wildcard = token.startswith("*.")
    host = norm_host(token[2:] if wildcard else token)
    return ("*." + host) if wildcard and host else host


def as_ip(s):
    try:
        return ipaddress.ip_address(s.strip("[]"))
    except ValueError:
        return None


def as_network(s):
    """CIDR or bare IP -> ip_network, else None."""
    s = s.strip()
    if not re.match(r"^[0-9a-fA-F:.]+(/\d{1,3})?$", s) or not any(c in s for c in ".:"):
        return None
    try:
        return ipaddress.ip_network(s, strict=False)
    except ValueError:
        return None


class Scope:
    """scope.txt: one pattern per line. `*.x.com` = subdomains of x.com, `x.com` = exact,
    `!pattern` or `-pattern` = exclusion, `#` = comment. Text after the first token is
    ignored, so pasted platform scope like `*.x.com (main site)` works.
    IPs and CIDRs (`203.0.113.0/24`, `!203.0.113.7`) scope IP addresses."""

    def __init__(self, includes, excludes, inc_nets=(), exc_nets=()):
        self.includes = [p for p in includes if p]
        self.excludes = [p for p in excludes if p]
        self.inc_nets, self.exc_nets = list(inc_nets), list(exc_nets)

    @classmethod
    def load(cls, w):
        inc, exc, inc_nets, exc_nets = [], [], [], []
        for line in read_lines(os.path.join(w, "scope.txt")):
            if line.startswith("#"):
                continue
            token = line.split()[0]
            neg = token[0] in "!-"
            token = token[1:] if neg else token
            net = as_network(token)
            if net:
                (exc_nets if neg else inc_nets).append(net)
            else:
                (exc if neg else inc).append(norm_pattern(token))
        return cls(inc, exc, inc_nets, exc_nets)

    @staticmethod
    def _match(pat, host):
        if pat.startswith("*."):
            return host.endswith(pat[1:])
        return host == pat

    def __contains__(self, value):
        host = norm_host(value)
        if not host:
            return False
        ip = as_ip(host)
        if ip:
            return any(ip in n for n in self.inc_nets) and not any(ip in n for n in self.exc_nets)
        return any(self._match(p, host) for p in self.includes) and not any(
            self._match(p, host) for p in self.excludes)

    def roots(self):
        return sorted({p[2:] if p.startswith("*.") else p for p in self.includes})

    def is_own(self, host):
        """True if host is the target's own name space (used to spot third-party CNAMEs)."""
        host = norm_host(host)
        return any(host == r or host.endswith("." + r) for r in self.roots())


def cmd_scope(w, a):
    scope = Scope.load(w)
    for line in stdin_lines():
        if line in scope:
            print(line)


def cmd_crtsh(w, a):
    try:
        with open(raw(w, a.file), encoding="utf-8", errors="replace") as f:
            data = json.load(f)
    except (FileNotFoundError, ValueError):
        return
    names = set()
    for row in data if isinstance(data, list) else []:
        for n in str(row.get("name_value", "")).split("\n"):
            n = norm_host(n.replace("*.", ""))
            if n:
                names.add(n)
    for n in sorted(names):
        print(n)


# -------------------------------------------------------------------------- dns

def socket_resolve(name):
    try:
        return {ai[4][0] for ai in socket.getaddrinfo(name, None) if ai[0] in (socket.AF_INET, socket.AF_INET6)}
    except (OSError, UnicodeError):
        return set()


def wildcard_only(ips, wild_ips):
    """True if the answer is explained by the wildcard. Compared per address family,
    because a probe may see only IPv4 while dnsx returned A and AAAA."""
    for fam in (lambda i: ":" not in i, lambda i: ":" in i):
        mine, wild = {i for i in ips if fam(i)}, {i for i in wild_ips if fam(i)}
        if mine and wild:
            return mine <= wild
    return False


RESOLVER = socket_resolve  # replaced in tests
NXDOMAIN_ERRNOS = {getattr(socket, "EAI_NONAME", -2), 11001}  # 11001 = WSAHOST_NOT_FOUND


def cmd_resolve(w, a):
    """Fallback resolver (no dnsx): stdin names -> dnsx-like JSONL on stdout."""
    def one(name):
        try:
            canon, _aliases, ips = socket.gethostbyname_ex(name)
        except socket.gaierror as e:
            code = "NXDOMAIN" if e.errno in NXDOMAIN_ERRNOS else "SERVFAIL"
            return {"host": name, "status_code": code}
        except (OSError, UnicodeError):
            return {"host": name, "status_code": "SERVFAIL"}
        rec = {"host": name, "a": ips, "status_code": "NOERROR"}
        if canon and canon.lower() != name:
            rec["cname"] = [canon.lower()]
        return rec

    names = sorted({norm_host(x) for x in stdin_lines()} - {""})
    with ThreadPoolExecutor(max(1, a.threads)) as ex:
        for rec in ex.map(one, names):
            print(json.dumps(rec))


def resolved_hosts(path):
    return {norm_host(r.get("host")) for _, r in read_jsonl(path) if rec_ips(r) or r.get("cname")}


def cmd_dnsleft(w, a):
    """stdin names minus those already answered in raw/<main>."""
    done = resolved_hosts(raw(w, a.main))
    for n in sorted({norm_host(x) for x in stdin_lines()} - done - {""}):
        print(n)


def cmd_cnametargets(w, a):
    for _, r in read_jsonl(raw(w, a.cname)):
        if r.get("cname"):
            print(norm_host(r["cname"][-1]))


def cmd_dnsmerge(w, a):
    """dnsx drops NXDOMAIN answers when record types are requested, so dangling CNAMEs are
    rebuilt from: CNAME query on unresolved names + `-rcode nxdomain` lookup of the targets."""
    nx = {norm_host(r.get("host")) for _, r in read_jsonl(raw(w, a.nx))
          if str(r.get("status_code", "")).upper() == "NXDOMAIN"}
    out = [r for _, r in read_jsonl(raw(w, a.main))]
    have = {norm_host(r.get("host")) for r in out if rec_ips(r) or r.get("cname")}
    for _, r in read_jsonl(raw(w, a.cname)):
        host, c = norm_host(r.get("host")), r.get("cname") or []
        if host and c and host not in have and norm_host(c[-1]) in nx:
            out.append({"host": host, "cname": [norm_host(x) for x in c], "status_code": "NXDOMAIN"})
    write_jsonl(raw(w, a.output), out)


def rand_label():
    return "wc-" + "".join(random.choices(string.ascii_lowercase + string.digits, k=14))


def detect_wildcards(parents, threads=20):
    """parent zone -> set of IPs that random labels under it resolve to."""
    def probe(parent):
        ips = set()
        for _ in range(2):
            ips |= RESOLVER(rand_label() + "." + parent)
        return parent, ips

    with ThreadPoolExecutor(max(1, threads)) as ex:
        return {p: ips for p, ips in ex.map(probe, parents) if ips}


def rec_ips(r):
    return set(r.get("a") or []) | set(r.get("aaaa") or [])


def cmd_wildcard(w, a):
    """raw/<in> -> raw/<out> without wildcard-only answers; raw/wildcards.txt lists zones."""
    scope = Scope.load(w)
    recs = [r for _, r in read_jsonl(raw(w, a.input)) if norm_host(r.get("host")) in scope]
    parents = sorted({norm_host(r["host"]).split(".", 1)[1] for r in recs
                      if "." in norm_host(r["host"]) and rec_ips(r)
                      and scope.is_own(norm_host(r["host"]).split(".", 1)[1])})
    wild = detect_wildcards(parents[:a.max_parents], a.threads)
    keep, dropped = [], 0
    for r in recs:
        host = norm_host(r["host"])
        parent = host.split(".", 1)[1] if "." in host else ""
        ips = rec_ips(r)
        # shortcut: load-balanced wildcards whose IP pool exceeds 2 probes can slip through
        if ips and parent in wild and wildcard_only(ips, wild[parent]):
            dropped += 1
            continue
        keep.append(r)
    write_jsonl(raw(w, a.output), keep)
    zones = {line.split(" ", 1)[0]: line for line in read_lines(raw(w, "wildcards.txt"))}  # merge across passes
    zones.update({p: "%s %s" % (p, ",".join(sorted(ips))) for p, ips in wild.items()})
    write_lines(raw(w, "wildcards.txt"), [zones[k] for k in sorted(zones)])
    print("wildcard zones: %d, dropped %d of %d records" % (len(wild), dropped, len(recs)), file=sys.stderr)


def load_dns(w):
    out = {}
    for fname in ("dns_clean.jsonl", "perm_dns_clean.jsonl", "feedback_dns_clean.jsonl"):
        for n, r in read_jsonl(raw(w, fname)):
            host = norm_host(r.get("host"))
            if host and host not in out:
                r["_ev"] = "raw/%s#L%d" % (fname, n)
                out[host] = r
    return out


def resolves(r):
    return str(r.get("status_code", "NOERROR")).upper() == "NOERROR" and bool(rec_ips(r) or r.get("cname"))


def cmd_hosts(w, a):
    scope = Scope.load(w)
    for host, r in sorted(load_dns(w).items()):
        if resolves(r) and host in scope:
            print(host)


def last_cname(r):
    c = r.get("cname") or []
    return norm_host(c[-1]) if c else ""


def cmd_takeover_targets(w, a):
    """Hosts whose CNAME leaves the target's name space (input for nuclei takeover templates)."""
    scope = Scope.load(w)
    for host, r in sorted(load_dns(w).items()):
        c = last_cname(r)
        if c and not scope.is_own(c) and host in scope:
            print(host)


# ------------------------------------------------------------------------- http

def load_http(w):
    out, seen = [], set()
    for fname in ("http.jsonl", "ports_http.jsonl", "feedback_http.jsonl"):
        for n, r in read_jsonl(raw(w, fname)):
            url = r.get("url")
            if not url or url in seen:
                continue
            seen.add(url)
            r["_ev"] = "raw/%s#L%d" % (fname, n)
            r["_host"] = norm_host(url)
            out.append(r)
    return out


def title_norm(t):
    return re.sub(r"\d+", "0", (t or "").strip().lower())[:120]


def cluster_key(r):
    status = int(r.get("status_code") or 0)
    loc = ""
    if 300 <= status < 400 and r.get("location"):
        try:
            u = urllib.parse.urlsplit(urllib.parse.urljoin(r["url"], r["location"]))
            loc = ("self" if norm_host(u.netloc) == r["_host"] else norm_host(u.netloc)) + u.path
        except ValueError:
            loc = "?"
    try:
        size = int(r.get("content_length") or 0)
    except (TypeError, ValueError):
        size = 0
    # shortcut: length bucketed by powers of two; near-identical pages across a boundary split
    return (status, title_norm(r.get("title")), str(r.get("favicon") or ""),
            str(r.get("webserver") or "").lower(), size.bit_length(), loc)


def clusters(recs):
    groups = {}
    for r in recs:
        groups.setdefault(cluster_key(r), []).append(r)
    ordered = sorted(groups.values(), key=lambda g: (-len(g), g[0]["url"]))
    for i, g in enumerate(ordered, 1):
        for r in g:
            r["_cluster"], r["_csize"] = i, len(g)
    return ordered


def cmd_reps(w, a):
    scope = Scope.load(w)
    recs = [r for r in load_http(w) if r["_host"] in scope]
    reps = [min(g, key=lambda r: (len(r["url"]), r["url"]))["url"] for g in clusters(recs)]
    write_lines(raw(w, "reps.txt"), reps)
    for u in reps:
        print(u)


def cmd_noncdn(w, a):
    """Resolved in-scope hosts not flagged as CDN by httpx (input for extra-port probing)."""
    scope = Scope.load(w)
    cdn = {r["_host"] for r in load_http(w) if r.get("cdn") is True or r.get("cdn_name")}
    for host, r in sorted(load_dns(w).items()):
        if resolves(r) and host in scope and host not in cdn:
            print(host)


# ------------------------------------------------------------------------- urls

STATIC_EXT = {"css", "png", "jpg", "jpeg", "gif", "svg", "ico", "woff", "woff2", "ttf", "eot", "otf",
              "mp4", "mp3", "webm", "webp", "avif", "bmp", "tif", "tiff", "map", "flv", "wav", "m4a"}
JS_EXT = {"js", "mjs"}
SENSITIVE_EXT = {"bak", "old", "orig", "backup", "sql", "zip", "tar", "gz", "tgz", "7z", "rar", "env",
                 "log", "conf", "config", "ini", "yml", "yaml", "swp", "key", "pem", "p12", "pfx",
                 "db", "sqlite", "sqlite3", "dump", "jks", "kdbx", "ovpn", "rdp", "htpasswd"}
SENSITIVE_PATH = re.compile(r"/\.(git|svn|hg|env|aws|ssh|docker|DS_Store)(/|$)|/web\.config$|/\.htpasswd$|"
                            r"/(backup|backups|dump|phpinfo\.php)(/|$)", re.I)
API_PATH = re.compile(r"/api(/|$)|/v\d+(/|$)|/graphql|/rest/|/rpc(/|$)|/jsonrpc|\.asmx|/wsdl", re.I)
DOCS_PATH = re.compile(r"swagger|openapi|api-docs|redoc|graphiql|/graphql/?$|/docs/?$", re.I)
REDIRECT_PARAMS = {"url", "uri", "redirect", "redirect_uri", "redirect_url", "redirecturl", "return",
                   "returnto", "return_to", "returnurl", "return_url", "next", "dest", "destination",
                   "continue", "callback", "goto", "target", "to", "out", "r", "u", "link", "forward",
                   "redir", "view", "ref"}
CAT_PRIORITY = ["sensitive", "docs", "api", "redirect", "params"]


def ext_of(path):
    last = path.rsplit("/", 1)[-1]
    return last.rsplit(".", 1)[-1].lower() if "." in last else ""


def norm_url(url):
    """-> (key, url, host, path, param_names) or None for junk/static."""
    try:
        u = urllib.parse.urlsplit(url.strip())
    except ValueError:
        return None
    if u.scheme not in ("http", "https") or not u.hostname:
        return None
    path = u.path or "/"
    if ext_of(path) in STATIC_EXT:
        return None
    params = sorted({k.lower() for k, _ in urllib.parse.parse_qsl(u.query, keep_blank_values=True)})
    shape = re.sub(r"/\d+(?=/|$)", "/{n}", path)  # /user/123 == /user/456
    shape = re.sub(r"/[0-9a-f]{8}-[0-9a-f-]{27,}(?=/|$)", "/{uuid}", shape, flags=re.I)
    key = "%s://%s%s?%s" % (u.scheme, u.netloc.lower(), shape, "&".join(params))
    return key, url.strip(), norm_host(u.netloc), path, params


def url_categories(path, params):
    cats = []
    if ext_of(path) in SENSITIVE_EXT or SENSITIVE_PATH.search(path):
        cats.append("sensitive")
    if DOCS_PATH.search(path):
        cats.append("docs")
    if API_PATH.search(path):
        cats.append("api")
    if REDIRECT_PARAMS & set(params):
        cats.append("redirect")
    if params:
        cats.append("params")
    return cats


def katana_endpoints(w):
    """(endpoint, source_page) pairs from katana JSONL."""
    out = []
    for _, r in read_jsonl(raw(w, "katana.jsonl")):
        req = r.get("request") or {}
        ep = req.get("endpoint") or r.get("endpoint") or r.get("url")
        if ep:
            out.append((ep, req.get("source") or ""))
    return out


def cmd_urls(w, a):
    """Normalise passive + crawled URLs -> raw/urls_norm.jsonl; print the interesting subset."""
    scope = Scope.load(w)
    sources = [(u, "passive") for u in read_lines(raw(w, "urls_passive.txt"))]
    sources += [(ep, "crawl") for ep, _ in katana_endpoints(w)]
    seen = {}
    for url, src in sources:
        n = norm_url(url)
        if not n or n[2] not in scope or ext_of(n[3]) in JS_EXT:
            continue
        key, url, host, path, params = n
        if key in seen:
            seen[key]["sources"] = sorted(set(seen[key]["sources"]) | {src})
            continue
        seen[key] = {"url": url, "host": host, "path": path, "params": params,
                     "cats": url_categories(path, params), "sources": [src]}
    rows = list(seen.values())
    write_jsonl(raw(w, "urls_norm.jsonl"), rows)
    interesting = [r for r in rows if r["cats"]]
    interesting.sort(key=lambda r: min(CAT_PRIORITY.index(c) for c in r["cats"]))
    picked = [r["url"] for r in interesting[:a.cap]]
    write_lines(raw(w, "urls_interesting.txt"), picked)
    for u in picked:
        print(u)
    print("urls: %d raw -> %d unique, %d interesting, %d sent to liveness check"
          % (len(sources), len(rows), len(interesting), len(picked)), file=sys.stderr)


# --------------------------------------------------------------------------- js

LIB_JS = re.compile(r"(^|/)(jquery|bootstrap|react(-dom)?|angular|vue|lodash|underscore|moment|polyfills?|"
                    r"modernizr|gtag|analytics|gtm|recaptcha|hotjar|segment|intercom|sentry|swiper|"
                    r"popper|chart|d3|three|axios)[.\-][^/]*\.m?js$", re.I)
LIB_HOSTS = ("googletagmanager.com", "google-analytics.com", "gstatic.com", "googleapis.com",
             "cdnjs.cloudflare.com", "cdn.jsdelivr.net", "unpkg.com", "code.jquery.com", "hotjar.com",
             "facebook.net", "doubleclick.net", "segment.com", "intercomcdn.com", "sentry-cdn.com",
             "recaptcha.net", "cloudflareinsights.com", "newrelic.com", "nr-data.net")


def is_lib_js(url):
    host = norm_host(url)
    path = urllib.parse.urlsplit(url).path
    return bool(LIB_JS.search(path)) or any(host == h or host.endswith("." + h) for h in LIB_HOSTS)


def cmd_jsurls(w, a):
    """TSV <js_url>\\t<page_url>. The loading page must be in scope; the JS itself may sit
    on a CDN (a browser fetches it too). Common third-party libraries are skipped."""
    scope = Scope.load(w)
    pairs = []
    for ep, src in katana_endpoints(w):
        pairs.append((ep, src or ep))
    for u in read_lines(raw(w, "urls_passive.txt")):
        pairs.append((u, u))
    out, seen = [], set()
    for js, page in pairs:
        try:
            path = urllib.parse.urlsplit(js).path
        except ValueError:
            continue
        if ext_of(path) not in JS_EXT or page not in scope or is_lib_js(js) or js in seen:
            continue
        seen.add(js)
        out.append("%s\t%s" % (js, page))
    for line in out[:a.cap]:
        print(line)


class Limiter:
    def __init__(self, rate):
        self.interval = 1.0 / rate if rate and rate > 0 else 0.0
        self.lock = threading.Lock()
        self.next = 0.0

    def wait(self):
        with self.lock:
            now = time.monotonic()
            t = max(now, self.next)
            self.next = t + self.interval
        if t > now:
            time.sleep(t - now)


def parse_header(h):
    if h and ":" in h:
        k, v = h.split(":", 1)
        return k.strip(), v.strip()
    return None


def cmd_fetchjs(w, a):
    """stdin TSV from jsurls -> raw/js/files/<sha256>.js + raw/js/index.jsonl."""
    files_dir = raw(w, "js", "files")
    os.makedirs(files_dir, exist_ok=True)
    limiter = Limiter(a.rate)
    headers = {"User-Agent": a.ua or "Mozilla/5.0 (recon)"}
    for h in a.header or []:
        kv = parse_header(h)
        if kv:
            headers[kv[0]] = kv[1]

    def fetch(line):
        js, _, page = line.partition("\t")
        limiter.wait()
        try:
            req = urllib.request.Request(js, headers=headers)
            with urllib.request.urlopen(req, timeout=a.timeout) as resp:
                ctype = resp.headers.get("Content-Type", "")
                body = resp.read(a.max_bytes + 1)
                status = resp.status
        except (urllib.error.URLError, OSError, ValueError) as e:
            return {"url": js, "page": page, "error": str(e)[:200]}
        if len(body) > a.max_bytes:
            return {"url": js, "page": page, "error": "too large"}
        if "html" in ctype.lower():  # soft-404 page served for a missing .js
            return {"url": js, "page": page, "error": "html response"}
        sha = hashlib.sha256(body).hexdigest()
        path = os.path.join(files_dir, sha + ".js")
        if not os.path.exists(path):
            with open(path, "wb") as f:
                f.write(body)
        return {"url": js, "page": page, "sha256": sha, "file": sha + ".js", "bytes": len(body), "status": status}

    lines = stdin_lines()
    with ThreadPoolExecutor(max(1, a.threads)) as ex:
        rows = list(ex.map(fetch, lines))
    write_jsonl(raw(w, "js", "index.jsonl"), rows)
    ok = [r for r in rows if "sha256" in r]
    print("js: %d fetched, %d unique files, %d failed"
          % (len(ok), len({r["sha256"] for r in ok}), len(rows) - len(ok)), file=sys.stderr)


QUOTED_PATH = re.compile(r"""["'`]((?:https?://[^\s"'`<>]{4,300})|(?:/[A-Za-z0-9_\-./{}:$?=&%]{1,300}))["'`]""")
SECRET_PATTERNS = [
    ("AWSAccessKey", re.compile(r"\b(AKIA|ASIA)[0-9A-Z]{16}\b"), "high"),
    ("GoogleAPIKey", re.compile(r"\bAIza[0-9A-Za-z_\-]{35}\b"), "medium"),
    ("GitHubToken", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{36,}\b"), "high"),
    ("SlackToken", re.compile(r"\bxox[abprs]-[A-Za-z0-9-]{10,}\b"), "high"),
    ("StripeLiveKey", re.compile(r"\b[sr]k_live_[A-Za-z0-9]{20,}\b"), "high"),
    ("PrivateKey", re.compile(r"-----BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----"), "high"),
]


def cmd_jsfallback(w, a):
    """Regex extraction when jsluice is not installed; writes jsluice-compatible JSONL."""
    files_dir = raw(w, "js", "files")
    urls, secrets = [], []
    for name in sorted(os.listdir(files_dir)) if os.path.isdir(files_dir) else []:
        with open(os.path.join(files_dir, name), encoding="utf-8", errors="replace") as f:
            text = f.read()
        for m in sorted(set(QUOTED_PATH.findall(text))):
            if len(m) > 1 and re.search(r"[A-Za-z]", m) and "//" not in m[1:2] and ext_of(m.split("?")[0]) not in STATIC_EXT:
                urls.append({"url": m, "filename": name, "type": "regex"})
        for kind, rx, sev in SECRET_PATTERNS:
            for m in sorted(set(x.group(0) for x in rx.finditer(text))):
                secrets.append({"kind": kind, "data": {"match": m}, "filename": name, "severity": sev})
    write_jsonl(raw(w, "js_urls.jsonl"), urls)
    write_jsonl(raw(w, "js_secrets.jsonl"), secrets)


def js_pages(w):
    """js file name -> list of page URLs that loaded it."""
    pages = {}
    for _, r in read_jsonl(raw(w, "js", "index.jsonl")):
        if r.get("file"):
            pages.setdefault(r["file"], [])
            if r.get("page") and r["page"] not in pages[r["file"]]:
                pages[r["file"]].append(r["page"])
    return pages


def js_endpoints(w, scope):
    """host -> set(paths) from JS, attributed to the page that loaded the script (not the CDN)."""
    pages = js_pages(w)
    out = {}
    for _, r in read_jsonl(raw(w, "js_urls.jsonl")):
        u = str(r.get("url") or "")
        fname = os.path.basename(str(r.get("filename") or ""))
        if not u or " " in u:
            continue
        for page in pages.get(fname, [])[:3]:
            try:
                full = urllib.parse.urljoin(page, u) if not u.startswith(("http://", "https://")) else u
                sp = urllib.parse.urlsplit(full)
            except ValueError:
                continue
            host = norm_host(sp.netloc)
            if host in scope and ext_of(sp.path) not in STATIC_EXT and sp.path not in ("", "/"):
                out.setdefault(host, set()).add(sp.path)
    return out


def cmd_newsubs(w, a):
    """In-scope hostnames seen in URLs/JS but missing from raw/subs.txt (one feedback level)."""
    scope = Scope.load(w)
    known = set(read_lines(raw(w, "subs.txt")))
    found = {r.get("host") for _, r in read_jsonl(raw(w, "urls_norm.jsonl"))}
    found |= {norm_host(ep) for ep, _ in katana_endpoints(w)}
    found |= set(js_endpoints(w, scope))
    for host in sorted(h for h in found if h and h in scope and h not in known):
        print(host)


# ---------------------------------------------------------------------- scoring

ADMIN = re.compile(r"jenkins|grafana|kibana|prometheus|argo ?cd|gitlab|jira|confluence|phpmyadmin|adminer|"
                   r"sonarqube|rabbitmq|airflow|jupyter|kubernetes dashboard|portainer|traefik|consul|"
                   r"nexus repository|artifactory|webmin|cpanel|plesk|solr|elasticsearch|harbor|minio|"
                   r"zabbix|nagios|splunk|teamcity|rundeck|metabase|superset|redash|pgadmin|mongo-express|"
                   r"tomcat manager|weblogic|jboss|spring boot actuator|actuator", re.I)
NONPROD = re.compile(r"(^|[.-])(dev|develop|development|stg|stage|staging|uat|qa|test|testing|preprod|"
                     r"pre-prod|sandbox|internal|beta|demo|old|legacy)\d*([.-]|$)")
DIRLIST = re.compile(r"^index of /|directory listing", re.I)
DEFAULT_PAGE = re.compile(r"welcome to nginx|apache2 (ubuntu|debian) default page|iis windows server|"
                          r"test page for|^it works!?$|apache tomcat/\d|default web site page|welcome to centos", re.I)
PARKED = re.compile(r"domain (name )?(is )?for sale|buy this domain|parked (free|domain)|"
                    r"this domain (is|may be) for sale|hugedomains|sedoparking", re.I)
API_DOCS_TITLE = re.compile(r"swagger ui|redoc|graphiql|graphql playground|api documentation|api reference", re.I)

TAKEOVER_PROVIDERS = {
    "s3.amazonaws.com": "AWS S3", "s3-website": "AWS S3 website", "elasticbeanstalk.com": "AWS Elastic Beanstalk",
    "herokuapp.com": "Heroku", "herokudns.com": "Heroku", "github.io": "GitHub Pages",
    "azurewebsites.net": "Azure App Service", "cloudapp.net": "Azure Cloud Service",
    "cloudapp.azure.com": "Azure VM", "trafficmanager.net": "Azure Traffic Manager",
    "blob.core.windows.net": "Azure Blob", "azureedge.net": "Azure CDN", "azure-api.net": "Azure API Management",
    "azurefd.net": "Azure Front Door", "azurestaticapps.net": "Azure Static Web Apps",
    "myshopify.com": "Shopify", "surge.sh": "Surge", "bitbucket.io": "Bitbucket", "ghost.io": "Ghost",
    "pantheonsite.io": "Pantheon", "zendesk.com": "Zendesk", "readme.io": "ReadMe", "netlify.app": "Netlify",
    "netlify.com": "Netlify", "fastly.net": "Fastly", "wordpress.com": "WordPress.com",
    "helpscoutdocs.com": "HelpScout", "unbouncepages.com": "Unbounce", "cargocollective.com": "Cargo",
    "webflow.io": "Webflow", "ngrok.io": "ngrok", "statuspage.io": "Statuspage", "uservoice.com": "UserVoice",
    "strikinglydns.com": "Strikingly", "wpengine.com": "WP Engine", "fly.dev": "Fly.io",
    "agilecrm.com": "Agile CRM", "launchrock.com": "LaunchRock", "smartling.com": "Smartling",
}

HINTS = {
    "takeover": "Confirm with `dig CNAME <host>`; check the provider's claim rules (can-i-take-over-xyz). Claim only if the program allows a PoC.",
    "admin": "Check version against known CVEs and anonymous access (Jenkins: /script, /asynchPeople/; Grafana: /api/snapshots; Kibana: /app/kibana).",
    "docs": "Load the spec into Burp/Postman; test endpoints without auth and for IDOR. GraphQL: try introspection and batching.",
    "auth": "Auth wall on a unique host: look for alternate paths, methods, and an API behind it.",
    "secret": "Unverified. Confirm the key belongs to the target; validate only with a harmless read-only call if policy allows.",
    "sensitive": "Download and review for credentials or config.",
    "listing": "Browse the listing for backups and config files.",
    "default": "Forgotten host: run content discovery (ffuf) with a small wordlist.",
    "nonprod": "Compare with production: debug endpoints, verbose errors, weaker auth.",
    "jsendpoints": "Hidden endpoints from JS: test them for missing authorization.",
    "redirect": "Test redirect parameters for open redirect / SSRF.",
    "nuclei": "Scanner match: reproduce manually before reporting.",
    "params": "Hidden parameters: test for debug switches, mass assignment, IDOR and reflected input.",
}


def provider_of(cname):
    for suffix, name in TAKEOVER_PROVIDERS.items():
        if cname == suffix or cname.endswith("." + suffix) or (suffix.startswith("s3-") and suffix in cname):
            return name
    return ""


def redact(value):
    value = str(value)
    return value[:4] + "…(%d chars)" % len(value) if len(value) > 8 else "…"


def label_part(host, scope):
    """Host minus its scope root, for name-based rules (avoid matching the root itself)."""
    for r in sorted(scope.roots(), key=len, reverse=True):
        if host.endswith("." + r):
            return host[: -len(r) - 1]
    return ""


def load_findings(w):
    """nuclei JSONL (regular + takeover run) -> list of dicts."""
    out = []
    for fname, kind in (("nuclei.jsonl", "nuclei"), ("takeover_nuclei.jsonl", "takeover")):
        for n, r in read_jsonl(raw(w, fname)):
            info = r.get("info") or {}
            tags = info.get("tags") or []
            if isinstance(tags, str):
                tags = tags.split(",")
            is_takeover = kind == "takeover" or "takeover" in tags
            sev = str(info.get("severity") or "unknown").lower()
            if sev == "info" and not is_takeover:
                continue
            out.append({"kind": "takeover" if is_takeover else "nuclei",
                        "host": norm_host(r.get("host") or r.get("matched-at") or ""),
                        "template": r.get("template-id") or r.get("templateID") or "?",
                        "name": info.get("name") or "", "severity": sev,
                        "matched": r.get("matched-at") or "", "ev": "raw/%s#L%d" % (fname, n)})
    return out


def analyze(w, top=25, profile="", notify_min=40):
    """Build entities, score them, and return (entities, context) without writing anything."""
    scope = Scope.load(w)
    dns = {h: r for h, r in load_dns(w).items() if h in scope}
    http = [r for r in load_http(w) if r["_host"] in scope]
    clusters(http)

    entities = []
    by_host = {}
    for r in http:
        e = {"host": r["_host"], "url": r["url"], "status": int(r.get("status_code") or 0),
             "title": (r.get("title") or "").strip(), "tech": [str(t) for t in (r.get("tech") or [])],
             "server": r.get("webserver") or "", "cdn": r.get("cdn_name") or ("yes" if r.get("cdn") is True else ""),
             "ips": sorted(rec_ips(dns.get(r["_host"], {})) or set(r.get("a") or [])),
             "cname": last_cname(dns.get(r["_host"], {})) or norm_host((r.get("cname") or [""])[-1]),
             "favicon": str(r.get("favicon") or ""), "cluster": r["_cluster"], "csize": r["_csize"],
             "reasons": [], "hints": [], "ev": [r["_ev"]], "new": False}
        entities.append(e)
        by_host.setdefault(e["host"], []).append(e)

    def primary(host):
        """Entity that host-level signals attach to; creates a DNS-only entity if needed."""
        if host not in by_host:
            d = dns.get(host, {})
            e = {"host": host, "url": "", "status": 0, "title": "", "tech": [], "server": "", "cdn": "",
                 "ips": sorted(rec_ips(d)), "cname": last_cname(d), "favicon": "", "cluster": 0, "csize": 1,
                 "reasons": [], "hints": [], "ev": [d["_ev"]] if d.get("_ev") else [], "new": False}
            entities.append(e)
            by_host[host] = [e]
        return by_host[host][0]

    def add(e, weight, text, hint=None, ev=None):
        e["reasons"].append([weight, text])
        if hint and HINTS[hint] not in e["hints"]:
            e["hints"].append(HINTS[hint])
        if ev and ev not in e["ev"]:
            e["ev"].append(ev)

    # --- diff baseline
    base_dir = raw(w, "baseline") if os.path.isdir(raw(w, "baseline")) else os.path.join(w, "state")
    seen_hosts = set(read_lines(os.path.join(base_dir, "seen_hosts.txt")))
    seen_urls = set(read_lines(os.path.join(base_dir, "seen_urls.txt")))
    seen_findings = set(read_lines(os.path.join(base_dir, "seen_findings.txt")))
    first_run = not seen_hosts
    current_hosts = {h for h, r in dns.items() if resolves(r)} | {r["_host"] for r in http}
    new_hosts = set() if first_run else current_hosts - seen_hosts

    # --- per-service rules
    for e in entities:
        text = " ".join([e["title"]] + e["tech"] + [e["server"]])
        m = ADMIN.search(text)
        if m:
            add(e, 25, "%s exposed" % m.group(0).strip().title(), "admin")
        if e["status"] in (401, 403) and e["csize"] == 1:
            add(e, 15, "auth wall (%d) on a unique host" % e["status"], "auth")
        if API_DOCS_TITLE.search(e["title"]):
            add(e, 25, "API docs page (title: %s)" % e["title"][:60], "docs")
        if DIRLIST.search(e["title"]):
            add(e, 15, "directory listing", "listing")
        elif DEFAULT_PAGE.search(e["title"]):
            add(e, 15, "default install page (%s)" % e["title"][:40], "default")
        if NONPROD.search(label_part(e["host"], scope)) and e["csize"] == 1:
            add(e, 15, "non-prod environment name", "nonprod")
        if e["csize"] >= 20:
            add(e, -20, "1 of %d identical hosts" % e["csize"])
        if PARKED.search(e["title"]):
            add(e, -30, "parked / for-sale page")

    # --- DNS rules: dangling CNAMEs
    takeovers = []
    for host, r in dns.items():
        c = last_cname(r)
        if c and str(r.get("status_code", "")).upper() == "NXDOMAIN" and not scope.is_own(c):
            prov = provider_of(c)
            e = primary(host)
            if prov:
                add(e, 50, "dangling CNAME → %s (%s)" % (c, prov), "takeover", r.get("_ev"))
            else:
                add(e, 30, "dangling CNAME → %s (provider unknown)" % c, "takeover", r.get("_ev"))
            takeovers.append({"kind": "takeover", "host": host, "template": "dangling-cname", "name": prov or "unknown provider",
                              "severity": "candidate", "matched": c, "ev": r.get("_ev", "")})

    # --- scanner findings
    findings = load_findings(w)
    for f in findings:
        if f["host"] not in scope:
            continue
        e = primary(f["host"])
        if f["kind"] == "takeover":
            add(e, 50, "takeover fingerprint: %s" % f["template"], "takeover", f["ev"])
        else:
            add(e, 35 if f["severity"] in ("high", "critical") else 20,
                "nuclei %s: %s" % (f["severity"], f["template"]), "nuclei", f["ev"])
    findings = takeovers + [f for f in findings if f["host"] in scope]

    # --- URL rules
    live = {}
    for n, r in read_jsonl(raw(w, "urls_live.jsonl")):
        if r.get("url"):
            live[r["url"]] = (r, "raw/urls_live.jsonl#L%d" % n)
    urls = [r for _, r in read_jsonl(raw(w, "urls_norm.jsonl")) if r.get("host") in scope]
    known_paths, redirect_params, sensitive, docs = {}, {}, {}, {}
    for u in urls:
        known_paths.setdefault(u["host"], set()).add(u["path"])
        cats = u.get("cats") or []
        if "redirect" in cats:
            redirect_params.setdefault(u["host"], set()).update(REDIRECT_PARAMS & set(u.get("params") or []))
        lv = live.get(u["url"])
        if lv and int(lv[0].get("status_code") or 0) == 200:
            ctype = str(lv[0].get("content_type") or "").lower()
            if "sensitive" in cats and not ("html" in ctype and ext_of(u["path"]) not in ("html", "htm")):
                sensitive.setdefault(u["host"], []).append((u["path"], lv[1]))
            if "docs" in cats:
                docs.setdefault(u["host"], []).append((u["path"], lv[1]))
    for host, items in sensitive.items():
        add(primary(host), 25, "sensitive file reachable: %s" % ", ".join(p for p, _ in items[:3]), "sensitive", items[0][1])
        for p, ev in items:
            findings.append({"kind": "sensitive", "host": host, "template": "sensitive-file", "name": p,
                             "severity": "check", "matched": p, "ev": ev})
    for host, items in docs.items():
        add(primary(host), 25, "API docs at %s" % ", ".join(p for p, _ in items[:3]), "docs", items[0][1])
    for host, params in redirect_params.items():
        add(primary(host), 10, "redirect-like params: %s" % ", ".join(sorted(params)[:5]), "redirect")

    # --- JS rules
    endpoints = js_endpoints(w, scope)
    for host, paths in endpoints.items():
        hidden = paths - known_paths.get(host, set())
        if len(hidden) >= 1:
            add(primary(host), min(30, 10 * max(1, len(hidden) // 10)),
                "%d endpoints only seen in JS" % len(hidden), "jsendpoints")
    pages = js_pages(w)
    secrets = []
    for n, r in read_jsonl(raw(w, "js_secrets.jsonl")):
        fname = os.path.basename(str(r.get("filename") or ""))
        value = json.dumps(r.get("data"), sort_keys=True) if r.get("data") else ""
        for page in pages.get(fname, [])[:1]:
            host = norm_host(page)
            if host in scope:
                secrets.append({"kind": "secret", "host": host, "template": str(r.get("kind") or "secret"),
                                "name": redact(value), "severity": str(r.get("severity") or "unknown"),
                                "matched": fname, "ev": "raw/js_secrets.jsonl#L%d" % n})
    for host in sorted({s["host"] for s in secrets}):
        kinds = sorted({s["template"] for s in secrets if s["host"] == host})
        add(primary(host), 20, "possible %s in JS (unverified)" % ", ".join(kinds), "secret")
    findings += secrets

    # --- opt-in stages: hidden parameters (Arjun), name-guessed buckets
    for host, by_url in load_params(w).items():
        if host in scope:
            names = sorted({p for ps in by_url.values() for p in ps})
            add(primary(host), 15, "hidden parameters: %s" % ", ".join(names[:6]), "params", "raw/arjun.json")
            for url, ps in by_url.items():
                findings.append({"kind": "params", "host": host, "template": "arjun", "name": ", ".join(sorted(ps)),
                                 "severity": "check", "matched": url, "ev": "raw/arjun.json"})
    buckets = [r for _, r in read_jsonl(raw(w, "buckets.jsonl"))]
    for b in buckets:
        if b.get("state") == "public":
            findings.append({"kind": "bucket", "host": "", "template": "%s:%s" % (b["provider"], b["name"]),
                             "name": "public listing (ownership unverified)", "severity": "check",
                             "matched": b.get("url", ""), "ev": "raw/buckets.jsonl"})

    # --- new since last run (once per host, on its primary entity)
    for host in new_hosts:
        e = primary(host)
        e["new"] = True
        add(e, 30, "new since last run")

    for e in entities:
        e["score"] = max(0, min(100, sum(wt for wt, _ in e["reasons"])))

    # --- leads: best member of each cluster; DNS-only entities stand alone
    groups = {}
    for e in entities:
        groups.setdefault(e["cluster"] or ("dns", e["host"]), []).append(e)
    leads = []
    for g in groups.values():
        best = max(g, key=lambda e: (e["score"], -len(e["url"] or e["host"])))
        best["similar"] = [x["url"] or x["host"] for x in g if x is not best]
        leads.append(best)
    leads = sorted((e for e in leads if e["score"] > 0), key=lambda e: (-e["score"], e["url"] or e["host"]))

    current_urls = {u["url"] for u in urls if u.get("cats")}
    finding_keys = {"%s|%s|%s" % (f["kind"], f["host"], f["template"]) for f in findings}
    ctx = {
        "domain": ", ".join(scope.roots()), "profile": profile, "time": now_iso(), "first_run": first_run,
        "leads": leads[:top], "all_leads": leads, "entities": entities, "findings": findings,
        "new_hosts": sorted(new_hosts),
        "new_urls": [] if first_run else sorted(current_urls - seen_urls),
        "new_findings": [] if first_run else [f for f in findings
                                              if "%s|%s|%s" % (f["kind"], f["host"], f["template"]) not in seen_findings],
        "current_hosts": current_hosts, "current_urls": current_urls, "finding_keys": finding_keys,
        "seen": (seen_hosts, seen_urls, seen_findings),
        "counts": {"resolved": len([1 for r in dns.values() if resolves(r)]), "services": len(http),
                   "clusters": len({e["cluster"] for e in entities if e["cluster"]}),
                   "urls": len(urls), "interesting_urls": len(current_urls), "findings": len(findings),
                   "js_files": len(pages), "new_hosts": len(new_hosts)},
        "wildcards": read_lines(raw(w, "wildcards.txt")),
        "skipped": read_lines(raw(w, "skipped.txt")),
        "bad_lines": {os.path.relpath(k, w).replace("\\", "/"): v for k, v in BAD_LINES.items()},
        "notify_min": notify_min,
        "buckets": buckets,
        "asn_candidates": read_lines(raw(w, "asn_candidates.txt")),
        "url_rows": [{"url": u["url"], "host": u["host"], "cats": u["cats"],
                      "status": int(live[u["url"]][0].get("status_code") or 0) if u["url"] in live else None}
                     for u in sorted(urls, key=lambda u: (u["url"] not in live, u["url"])) if u.get("cats")],
        "tools": read_lines(raw(w, "tools.txt")),
        "stages": load_stages(w),
    }
    return entities, ctx


# ---------------------------------------------------------------------- outputs

def md_escape(s):
    return re.sub(r"([\\`*_\[\]<>|])", r"\\\1", str(s))


def render_triage(ctx):
    c = ctx["counts"]
    out = ["# Triage — %s" % md_escape(ctx["domain"]), "",
           "Run %s · profile `%s` · %d resolved hosts · %d web services · %d clusters · %d findings · %d new hosts"
           % (ctx["time"], ctx["profile"] or "-", c["resolved"], c["services"], c["clusters"], c["findings"], c["new_hosts"]), ""]
    if ctx["first_run"]:
        out += ["> First run: baseline recorded. \"New\" flags and notifications start with the next run.", ""]
    if not ctx["leads"]:
        out += ["No leads scored above 0. See `hosts.csv` for everything collected.", ""]
    for i, e in enumerate(ctx["leads"], 1):
        target = e["url"] or e["host"]
        out.append("## %d. %s   score %d%s" % (i, md_escape(target), e["score"], "   🆕 new" if e["new"] else ""))
        for wt, text in sorted(e["reasons"], key=lambda x: -x[0]):
            out.append("- %+d %s" % (wt, md_escape(text)))
        facts = []
        if e["status"]:
            facts.append("%d" % e["status"])
        if e["title"]:
            facts.append('title "%s"' % md_escape(e["title"][:80]))
        if e["tech"]:
            facts.append("tech: %s" % md_escape(", ".join(e["tech"][:6])))
        if e["cdn"]:
            facts.append("CDN: %s" % md_escape(e["cdn"]))
        if e["cname"]:
            facts.append("CNAME %s" % md_escape(e["cname"]))
        if e["favicon"]:  # mmh3 hash from httpx: pivot to sibling/origin hosts
            facts.append("favicon %s (Shodan `http.favicon.hash:%s` · FOFA `icon_hash=\"%s\"`)"
                         % (md_escape(e["favicon"]), e["favicon"], e["favicon"]))
        if facts:
            out.append("- " + " · ".join(facts))
        if e.get("similar"):
            out.append("- Similar (%d): %s%s" % (len(e["similar"]), md_escape(", ".join(e["similar"][:3])),
                                                 " …" if len(e["similar"]) > 3 else ""))
        for h in e["hints"]:
            out.append("- Next: %s" % h)
        if e["ev"]:
            out.append("- Evidence: %s" % ", ".join("`%s`" % x for x in e["ev"][:3]))
        if e.get("screenshot"):
            out.append("- Screenshot: `%s`" % e["screenshot"])
        out.append("")
    secrets = [f for f in ctx["findings"] if f["kind"] == "secret"]
    if secrets:
        out += ["## Possible secrets in JavaScript (unverified, values redacted)", ""]
        out += ["- %s on %s: %s (`%s`)" % (md_escape(s["template"]), md_escape(s["host"]), md_escape(s["name"]), s["ev"])
                for s in secrets[:30]]
        out.append("")
    if ctx["buckets"]:
        out += ["## Cloud buckets (name-guessed — ownership unverified, confirm before testing)", ""]
        out += ["- %s `%s` — %s (%s)" % (b["state"], b["name"], b["provider"], md_escape(b["url"]))
                for b in sorted(ctx["buckets"], key=lambda b: b["state"] != "public")[:40]] + [""]
    if ctx["asn_candidates"]:
        out += ["## ASN ranges outside scope (not scanned)", "",
                "Add a range to scope.txt only if the program lists it.", ""]
        out += ["- `%s`" % x for x in ctx["asn_candidates"][:40]] + [""]
    if ctx["wildcards"]:
        out += ["## Wildcard DNS zones (answers filtered)", ""] + ["- `%s`" % x for x in ctx["wildcards"][:20]] + [""]
    notes = ["- Stage skipped: %s" % md_escape(s) for s in ctx["skipped"]]
    notes += ["- %d unparseable lines in `%s` (skipped)" % (v, k) for k, v in sorted(ctx["bad_lines"].items())]
    if notes:
        out += ["## Data quality", ""] + notes + [""]
    out += ["---", "All hosts: `hosts.csv` · interesting URLs: `urls-interesting.txt` · changes: `new.md` · browsable: `report.html`", ""]
    return "\n".join(out)


def render_new(ctx):
    out = ["# Changes since last run — %s" % md_escape(ctx["domain"]), "", "Run %s" % ctx["time"], ""]
    if ctx["first_run"]:
        return "\n".join(out + ["First run: baseline recorded (%d hosts). Changes are reported from the next run." % len(ctx["current_hosts"]), ""])
    scores = {}
    for e in ctx["entities"]:
        scores[e["host"]] = max(scores.get(e["host"], 0), e["score"])
    if not (ctx["new_hosts"] or ctx["new_urls"] or ctx["new_findings"]):
        out.append("No changes.")
    if ctx["new_hosts"]:
        out += ["## New hosts (%d)" % len(ctx["new_hosts"]), ""]
        out += ["- %s (score %d)" % (md_escape(h), scores.get(h, 0))
                for h in sorted(ctx["new_hosts"], key=lambda h: -scores.get(h, 0))] + [""]
    if ctx["new_findings"]:
        out += ["## New findings (%d)" % len(ctx["new_findings"]), ""]
        out += ["- [%s] %s %s — %s" % (f["kind"], md_escape(f["host"]), md_escape(f["template"]), md_escape(f["name"]))
                for f in ctx["new_findings"]] + [""]
    if ctx["new_urls"]:
        out += ["## New interesting URLs (%d)" % len(ctx["new_urls"]), ""]
        out += ["- %s" % md_escape(u) for u in ctx["new_urls"][:200]] + [""]
    return "\n".join(out) + "\n"


def notify_text(ctx):
    """Only new, high-signal items; empty on the first run."""
    if ctx["first_run"]:
        return ""
    lines = []
    for e in ctx["all_leads"]:
        if e["new"] and e["score"] >= ctx["notify_min"]:
            lines.append("[%d] %s — %s" % (e["score"], e["url"] or e["host"], "; ".join(t for _, t in e["reasons"][:3])))
    for f in ctx["new_findings"]:
        if f["kind"] in ("takeover", "nuclei", "secret", "sensitive", "bucket", "params"):
            lines.append("[%s] %s %s %s" % (f["kind"], f["host"], f["template"], f["name"]))
    if not lines:
        return ""
    return "recon %s: %d new high-signal item(s)\n" % (ctx["domain"], len(lines)) + "\n".join(lines[:20])


def write_hosts_csv(path, entities):
    cols = ["host", "url", "status", "title", "tech", "server", "cdn", "ips", "cname", "cluster", "cluster_size",
            "score", "new", "reasons", "evidence"]
    with open(path, "w", encoding="utf-8", newline="") as f:
        wr = csv.writer(f)
        wr.writerow(cols)
        for e in sorted(entities, key=lambda e: (-e["score"], e["host"], e["url"])):
            row = [e["host"], e["url"], e["status"] or "", e["title"], "; ".join(e["tech"]), e["server"], e["cdn"],
                   " ".join(e["ips"]), e["cname"], e["cluster"] or "", e["csize"], e["score"], "yes" if e["new"] else "",
                   "; ".join("%+d %s" % (wt, t) for wt, t in e["reasons"]), " ".join(e["ev"])]
            # neutralise spreadsheet formula injection from attacker-controlled titles
            wr.writerow(["'" + v if isinstance(v, str) and v[:1] in "=+-@\t\r" else v for v in row])


REPORT_TEMPLATE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "report.html")
REPORT_URL_CAP = 10000  # beyond this the report points to urls-interesting.txt


def load_stages(w):
    """Last record per stage from raw/stages.jsonl (recon.sh appends one per stage run), pipeline order kept."""
    last = {}
    for _, r in read_jsonl(raw(w, "stages.jsonl")):
        if r.get("stage"):
            last.pop(r["stage"], None)
            last[r["stage"]] = {"stage": str(r["stage"]), "status": str(r.get("status") or ""), "secs": int(r.get("secs") or 0)}
    return list(last.values())


def render_report(ctx):
    ents = sorted(ctx["entities"], key=lambda e: (-e["score"], e["url"] or e["host"]))
    index = {id(e): i for i, e in enumerate(ents)}
    pick = ("host", "url", "status", "title", "tech", "server", "cdn", "ips", "cname", "favicon", "cluster", "csize",
            "score", "new", "reasons", "hints", "ev", "similar", "screenshot")
    data = {"domain": ctx["domain"], "time": ctx["time"], "profile": ctx["profile"], "first_run": ctx["first_run"],
            "counts": ctx["counts"], "top": len(ctx["leads"]),
            "hosts": [{k: e.get(k) for k in pick if e.get(k) not in (None, "", [])} for e in ents],
            "leads": [index[id(e)] for e in ctx["all_leads"]],  # indices into hosts: no duplicated rows
            "findings": ctx["findings"],
            "urls": ctx["url_rows"][:REPORT_URL_CAP], "urls_total": len(ctx["url_rows"]),
            "changes": {"hosts": ctx["new_hosts"], "urls": ctx["new_urls"][:1000], "urls_total": len(ctx["new_urls"]),
                        "findings": ctx["new_findings"]},
            "notes": {"skipped": ctx["skipped"], "bad_lines": ctx["bad_lines"], "wildcards": ctx["wildcards"],
                      "asn": ctx["asn_candidates"], "buckets": ctx["buckets"]},
            "tools": ctx["tools"], "stages": ctx["stages"]}
    blob = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    # safe inside <script>: no tag can be closed or opened from the data
    blob = blob.replace("&", "\\u0026").replace("<", "\\u003c").replace(">", "\\u003e")
    with open(REPORT_TEMPLATE, encoding="utf-8") as f:
        return f.read().replace("__DATA__", blob, 1)


def attach_screenshots(w, entities):
    shots = raw(w, "screens")
    if not os.path.isdir(shots):
        return
    names = os.listdir(shots)
    for e in entities:
        if not e["url"]:
            continue
        key = re.sub(r"[^a-z0-9]", "", e["host"])
        for n in names:
            if key and key in re.sub(r"[^a-z0-9]", "", n.lower()):
                e["screenshot"] = "raw/screens/" + n
                break


def cmd_finalize(w, a):
    entities, ctx = analyze(w, a.top, a.profile, a.notify_min)
    attach_screenshots(w, entities)
    with open(os.path.join(w, "TRIAGE.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write(render_triage(ctx))
    with open(os.path.join(w, "new.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write(render_new(ctx))
    with open(os.path.join(w, "report.html"), "w", encoding="utf-8", newline="\n") as f:
        f.write(render_report(ctx))
    write_hosts_csv(os.path.join(w, "hosts.csv"), entities)
    live_first = sorted(ctx["current_urls"], key=lambda u: u not in set(read_lines(raw(w, "urls_interesting.txt"))))
    write_lines(os.path.join(w, "urls-interesting.txt"), live_first)

    msg = notify_text(ctx)
    write_lines(raw(w, "notify.txt"), msg.splitlines() if msg else [])
    with open(raw(w, "notify.json"), "w", encoding="utf-8") as f:
        json.dump({"content": msg[:1900], "text": msg}, f)

    # state is append-only: the union of everything ever seen
    state = os.path.join(w, "state")
    os.makedirs(state, exist_ok=True)
    seen_hosts, seen_urls, seen_findings = ctx["seen"]
    write_lines(os.path.join(state, "seen_hosts.txt"), sorted(seen_hosts | ctx["current_hosts"]))
    write_lines(os.path.join(state, "seen_urls.txt"), sorted(seen_urls | ctx["current_urls"]))
    write_lines(os.path.join(state, "seen_findings.txt"), sorted(seen_findings | ctx["finding_keys"]))
    write_jsonl(os.path.join(state, "runs.jsonl"),
                [{"time": ctx["time"], "profile": a.profile, "analyze_only": a.analyze_only, "first_run": ctx["first_run"],
                  "counts": ctx["counts"], "tools": read_lines(raw(w, "tools.txt"))}], mode="a")
    c = ctx["counts"]
    print("%d resolved · %d services · %d clusters · %d leads · %d findings · %d new hosts"
          % (c["resolved"], c["services"], c["clusters"], len(ctx["all_leads"]), c["findings"], c["new_hosts"]))


# ------------------------------------------------------------- opt-in: O1 asn

def cmd_asn(w, a):
    """raw/asn_cidrs.txt (asnmap) -> in-scope IPs to probe + out-of-scope ranges to verify.
    ASN ownership is not authorisation: only IPs inside scope CIDRs are ever used."""
    scope = Scope.load(w)
    ips, candidates = [], []
    for line in read_lines(raw(w, "asn_cidrs.txt")):
        net = as_network(line.split()[0])
        if not net:
            continue
        inside = [n for n in scope.inc_nets if net.version == n.version and net.subnet_of(n)]
        overlaps = [n for n in scope.inc_nets if net.version == n.version and net.overlaps(n)]
        if not overlaps:
            candidates.append(str(net))
            continue
        if not inside:
            candidates.append("%s (partly in scope)" % net)
        if net.version == 4 and len(ips) < a.cap:
            for ip in net.hosts() if net.num_addresses > 2 else net:
                if str(ip) in scope:
                    ips.append(str(ip))
                    if len(ips) >= a.cap:
                        break
    write_lines(raw(w, "asn_inscope_ips.txt"), sorted(set(ips), key=lambda s: ipaddress.ip_address(s)))
    write_lines(raw(w, "asn_candidates.txt"), candidates)
    print("asn: %d in-scope IPs, %d ranges outside scope (listed, not scanned)" % (len(set(ips)), len(candidates)),
          file=sys.stderr)


def cmd_ptrnames(w, a):
    """PTR names (dnsx -ptr JSON) that are in scope."""
    scope = Scope.load(w)
    names = {norm_host(p) for _, r in read_jsonl(raw(w, "asn_ptr.jsonl")) for p in (r.get("ptr") or [])}
    for n in sorted(x for x in names if x and x in scope):
        print(n)


# --------------------------------------------------------- opt-in: O4 buckets

BUCKET_WORDS = ["", "backup", "backups", "dev", "staging", "stage", "prod", "production", "test", "assets", "static",
                "media", "files", "uploads", "data", "logs", "public", "private", "internal", "www", "cdn", "images",
                "web", "app", "api", "docs", "archive", "db", "config", "releases"]


def bucket_names(scope, cap):
    bases = []
    for r in scope.roots():
        label = r.split(".")[0]
        for b in (label, r.replace(".", "-"), r.replace(".", "")):
            if b not in bases:
                bases.append(b)
    names = []
    for b in bases:
        for word in BUCKET_WORDS:
            for n in ([b] if not word else [b + "-" + word, word + "-" + b, b + word]):
                if 3 <= len(n) <= 63 and n not in names:
                    names.append(n)
    return names[:cap]


def bucket_state(provider, status, body):
    """-> 'public' (listable), 'exists' (private/redirect), or '' (no such bucket / unknown)."""
    listing = "<ListBucketResult" in body or '"kind": "storage#objects"' in body
    if status == 200 and listing:
        return "public"
    if status in (401, 403) or (provider == "s3" and status == 301):
        return "exists"
    return ""


def http_fetch(url, headers, timeout):
    req = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read(8192).decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read(8192).decode("utf-8", "replace")
    except (urllib.error.URLError, OSError, ValueError):
        return 0, ""


def cmd_buckets(w, a):
    """Name-guessed S3/GCS buckets. Requests go to the cloud providers, never to the target.
    A bucket name proves nothing about ownership: results are leads to verify, not findings."""
    scope = Scope.load(w)
    templates = {"s3": os.environ.get("BUCKET_URL_S3", "https://{}.s3.amazonaws.com/"),
                 "gcs": os.environ.get("BUCKET_URL_GCS", "https://storage.googleapis.com/{}/")}
    headers = {"User-Agent": a.ua or "Mozilla/5.0 (recon)"}
    limiter = Limiter(a.rate)
    jobs = [(p, n, t.format(n)) for n in bucket_names(scope, a.cap) for p, t in templates.items()]

    def check(job):
        provider, name, url = job
        limiter.wait()
        status, body = http_fetch(url, headers, a.timeout)
        return {"provider": provider, "name": name, "url": url, "status": status,
                "state": bucket_state(provider, status, body)}

    with ThreadPoolExecutor(max(1, a.threads)) as ex:
        rows = [r for r in ex.map(check, jobs) if r["state"]]
    write_jsonl(raw(w, "buckets.jsonl"), rows)
    print("buckets: %d names checked, %d exist (%d public)"
          % (len(jobs), len(rows), sum(r["state"] == "public" for r in rows)), file=sys.stderr)


# ---------------------------------------------------------- opt-in: O5 params

def cmd_paramtargets(w, a):
    """Top-scored live endpoints for parameter discovery (Arjun is noisy: keep the list short)."""
    _, ctx = analyze(w, a.cap)
    out = []
    for e in ctx["all_leads"]:
        if e["url"] and 200 <= e["status"] < 400 and e["url"] not in out:
            out.append(e["url"])
    for n, r in read_jsonl(raw(w, "urls_live.jsonl")):
        if int(r.get("status_code") or 0) == 200 and r.get("url") and API_PATH.search(urllib.parse.urlsplit(r["url"]).path):
            if r["url"] not in out:
                out.append(r["url"])
    for u in out[:a.cap]:
        print(u)


def load_params(w):
    """Arjun JSON {url: {params, method}} -> host -> {param, ...}."""
    try:
        with open(raw(w, "arjun.json"), encoding="utf-8", errors="replace") as f:
            data = json.load(f)
    except (FileNotFoundError, ValueError):
        return {}
    out = {}
    for url, info in (data.items() if isinstance(data, dict) else []):
        params = info.get("params") if isinstance(info, dict) else None
        if params:
            out.setdefault(norm_host(url), {}).setdefault(url, set()).update(str(p) for p in params)
    return out


# ------------------------------------------------------- opt-in: O6 llm summary

LLM_SYSTEM = ("You help an authorised bug bounty hunter plan manual testing. You get a recon triage file. "
              "Write a short Markdown brief: 1) the 3-5 leads most worth an hour of manual testing and why, "
              "2) attack ideas for each, grounded only in the evidence given, 3) anything that looks like a "
              "false positive. Do not invent hosts, versions or findings that are not in the input.")


def cmd_llmrequest(w, a):
    """Build the request body. Input is TRIAGE.md only (secrets are already redacted there)."""
    try:
        with open(os.path.join(w, "TRIAGE.md"), encoding="utf-8") as f:
            triage = f.read()
    except FileNotFoundError:
        sys.exit("TRIAGE.md missing: run the analyze stage first")
    if len(triage) > a.max_chars:
        sys.exit("TRIAGE.md is %d chars (> %d): lower --top instead of truncating" % (len(triage), a.max_chars))
    if a.provider == "anthropic":
        body = {"model": a.model or "claude-opus-5-5", "max_tokens": 16000, "system": LLM_SYSTEM,
                "output_config": {"effort": "low"}, "fallbacks": "default",
                "messages": [{"role": "user", "content": triage}]}
    else:
        body = {"model": a.model or "llama3.1", "system": LLM_SYSTEM, "prompt": triage, "stream": False}
    with open(raw(w, "llm_request.json"), "w", encoding="utf-8") as f:
        json.dump(body, f)


def cmd_llmparse(w, a):
    try:
        with open(raw(w, "llm_response.json"), encoding="utf-8", errors="replace") as f:
            resp = json.load(f)
    except (FileNotFoundError, ValueError):
        sys.exit("no valid LLM response (see raw/llm_response.json)")
    if a.provider == "anthropic":
        if resp.get("type") == "error":
            sys.exit("Anthropic API error: %s" % (resp.get("error") or {}).get("message", "?"))
        if resp.get("stop_reason") == "refusal":
            sys.exit("model declined the request (stop_reason=refusal)")
        text = "".join(b.get("text", "") for b in resp.get("content") or [] if b.get("type") == "text")
    else:
        if resp.get("error"):
            sys.exit("Ollama error: %s" % resp["error"])
        text = resp.get("response", "")
    if not text.strip():
        sys.exit("empty LLM response")
    with open(os.path.join(w, "SUMMARY.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write("# LLM summary (%s, %s)\n\n> Generated from TRIAGE.md. Verify every claim against the evidence.\n\n%s\n"
                % (a.provider, resp.get("model", "?"), text.strip()))


def cmd_baseline(w, a):
    """Snapshot state/ into raw/baseline/ at the start of a fresh run (keeps --analyze-only stable)."""
    dst = raw(w, "baseline")
    os.makedirs(dst, exist_ok=True)
    for name in ("seen_hosts.txt", "seen_urls.txt", "seen_findings.txt"):
        src = os.path.join(w, "state", name)
        if os.path.exists(src):
            shutil.copyfile(src, os.path.join(dst, name))


# ------------------------------------------------------------------------- main

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)

    def cmd(name, fn, **opts):
        sp = sub.add_parser(name)
        sp.add_argument("workspace")
        for flag, kw in opts.items():
            sp.add_argument("--" + flag.replace("_", "-"), **kw)
        sp.set_defaults(fn=fn)

    cmd("scope", cmd_scope)
    cmd("crtsh", cmd_crtsh, file=dict(default="crtsh.json"))
    cmd("resolve", cmd_resolve, threads=dict(type=int, default=50))
    cmd("wildcard", cmd_wildcard, input=dict(default="dns.jsonl"), output=dict(default="dns_clean.jsonl"),
        threads=dict(type=int, default=20), max_parents=dict(type=int, default=2000))
    cmd("dnsleft", cmd_dnsleft, main=dict(required=True))
    cmd("cnametargets", cmd_cnametargets, cname=dict(required=True))
    cmd("dnsmerge", cmd_dnsmerge, main=dict(required=True), cname=dict(required=True), nx=dict(required=True),
        output=dict(required=True))
    cmd("hosts", cmd_hosts)
    cmd("takeover-targets", cmd_takeover_targets)
    cmd("reps", cmd_reps)
    cmd("noncdn", cmd_noncdn)
    cmd("urls", cmd_urls, cap=dict(type=int, default=500))
    cmd("jsurls", cmd_jsurls, cap=dict(type=int, default=1000))
    cmd("fetchjs", cmd_fetchjs, rate=dict(type=float, default=10), threads=dict(type=int, default=10),
        header=dict(action="append"), ua=dict(default=""), timeout=dict(type=float, default=15),
        max_bytes=dict(type=int, default=5 * 1024 * 1024))
    cmd("jsfallback", cmd_jsfallback)
    cmd("newsubs", cmd_newsubs)
    cmd("baseline", cmd_baseline)
    cmd("asn", cmd_asn, cap=dict(type=int, default=65536))
    cmd("ptrnames", cmd_ptrnames)
    cmd("buckets", cmd_buckets, rate=dict(type=float, default=10), threads=dict(type=int, default=10),
        ua=dict(default=""), timeout=dict(type=float, default=10), cap=dict(type=int, default=150))
    cmd("paramtargets", cmd_paramtargets, cap=dict(type=int, default=20))
    cmd("llmrequest", cmd_llmrequest, provider=dict(default="ollama", choices=["ollama", "anthropic"]),
        model=dict(default=""), max_chars=dict(type=int, default=400000))
    cmd("llmparse", cmd_llmparse, provider=dict(default="ollama", choices=["ollama", "anthropic"]))
    cmd("finalize", cmd_finalize, top=dict(type=int, default=25), profile=dict(default=""),
        notify_min=dict(type=int, default=40), analyze_only=dict(action="store_true"))
    a = ap.parse_args(argv)
    if not os.path.isdir(a.workspace):
        ap.error("workspace not found: %s" % a.workspace)
    a.fn(a.workspace, a)


if __name__ == "__main__":
    try:
        # UTF-8 and bare LF: on Windows, text mode would emit cp1252 and CRLF into shell pipelines
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    except AttributeError:
        pass
    main()
