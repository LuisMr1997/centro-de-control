#!/usr/bin/env bash
# Asserting test of CentroDeControl/Resources/outbound-hook.cjs (S45 b: JSONL records with headers and bodies).
# For every Node among 16.16.0, 22.15.0 and 24 installed in nvm it runs tools/outbound-hook/hooktest.js
#   1. without the hook (baseline of what the app reads),
#   2. with the hook and CENTRODECONTROL_OUTBOUND_LOG -> asserts the JSONL and that the app read exactly the baseline,
#   3. with the hook but no CENTRODECONTROL_OUTBOUND_LOG -> the hook must do nothing,
#   4. an ESM project (package type module, default and named `http` imports),
#   5. with the log in ERPCONTROL_OUTBOUND_LOG, the old name -> a call is still recorded.
# Local servers: 127.0.0.1:38990 (CJS) and 38991 (ESM); 38993 must stay closed (ECONNREFUSED case).
# Network: one https GET to https://example.com/. Exit 0 = every assertion passed.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
HOOK="$ROOT/CentroDeControl/Resources/outbound-hook.cjs"
TEST="$HERE/hooktest.js"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/outbound-hook.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
unset NODE_OPTIONS CENTRODECONTROL_OUTBOUND_LOG ERPCONTROL_OUTBOUND_LOG

# shellcheck disable=SC1090
source "$HOME/.nvm/nvm.sh" >/dev/null 2>&1 || { echo "nvm not found"; exit 2; }

cat > "$SCRATCH/check.py" <<'PY'
import json, re, sys
mode, jsonl, base_path, hook_path = sys.argv[1:5]
fails = 0
def ok(cond, what):
    global fails
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond: fails += 1
def load(p):
    with open(p) as f: return json.load(f)
def hget(h, name):
    for k, v in (h or {}).items():
        if k.lower() == name: return v
    return None
try:
    raw = open(jsonl, encoding="utf-8").read()
except OSError:
    raw = ""
lines = [l for l in raw.split("\n") if l.strip()]
recs = []
for l in lines:
    try: recs.append(json.loads(l))
    except ValueError: recs.append(None)
def find(method, url, pred=lambda r: True):
    return [r for r in recs if r and r.get("method") == method and r.get("url") == url and pred(r)]
def one(method, url, pred=lambda r: True, label=None):
    m = find(method, url, pred)
    ok(len(m) == 1, "one record %s %s%s (found %d)" % (method, url, label or "", len(m)))
    return m[0] if m else {}
def jbody(s):
    try: return json.loads(s)
    except Exception: return None

KEYS = {"v","t","src","method","url","status","ms","reqHeaders","reqBody","reqBodyBytes","resHeaders","resBody","resBodyBytes","error","truncated"}
TS = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}[+-]\d\d:\d\d$")

if mode == "esm":
    app = load(hook_path)
    ok(app.get("a") == "esm /default" and app.get("b") == "esm /named", "ESM app reads unchanged: %r" % app)
    one("GET", "http://127.0.0.1:38991/default", lambda r: r["resBody"] == "esm /default", " (import http)")
    one("GET", "http://127.0.0.1:38991/named", lambda r: r["resBody"] == "esm /named", " (import { request })")
    sys.exit(1 if fails else 0)

base, app = load(base_path), load(hook_path)
ok("fatal" not in app, "hooked run finished without error %s" % app.get("fatal", ""))
for k in ["get","post","notFound","gzip","br","big","png","listeners","refused","fetchGet","fetchPost","fetchRefused"]:
    ok(app.get(k) == base.get(k), "app-side result unchanged: %s" % k)

if mode == "unset":
    ok(app.get("hookLoaded") is False, "hook inactive without CENTRODECONTROL_OUTBOUND_LOG")
    ok(raw == "", "no JSONL written without CENTRODECONTROL_OUTBOUND_LOG")
    sys.exit(1 if fails else 0)

ok(app.get("hookLoaded") is True, "hook loaded")
ok(len(recs) > 0 and all(r is not None for r in recs), "every line is JSON (%d lines)" % len(lines))
good = [r for r in recs if r]
ok(all(set(r.keys()) == KEYS for r in good), "every record has exactly the S45 keys")
ok(all(r["v"] == 1 and r["src"] == "node" for r in good), "v=1, src=node")
ok(all(TS.match(r["t"] or "") for r in good), "t is local ISO 8601 with ms and offset (%s)" % (good[0]["t"] if good else "-"))
B = "http://127.0.0.1:38990"

r = one("GET", B + "/a?x=1")
ok(r.get("status") == 200 and r.get("resBody") == "ok GET /a?x=1" and isinstance(r.get("ms"), int) and r.get("error") is None,
   "GET 200 with resBody, ms, no error")
