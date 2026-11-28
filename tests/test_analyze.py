"""Unit tests for lib/analyze.py (stdlib unittest). Run: python -m unittest discover -s tests"""
import contextlib
import http.server
import io
import json
import os
import shutil
import sys
import tempfile
import threading
import time
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "lib"))
import analyze as A  # noqa: E402


def jl(*objs):
    return "\n".join(json.dumps(o) for o in objs) + "\n"


class WS(unittest.TestCase):
    """Temporary workspace helper."""

    def setUp(self):
        self.w = tempfile.mkdtemp(prefix="recon-test-")
        os.makedirs(os.path.join(self.w, "raw"))
        self.put("scope.txt", "*.example.com\nexample.com\n!corp.example.com\n!*.internal.example.com\n")
        A.BAD_LINES.clear()

    def tearDown(self):
        shutil.rmtree(self.w, ignore_errors=True)
        A.RESOLVER = A.socket_resolve

    def put(self, rel, text):
        path = os.path.join(self.w, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)

    def read(self, rel):
        with open(os.path.join(self.w, rel), encoding="utf-8") as f:
            return f.read()

    def run_cmd(self, *argv, stdin=""):
        out = io.StringIO()
        old_in = sys.stdin
        sys.stdin = io.StringIO(stdin)
        try:
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
                A.main(list(argv[:1]) + [self.w] + list(argv[1:]))
        finally:
            sys.stdin = old_in
        return out.getvalue().splitlines()


class TestScope(WS):
    def test_matching(self):
        s = A.Scope.load(self.w)
        self.assertIn("example.com", s)
        self.assertIn("a.b.example.com", s)
        self.assertIn("https://API.example.com:8443/x?y=1", s)
        self.assertNotIn("corp.example.com", s)
        self.assertNotIn("x.internal.example.com", s)
        self.assertNotIn("example.com.evil.net", s)
        self.assertNotIn("notexample.com", s)
        self.assertNotIn("", s)

    def test_platform_paste_and_comments(self):
        self.put("scope.txt", "# comment\n*.Target.io (main site)\n-legacy.target.io\n")
        s = A.Scope.load(self.w)
        self.assertIn("www.target.io", s)
        self.assertNotIn("legacy.target.io", s)
        self.assertEqual(s.roots(), ["target.io"])

    def test_cmd_filters_stdin(self):
        out = self.run_cmd("scope", stdin="a.example.com\ncorp.example.com\nother.org\n")
        self.assertEqual(out, ["a.example.com"])

    def test_crtsh(self):
        self.put("raw/crtsh.json", json.dumps([{"name_value": "*.example.com\nA.example.com"}, {"name_value": "b.example.com."}]))
        self.assertEqual(self.run_cmd("crtsh"), ["a.example.com", "b.example.com", "example.com"])

    def test_crtsh_bad_json(self):
        self.put("raw/crtsh.json", "<html>rate limited</html>")
        self.assertEqual(self.run_cmd("crtsh"), [])