ok((hget(r.get("resHeaders"), "content-type") or "").startswith("text/plain"), "GET resHeaders content-type")
ok(r.get("resBodyBytes") == len("ok GET /a?x=1") and r.get("truncated") is False, "GET resBodyBytes, truncated=false")

r = one("POST", B + "/echo", lambda r: "user" in (r.get("reqBody") or ""), " (http)")
rq, rs = jbody(r.get("reqBody")), jbody(r.get("resBody"))
ok(isinstance(rq, dict) and rq.get("password") == "***" and rq.get("nested", {}).get("token") == "***" and rq.get("user") == "alice",
   "POST reqBody JSON with password/token masked")
ok(isinstance(rs, dict) and rs.get("password") == "***" and rs.get("user") == "alice", "POST echoed resBody masked")
ok("pw-secret-1" not in raw and "t0k" not in raw, "secret values never reach the log")
ok(r.get("reqBodyBytes") == len(app["post"]["body"].encode()), "POST reqBodyBytes = real length")
ok(hget(r.get("reqHeaders"), "authorization") == "***" and hget(r.get("reqHeaders"), "cookie") == "***", "Authorization/Cookie masked")
ok(hget(r.get("reqHeaders"), "content-type") == "application/json", "request Content-Type kept")
ok(hget(r.get("resHeaders"), "set-cookie") == "***", "Set-Cookie masked")
ok("abc.def" not in raw and "sid=abc" not in raw, "header secrets never reach the log")
ok(app["post"]["body"].find("pw-secret-1") != -1, "app still received the real password")

r = one("PUT", B + "/missing")
ok(r.get("status") == 404 and r.get("reqBody") == "part1-part2-end" and r.get("resBody") == "not here: part1-part2-end",
   "404 with body from write()+write()+end()")

r = one("GET", B + "/gzip")
ok((jbody(r.get("resBody")) or {}).get("msg") == "hola gzip", "gzip response decoded in the log")
ok(r.get("resBodyBytes") == app["gzip"]["rawBytes"], "gzip resBodyBytes = bytes on the wire")
r = one("GET", B + "/br")
ok((jbody(r.get("resBody")) or {}).get("msg") == "hola br", "br response decoded in the log")

r = one("GET", B + "/big")
ok(r.get("truncated") is True and len(r.get("resBody") or "") == 200000 and r.get("resBodyBytes") == 300000,
   "300000-byte body read by async iteration: capped at 200000, truncated, bytes counted")
ok(app["big"]["bytes"] == 300000, "app read the full big body")

r = one("GET", B + "/png")
ok(r.get("resBody") == "[binario 16 bytes · image/png]", "binary body summarized: %r" % r.get("resBody"))

r = one("GET", B + "/nolistener")
ok(r.get("status") == 200, "request without 'response' listener still logged (dumped by Node)")
ok(app["listeners"] == {"dataBefore": 0, "reqResponse": 0, "reqError": 0}, "hook added no listeners: %r" % app["listeners"])

r = one("GET", "http://127.0.0.1:38993/down")
ok(r.get("status") is None and r.get("ms") is None and r.get("error") == "ECONNREFUSED", "ECONNREFUSED: status/ms null, error code")

expected = 9
if "fetchGet" in base:
    expected += 3
    r = one("GET", B + "/f?y=2")
    ok(r.get("status") == 200 and r.get("resBody") == "ok GET /f?y=2", "fetch GET 200 with resBody")
    ok(hget(r.get("reqHeaders"), "x-api-key") == "***" and hget(r.get("reqHeaders"), "accept") == "text/plain", "fetch reqHeaders (X-Api-Key masked)")
    ok((hget(r.get("resHeaders"), "content-type") or "").startswith("text/plain"), "fetch resHeaders")
    r = one("POST", B + "/echo", lambda r: "name" in (r.get("reqBody") or ""), " (fetch)")
    ok((jbody(r.get("reqBody")) or {}).get("clave") == "***" and (jbody(r.get("resBody")) or {}).get("clave") == "***", "fetch POST body with clave masked")
    ok("c-456" not in raw, "fetch secret never reaches the log")
    ok(app["fetchPost"]["body"].find("c-456") != -1, "app fetch still got the real clave")
    r = one("GET", "http://127.0.0.1:38993/fdown")
    ok(r.get("status") is None and r.get("error") == "ECONNREFUSED", "fetch ECONNREFUSED record")
else:
    print("  skip  fetch (no global fetch in this Node)")

h = app.get("https") or {}
if h.get("status") == 200:
    expected += 1
    r = one("GET", "https://example.com/")
    ok(r.get("status") == 200 and "Example Domain" in (r.get("resBody") or ""), "https GET example.com logged with body")
    ok(h.get("hasExample") is True, "app read example.com body")
else:
    print("  FAIL  https://example.com/ unreachable from the app: %r (no network?)" % h); fails += 1