class TestWildcard(WS):
    def test_drops_wildcard_only_answers(self):
        self.put("raw/dns.jsonl", jl(
            {"host": "real.example.com", "a": ["1.1.1.1"], "status_code": "NOERROR"},
            {"host": "junk1.wild.example.com", "a": ["9.9.9.9"], "status_code": "NOERROR"},
            {"host": "app.wild.example.com", "a": ["5.5.5.5"], "status_code": "NOERROR"},
            {"host": "junk2.wild.example.com", "a": ["9.9.9.9"], "aaaa": ["::1"], "status_code": "NOERROR"},
            {"host": "corp.example.com", "a": ["2.2.2.2"], "status_code": "NOERROR"},
        ))
        A.RESOLVER = lambda name: {"9.9.9.9"} if name.endswith(".wild.example.com") else set()
        self.run_cmd("wildcard")
        hosts = [json.loads(x)["host"] for x in self.read("raw/dns_clean.jsonl").splitlines()]
        self.assertEqual(hosts, ["real.example.com", "app.wild.example.com"])  # corp is out of scope
        self.assertIn("wild.example.com 9.9.9.9", self.read("raw/wildcards.txt"))

    def test_resolve_fallback(self):
        out = [json.loads(x) for x in self.run_cmd("resolve", stdin="localhost\n")]
        self.assertEqual(out[0]["host"], "localhost")
        self.assertEqual(out[0]["status_code"], "NOERROR")
        self.assertIn("127.0.0.1", out[0]["a"])

    def test_dangling_cname_merge(self):
        self.put("raw/d.main.jsonl", jl({"host": "a.example.com", "a": ["1.1.1.1"], "status_code": "NOERROR"},
                                       {"host": "empty.example.com", "status_code": "NOERROR"}))
        left = self.run_cmd("dnsleft", "--main", "d.main.jsonl", stdin="a.example.com\nempty.example.com\ngone.example.com\nalive.example.com\n")
        self.assertEqual(left, ["alive.example.com", "empty.example.com", "gone.example.com"])
        self.put("raw/d.cname.jsonl", jl({"host": "gone.example.com", "cname": ["old.herokuapp.com"], "status_code": "NOERROR"},
                                        {"host": "alive.example.com", "cname": ["busy.herokuapp.com"], "status_code": "NOERROR"}))
        self.assertEqual(self.run_cmd("cnametargets", "--cname", "d.cname.jsonl"), ["old.herokuapp.com", "busy.herokuapp.com"])
        self.put("raw/d.nx.jsonl", jl({"host": "old.herokuapp.com", "status_code": "NXDOMAIN"}))
        self.run_cmd("dnsmerge", "--main", "d.main.jsonl", "--cname", "d.cname.jsonl", "--nx", "d.nx.jsonl", "--output", "dns.jsonl")
        recs = {json.loads(x)["host"]: json.loads(x) for x in self.read("raw/dns.jsonl").splitlines()}
        self.assertEqual(recs["gone.example.com"]["status_code"], "NXDOMAIN")
        self.assertNotIn("alive.example.com", recs)  # target exists (maybe transient failure): not dangling
        self.assertIn("a.example.com", recs)

    def test_hosts_and_takeover_targets(self):
        self.put("raw/dns_clean.jsonl", jl(
            {"host": "a.example.com", "a": ["1.1.1.1"], "status_code": "NOERROR"},
            {"host": "gone.example.com", "cname": ["x.herokuapp.com"], "status_code": "NXDOMAIN"},
            {"host": "cdn.example.com", "a": ["3.3.3.3"], "cname": ["d1.cloudfront.net"], "status_code": "NOERROR"},
            {"host": "own.example.com", "a": ["4.4.4.4"], "cname": ["lb.example.com"], "status_code": "NOERROR"},
        ))
        self.assertEqual(self.run_cmd("hosts"), ["a.example.com", "cdn.example.com", "own.example.com"])
        self.assertEqual(self.run_cmd("takeover-targets"), ["cdn.example.com", "gone.example.com"])


class TestUrls(WS):
    def test_normalise_and_categorise(self):
        self.put("raw/urls_passive.txt", "\n".join([
            "https://a.example.com/item?id=1", "https://a.example.com/item?id=2",
            "https://a.example.com/user/123/profile", "https://a.example.com/user/456/profile",
            "https://a.example.com/logo.png", "https://a.example.com/app.js",
            "https://a.example.com/backup.sql", "https://a.example.com/login?next=/home",
            "https://a.example.com/v2/swagger.json", "https://corp.example.com/secret.zip",
            "not a url",
        ]))
        printed = self.run_cmd("urls")
        rows = [json.loads(x) for x in self.read("raw/urls_norm.jsonl").splitlines()]
        paths = sorted(r["path"] for r in rows)
        self.assertEqual(paths, ["/backup.sql", "/item", "/login", "/user/123/profile", "/v2/swagger.json"])
        cats = {r["path"]: r["cats"] for r in rows}
        self.assertEqual(cats["/backup.sql"], ["sensitive"])
        self.assertIn("redirect", cats["/login"])
        self.assertIn("docs", cats["/v2/swagger.json"])
        self.assertIn("api", cats["/v2/swagger.json"])
        self.assertEqual(printed[0], "https://a.example.com/backup.sql")  # sensitive first
        self.assertNotIn("https://a.example.com/user/123/profile", printed)  # no category

    def test_jsurls_scope_and_libs(self):
        self.put("raw/katana.jsonl", jl(
            {"request": {"endpoint": "https://cdn.vendor.net/static/main.abc.js", "source": "https://app.example.com/"}},
            {"request": {"endpoint": "https://cdn.vendor.net/jquery-3.6.0.min.js", "source": "https://app.example.com/"}},
            {"request": {"endpoint": "https://www.googletagmanager.com/gtm.js?id=1", "source": "https://app.example.com/"}},
            {"request": {"endpoint": "https://x.other.org/a.js", "source": "https://x.other.org/"}},
        ))
        out = self.run_cmd("jsurls")
        self.assertEqual(out, ["https://cdn.vendor.net/static/main.abc.js\thttps://app.example.com/"])


class TestCluster(WS):
    def test_cluster_and_reps(self):
        rows = [{"url": "https://p%d.example.com" % i, "status_code": 200, "title": "Parked %d" % i,
                 "webserver": "nginx", "content_length": 1000 + i} for i in range(5)]
        rows.append({"url": "https://jenkins.example.com", "status_code": 200, "title": "Dashboard [Jenkins]", "content_length": 5000})
        self.put("raw/http.jsonl", jl(*rows))
        reps = self.run_cmd("reps")
        self.assertEqual(len(reps), 2)  # digits in titles normalised -> one parked cluster
        self.assertIn("https://jenkins.example.com", reps)


class TestFinalize(WS):
    def fixture(self):
        self.put("raw/dns_clean.jsonl", jl(
            {"host": "jenkins.staging.example.com", "a": ["10.0.0.1"], "status_code": "NOERROR"},
            {"host": "gone.example.com", "cname": ["oldapp.herokuapp.com"], "status_code": "NXDOMAIN"},
            {"host": "www.example.com", "a": ["10.0.0.2"], "status_code": "NOERROR"},
            {"host": "app.example.com", "a": ["10.0.0.3"], "status_code": "NOERROR"},
        ))
        http_rows = [
            {"url": "https://jenkins.staging.example.com", "status_code": 200, "title": "Dashboard [Jenkins]",
             "tech": ["Jenkins:2.346", "Java"], "webserver": "Jetty", "content_length": 9000},
            {"url": "https://www.example.com", "status_code": 200, "title": "Example", "content_length": 20000},
            {"url": "https://app.example.com", "status_code": 403, "title": "Forbidden", "content_length": 300},
        ]
        http_rows += [{"url": "https://park%d.example.com" % i, "status_code": 200, "title": "Domain is for sale",
                       "content_length": 800} for i in range(25)]
        self.put("raw/http.jsonl", jl(*http_rows) + "{broken json\n")
        self.put("raw/urls_norm.jsonl", jl(
            {"url": "https://www.example.com/db.sql", "host": "www.example.com", "path": "/db.sql", "params": [], "cats": ["sensitive"]},
            {"url": "https://www.example.com/fake.zip", "host": "www.example.com", "path": "/fake.zip", "params": [], "cats": ["sensitive"]},
            {"url": "https://www.example.com/go?next=x", "host": "www.example.com", "path": "/go", "params": ["next"], "cats": ["redirect", "params"]},
        ))
        self.put("raw/urls_live.jsonl", jl(
            {"url": "https://www.example.com/db.sql", "status_code": 200, "content_type": "application/octet-stream"},
            {"url": "https://www.example.com/fake.zip", "status_code": 200, "content_type": "text/html"},
        ))
        self.put("raw/js/index.jsonl", jl({"url": "https://cdn.vendor.net/main.js", "page": "https://app.example.com/", "file": "abc.js", "sha256": "abc"}))
        self.put("raw/js_urls.jsonl", jl({"url": "/api/v1/admin/users", "filename": "files/abc.js"},
                                         {"url": "/api/v1/export", "filename": "abc.js"}))
        self.put("raw/js_secrets.jsonl", jl({"kind": "AWSAccessKey", "data": {"key": "AKIAABCDEFGHIJKLMNOP"}, "filename": "abc.js", "severity": "high"}))

    def test_scoring_reasons_and_outputs(self):
        self.fixture()
        self.run_cmd("finalize", "--profile", "standard")
        triage = self.read("TRIAGE.md")
        # takeover candidate ranks first, Jenkins second
        first = triage.split("## 1.")[1].split("##")[0]
        self.assertIn("gone.example.com", first)
        self.assertIn("dangling CNAME → oldapp.herokuapp.com (Heroku)", first)
        self.assertIn("Jenkins exposed", triage)
        self.assertIn("non-prod environment name", triage)
        # JS endpoints attributed to the page host (app.example.com), not the CDN
        app = triage.split("https://app.example.com")[1].split("## ")[0]
        self.assertIn("2 endpoints only seen in JS", app)
        self.assertIn("possible AWSAccessKey in JS (unverified)", app)
        self.assertNotIn("cdn.vendor.net", triage.split("## Possible secrets")[0])
        # sensitive file confirmed, soft-404 html for .zip ignored
        self.assertIn("sensitive file reachable: /db.sql", triage)
        self.assertNotIn("fake.zip", triage)
        # 25 parked hosts collapse into one cluster with negative score -> not a lead
        self.assertNotIn("park", triage.split("## Possible secrets")[0])
        # secret values are redacted everywhere we render
        for f in ("TRIAGE.md", "report.html", "hosts.csv"):
            self.assertNotIn("AKIAABCDEFGHIJKLMNOP", self.read(f), f)
        # bad JSON line was counted, not fatal
        self.assertIn("1 unparseable lines in `raw/http.jsonl`", triage)
        self.assertIn("First run", self.read("new.md"))
        self.assertEqual(self.read("raw/notify.txt"), "")

    def test_diff_across_runs(self):
        self.fixture()
        self.run_cmd("finalize")
        # second run: one new host appears
        with open(os.path.join(self.w, "raw", "dns_clean.jsonl"), "a", encoding="utf-8") as f:
            f.write(json.dumps({"host": "grafana.example.com", "a": ["10.0.0.9"], "status_code": "NOERROR"}) + "\n")
        with open(os.path.join(self.w, "raw", "http.jsonl"), "a", encoding="utf-8") as f:
            f.write(json.dumps({"url": "https://grafana.example.com", "status_code": 200, "title": "Grafana", "content_length": 4000}) + "\n")
        self.run_cmd("baseline")
        self.run_cmd("finalize")
        new = self.read("new.md")
        self.assertIn("grafana.example.com (score 55)", new)
        self.assertNotIn("www.example.com", new)
        self.assertIn("grafana.example.com", self.read("raw/notify.txt"))
        # --analyze-only again: baseline snapshot keeps the same answer
        self.run_cmd("finalize", "--analyze-only")
        self.assertIn("grafana.example.com (score 55)", self.read("new.md"))
        runs = self.read("state/runs.jsonl").splitlines()
        self.assertEqual(len(runs), 3)
        self.assertTrue(json.loads(runs[-1])["analyze_only"])

    def test_report_escaping(self):
        evil = '</script><img src=x onerror=alert(1)>'
        self.put("raw/dns_clean.jsonl", jl({"host": "x.example.com", "a": ["1.1.1.1"], "status_code": "NOERROR"}))
        self.put("raw/http.jsonl", jl({"url": "https://x.example.com/?q=" + evil, "status_code": 200,
                                       "title": "=HYPERLINK(\"http://evil\") Jenkins " + evil}))
        self.run_cmd("finalize")
        report = self.read("report.html")
        self.assertNotIn("<img src=x", report)
        self.assertEqual(report.count("</script>"), 3)  # only our own three script tags
        self.assertNotRegex(self.read("TRIAGE.md"), r"(?<!\\)<img")  # backslash-escaped = literal text
        self.assertIn("'=HYPERLINK", self.read("hosts.csv"))


    def test_report_data_contract(self):
        self.fixture()
        self.put("raw/stages.jsonl", jl({"stage": "probe", "status": "failed", "secs": 3}, {"stage": "probe", "status": "ok", "secs": 9}))
        self.run_cmd("finalize")
        html = self.read("report.html")
        blob = html.split('<script type="application/json" id="data">')[1].split("</script>")[0]
        d = json.loads(blob)
        self.assertEqual(d["stages"], [{"stage": "probe", "status": "ok", "secs": 9}])  # last record wins
        leads = [d["hosts"][i] for i in d["leads"]]  # leads are indices, not copies
        self.assertEqual(leads[0]["host"], "gone.example.com")
        jenkins = next(h for h in d["hosts"] if h["host"] == "jenkins.staging.example.com")
        self.assertTrue(jenkins["hints"] and jenkins["ev"])  # next steps + evidence reach the report
        self.assertEqual(next(u for u in d["urls"] if u["url"].endswith("/db.sql"))["status"], 200)
        self.assertIsNone(next(u for u in d["urls"] if u["url"].endswith("/go?next=x"))["status"])
        self.assertIn("raw/http.jsonl", d["notes"]["bad_lines"])