ok(len(good) == expected, "one record per call: %d records, expected %d" % (len(good), expected))
sys.exit(1 if fails else 0)
PY

cat > "$SCRATCH/esm.js" <<'JS'
import http from 'http';
import { request } from 'node:http';
import fs from 'fs';
const srv = http.createServer((q, r) => r.end('esm ' + q.url));
const read = (r, ok) => { let s = ''; r.setEncoding('utf8'); r.on('data', d => { s += d; }); r.on('end', () => ok(s)); };
srv.listen(38991, '127.0.0.1', async () => {
  const a = await new Promise(ok => http.get('http://127.0.0.1:38991/default', r => read(r, ok)));
  const b = await new Promise(ok => { const q = request('http://127.0.0.1:38991/named', r => read(r, ok)); q.end(); });
  await new Promise(ok => setTimeout(ok, 100));
  fs.writeFileSync(process.argv[2], JSON.stringify({ a, b }));
  srv.close();
});
JS

TOTAL_FAIL=0
RAN=0
for WANT in 16.16.0 22.15.0 24; do
  V="$(nvm version "$WANT" 2>/dev/null)"
  if [ -z "$V" ] || [ "$V" = "N/A" ]; then echo "== Node $WANT: not installed in nvm, skipped"; continue; fi
  RAN=$((RAN + 1))
  D="$SCRATCH/$V"; mkdir -p "$D/esm" "$D/unset"
  echo "== Node $V"
  run() { nvm exec --silent "$V" "$@"; }

  run node "$TEST" "$D/base.json" > "$D/base.out" 2>&1 || echo "  (baseline run exit $?: $(tail -3 "$D/base.out"))"

  CENTRODECONTROL_OUTBOUND_LOG="$D/salientes.jsonl" NODE_OPTIONS="--require $HOOK" run node "$TEST" "$D/hook.json" > "$D/hook.out" 2>&1 \
    || echo "  (hooked run exit $?: $(tail -3 "$D/hook.out"))"
  [ -s "$D/hook.out" ] && sed 's/^/  stderr> /' "$D/hook.out" | head -5
  echo "-- hooked CJS run"
  python3 "$SCRATCH/check.py" cjs "$D/salientes.jsonl" "$D/base.json" "$D/hook.json" || TOTAL_FAIL=$((TOTAL_FAIL + 1))

  echo "-- hook without CENTRODECONTROL_OUTBOUND_LOG"
  NODE_OPTIONS="--require $HOOK" run node "$TEST" "$D/unset/app.json" --no-https > "$D/unset.out" 2>&1 || echo "  (unset run exit $?)"
  python3 "$SCRATCH/check.py" unset "$D/unset/none.jsonl" "$D/base.json" "$D/unset/app.json" || TOTAL_FAIL=$((TOTAL_FAIL + 1))
  LEFT="$(ls "$D/unset" | grep -v '^app.json$' || true)"
  if [ -z "$LEFT" ]; then echo "  ok    no file created"; else echo "  FAIL  unexpected files: $LEFT"; TOTAL_FAIL=$((TOTAL_FAIL + 1)); fi

  echo "-- ESM project (type module)"
  echo '{"type":"module"}' > "$D/esm/package.json"
  cp "$SCRATCH/esm.js" "$D/esm/esm.js"
  ( cd "$D/esm" && CENTRODECONTROL_OUTBOUND_LOG="$D/esm/salientes.jsonl" NODE_OPTIONS="--require $HOOK" run node esm.js "$D/esm/app.json" > "$D/esm.out" 2>&1 ) \
    || echo "  (esm run exit $?: $(tail -3 "$D/esm.out"))"
  python3 "$SCRATCH/check.py" esm "$D/esm/salientes.jsonl" - "$D/esm/app.json" || TOTAL_FAIL=$((TOTAL_FAIL + 1))

  echo "-- old variable name"
  ERPCONTROL_OUTBOUND_LOG="$D/old-name.jsonl" NODE_OPTIONS="--require $HOOK" \
    run node -e 'require("http").get("http://127.0.0.1:38993/").on("error", function () {})' > "$D/old-name.out" 2>&1 || true
  if grep -q ':38993/' "$D/old-name.jsonl" 2>/dev/null; then echo "  ok    call recorded"; else echo "  FAIL  no call recorded"; TOTAL_FAIL=$((TOTAL_FAIL + 1)); fi
done

echo
if [ "$RAN" -eq 0 ]; then echo "RESULT: no Node version available"; exit 2; fi
if [ "$TOTAL_FAIL" -eq 0 ]; then echo "RESULT: PASS ($RAN Node versions)"; exit 0; fi
echo "RESULT: FAIL ($TOTAL_FAIL failing groups over $RAN Node versions)"; exit 1