class TestScreens(WS):
    def test_screenshot_linked_to_lead(self):
        self.put("raw/dns_clean.jsonl", jl({"host": "jenkins.example.com", "a": ["1.1.1.1"], "status_code": "NOERROR"}))
        self.put("raw/http.jsonl", jl({"url": "https://jenkins.example.com", "status_code": 200, "title": "Jenkins"}))
        self.put("raw/screens/https---jenkins.example.com-443.jpeg", "x")
        self.run_cmd("finalize")
        self.assertIn("Screenshot: `raw/screens/https---jenkins.example.com-443.jpeg`", self.read("TRIAGE.md"))


class TestOptional(WS):
    def test_favicon_pivot(self):
        self.put("raw/dns_clean.jsonl", jl({"host": "a.example.com", "a": ["1.1.1.1"], "status_code": "NOERROR"}))
        self.put("raw/http.jsonl", jl({"url": "https://a.example.com", "status_code": 200, "title": "Grafana", "favicon": "-123456"}))
        self.run_cmd("finalize")
        self.assertIn("Shodan `http.favicon.hash:-123456`", self.read("TRIAGE.md"))

    def test_bbscope_style_scope(self):
        self.put("scope.txt", "*.shop.io\nhttps://api.shop.io/v2\nadmin.shop.io:8443 (staging)\n!https://blog.shop.io/\n")
        s = A.Scope.load(self.w)
        self.assertIn("x.shop.io", s)
        self.assertIn("api.shop.io", s)
        self.assertIn("admin.shop.io", s)
        self.assertNotIn("blog.shop.io", s)


class TestPhase5(WS):
    def test_cidr_scope(self):
        self.put("scope.txt", "*.example.com\n203.0.113.0/28\n!203.0.113.5\n2001:db8::/120\n")
        s = A.Scope.load(self.w)
        self.assertIn("203.0.113.3", s)
        self.assertIn("https://203.0.113.4:8443/x", s)
        self.assertNotIn("203.0.113.5", s)
        self.assertNotIn("203.0.113.20", s)
        self.assertIn("https://[2001:db8::7]/", s)
        self.assertIn("a.example.com", s)
        self.assertEqual(s.roots(), ["example.com"])  # CIDRs are not enumeration roots

    def test_asn_only_in_scope_ips(self):
        self.put("scope.txt", "*.example.com\n203.0.113.0/29\n!203.0.113.2\n")
        self.put("raw/asn_cidrs.txt", "203.0.113.0/30\n198.51.100.0/24\n203.0.113.0/24\nnot-a-cidr\n")
        self.run_cmd("asn")
        ips = self.read("raw/asn_inscope_ips.txt").split()
        self.assertEqual(ips, ["203.0.113.1", "203.0.113.3", "203.0.113.4", "203.0.113.5", "203.0.113.6", "203.0.113.7"])  # .7 via the overlapping /24, still in scope
        cands = self.read("raw/asn_candidates.txt")
        self.assertIn("198.51.100.0/24", cands)
        self.assertIn("203.0.113.0/24 (partly in scope)", cands)
        self.put("raw/asn_ptr.jsonl", jl({"host": "203.0.113.1", "ptr": ["vpn.example.com."]},
                                       {"host": "203.0.113.3", "ptr": ["host.isp.net"]}))
        self.assertEqual(self.run_cmd("ptrnames"), ["vpn.example.com"])
        self.run_cmd("finalize")
        self.assertIn("198.51.100.0/24", self.read("TRIAGE.md").split("ASN ranges outside scope")[1])

    def test_bucket_names_and_states(self):
        self.put("scope.txt", "*.acme.io\n")
        names = A.bucket_names(A.Scope.load(self.w), 500)
        for n in ("acme", "acme-backup", "backup-acme", "acmebackup", "acme-io"):
            self.assertIn(n, names)
        self.assertEqual(A.bucket_state("s3", 200, "<ListBucketResult xmlns=...>"), "public")
        self.assertEqual(A.bucket_state("s3", 403, "AccessDenied"), "exists")
        self.assertEqual(A.bucket_state("s3", 301, "PermanentRedirect"), "exists")
        self.assertEqual(A.bucket_state("s3", 404, "NoSuchBucket"), "")
        self.assertEqual(A.bucket_state("gcs", 200, "<html>soft page</html>"), "")

    def test_buckets_cmd_against_local_server(self):
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                body, code = b"<Error>NoSuchBucket</Error>", 404
                if self.path.startswith("/s3/acme-backups/"):
                    body, code = b"<ListBucketResult><Contents/></ListBucketResult>", 200
                elif self.path.startswith("/gcs/acme-private/"):
                    body, code = b"denied", 403
                self.send_response(code)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *a):
                pass

        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        base = "http://127.0.0.1:%d" % srv.server_address[1]
        self.put("scope.txt", "*.acme.io\n")
        os.environ["BUCKET_URL_S3"], os.environ["BUCKET_URL_GCS"] = base + "/s3/{}/", base + "/gcs/{}/"
        try:
            self.run_cmd("buckets", "--rate", "500", "--threads", "8")
        finally:
            srv.shutdown()
            del os.environ["BUCKET_URL_S3"], os.environ["BUCKET_URL_GCS"]
        rows = {(r["provider"], r["name"]): r["state"] for r in map(json.loads, self.read("raw/buckets.jsonl").splitlines())}
        self.assertEqual(rows, {("s3", "acme-backups"): "public", ("gcs", "acme-private"): "exists"})
        self.run_cmd("finalize")
        t = self.read("TRIAGE.md")
        self.assertIn("ownership unverified", t)
        self.assertIn("public `acme-backups`", t)

    def test_params_targets_and_scoring(self):
        self.put("raw/dns_clean.jsonl", jl({"host": "jenkins.example.com", "a": ["1.1.1.1"], "status_code": "NOERROR"},
                                           {"host": "www.example.com", "a": ["1.1.1.2"], "status_code": "NOERROR"}))
        self.put("raw/http.jsonl", jl({"url": "https://jenkins.example.com", "status_code": 200, "title": "Jenkins"},
                                      {"url": "https://www.example.com", "status_code": 404, "title": "nope"}))
        self.put("raw/urls_live.jsonl", jl({"url": "https://www.example.com/api/v1/users", "status_code": 200}))
        self.assertEqual(self.run_cmd("paramtargets"), ["https://jenkins.example.com", "https://www.example.com/api/v1/users"])
        self.put("raw/arjun.json", json.dumps({"https://jenkins.example.com": {"params": ["debug", "token"], "method": "GET"},
                                               "https://corp.example.com/": {"params": ["x"]}}))
        self.run_cmd("finalize")
        t = self.read("TRIAGE.md")
        self.assertIn("+15 hidden parameters: debug, token", t)
        self.assertNotIn("corp.example.com", t)

    def llm_server(self, reply):
        seen = {}

        class H(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                seen["path"] = self.path
                seen["body"] = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                body = json.dumps(reply).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *a):
                pass

        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.shutdown)
        return "http://127.0.0.1:%d" % srv.server_address[1], seen

    def test_llm_request_and_parse(self):
        self.put("TRIAGE.md", "# Triage\n## 1. https://jenkins.example.com score 70\n")
        self.run_cmd("llmrequest", "--provider", "anthropic")
        body = json.loads(self.read("raw/llm_request.json"))
        self.assertEqual(body["model"], "claude-opus-5-5")
        self.assertEqual(body["fallbacks"], "default")
        self.assertIn("jenkins.example.com", body["messages"][0]["content"])
        self.put("raw/llm_response.json", json.dumps({"model": "claude-opus-5-5", "stop_reason": "end_turn",
                                                      "content": [{"type": "text", "text": "Test Jenkins first."}]}))
        self.run_cmd("llmparse", "--provider", "anthropic")
        self.assertIn("Test Jenkins first.", self.read("SUMMARY.md"))
        self.put("raw/llm_response.json", json.dumps({"stop_reason": "refusal", "content": []}))
        with self.assertRaises(SystemExit):
            self.run_cmd("llmparse", "--provider", "anthropic")
        self.run_cmd("llmrequest", "--provider", "ollama", "--model", "qwen3")
        self.assertEqual(json.loads(self.read("raw/llm_request.json"))["model"], "qwen3")
        self.put("raw/llm_response.json", json.dumps({"model": "qwen3", "response": "Local summary."}))
        self.run_cmd("llmparse", "--provider", "ollama")
        self.assertIn("Local summary.", self.read("SUMMARY.md"))

    def test_llm_refuses_to_truncate(self):
        self.put("TRIAGE.md", "x" * 50)
        with self.assertRaises(SystemExit):
            self.run_cmd("llmrequest", "--max-chars", "10")


class TestJs(WS):
    def test_fallback_extraction(self):
        self.put("raw/js/files/aa.js", 'fetch("/api/v2/users?id=1");x="https://api.example.com/v1/x";'
                                       'k="AKIAABCDEFGHIJKLMNOP";i="/img/logo.png";y="/";')
        self.run_cmd("jsfallback")
        urls = [json.loads(x)["url"] for x in self.read("raw/js_urls.jsonl").splitlines()]
        self.assertIn("/api/v2/users?id=1", urls)
        self.assertIn("https://api.example.com/v1/x", urls)
        self.assertNotIn("/img/logo.png", urls)
        self.assertNotIn("/", urls)
        self.assertIn("AWSAccessKey", self.read("raw/js_secrets.jsonl"))

    def test_newsubs(self):
        self.put("raw/subs.txt", "app.example.com\n")
        self.put("raw/urls_norm.jsonl", jl({"host": "old.example.com"}, {"host": "app.example.com"}, {"host": "corp.example.com"}))
        self.put("raw/js/index.jsonl", jl({"page": "https://app.example.com/", "file": "f.js"}))
        self.put("raw/js_urls.jsonl", jl({"url": "https://hidden-api.example.com/v1", "filename": "f.js"}))
        self.assertEqual(self.run_cmd("newsubs"), ["hidden-api.example.com", "old.example.com"])

    def test_fetchjs_headers_dedupe_rate(self):
        seen = []

        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append((self.path, self.headers.get("X-Bug-Bounty"), self.headers.get("User-Agent"), time.monotonic()))
                if self.path == "/missing.js":
                    body, ctype = b"<html>404</html>", "text/html"
                else:
                    body, ctype = b"console.log('same');", "application/javascript"
                self.send_response(200)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *a):
                pass

        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        base = "http://127.0.0.1:%d" % srv.server_address[1]
        try:
            tsv = "".join("%s/%s\t%s/\n" % (base, n, base) for n in ("a.js", "b.js", "missing.js"))
            t0 = time.monotonic()
            self.run_cmd("fetchjs", "--rate", "5", "--header", "X-Bug-Bounty: tester", "--ua", "ua-test", stdin=tsv)
            elapsed = time.monotonic() - t0
        finally:
            srv.shutdown()
        rows = [json.loads(x) for x in self.read("raw/js/index.jsonl").splitlines()]
        self.assertEqual(len([r for r in rows if "sha256" in r]), 2)
        self.assertEqual(len(os.listdir(os.path.join(self.w, "raw", "js", "files"))), 1)  # same content -> one file
        self.assertEqual([r.get("error") for r in rows if "error" in r], ["html response"])
        self.assertTrue(all(h == "tester" and ua == "ua-test" for _, h, ua, _ in seen))
        self.assertGreaterEqual(elapsed, 0.39)  # 3 request starts at 5/s: the third waits >= 0.4s


class TestLimiter(unittest.TestCase):
    def test_spacing(self):
        lim = A.Limiter(20)
        t0 = time.monotonic()
        for _ in range(5):
            lim.wait()
        self.assertGreaterEqual(time.monotonic() - t0, 0.18)


if __name__ == "__main__":
    unittest.main()
