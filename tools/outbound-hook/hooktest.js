// Exercise for CentroDeControl/Resources/outbound-hook.cjs (S45 b). Driven by tools/outbound-hook/run-tests.sh:
//   CENTRODECONTROL_OUTBOUND_LOG=<dir>/salientes.jsonl NODE_OPTIONS="--require <hook>" node hooktest.js <results.json>
// Makes one call of each kind against a local server on 127.0.0.1:38990 (plus https://example.com/) and writes what
// the APP itself read to <results.json>, so the checker can prove the hook changed nothing app-side and that the
// JSONL has one record per call.
'use strict';
const http = require('http');
const https = require('https');
const zlib = require('zlib');
const fs = require('fs');

const PORT = 38990;
const BASE = 'http://127.0.0.1:' + PORT;
const out = process.argv[2];
const skipHttps = process.argv.indexOf('--no-https') !== -1;
const results = { node: process.version, hookLoaded: !!global.__centrodecontrolOutbound, listeners: {} };

const GZ_TEXT = JSON.stringify({ zipped: true, msg: 'hola gzip' });
const BR_TEXT = JSON.stringify({ brotli: true, msg: 'hola br' });
const BIG = 'a'.repeat(300000);
const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52]);

const srv = http.createServer((q, r) => {
  const chunks = [];
  q.on('data', c => chunks.push(c));
  q.on('end', () => {
    const body = Buffer.concat(chunks);
    if (q.url.startsWith('/missing')) { r.statusCode = 404; r.end('not here: ' + body.toString()); return; }
    if (q.url === '/echo') { r.setHeader('Content-Type', 'application/json'); r.setHeader('Set-Cookie', 'sid=abc; HttpOnly'); r.end(body); return; }
    if (q.url === '/gzip') { r.setHeader('Content-Type', 'application/json'); r.setHeader('Content-Encoding', 'gzip'); r.end(zlib.gzipSync(GZ_TEXT)); return; }
    if (q.url === '/br') { r.setHeader('Content-Type', 'application/json'); r.setHeader('Content-Encoding', 'br'); r.end(zlib.brotliCompressSync(BR_TEXT)); return; }
    if (q.url === '/big') { r.setHeader('Content-Type', 'text/plain'); r.end(BIG); return; }
    if (q.url === '/png') { r.setHeader('Content-Type', 'image/png'); r.end(PNG); return; }
    r.setHeader('Content-Type', 'text/plain; charset=utf-8');
    r.end('ok ' + q.method + ' ' + q.url);
  });
});

function readAll(res) {
  return new Promise((ok, ko) => { const c = []; res.on('data', d => c.push(d)); res.on('end', () => ok(Buffer.concat(c))); res.on('error', ko); });
}
function req(opts, body) {
  return new Promise((ok, ko) => {
    const q = http.request(opts, res => readAll(res).then(b => ok({ status: res.statusCode, body: b }), ko));
    q.on('error', ko);
    q.end(body);
  });
}

async function main() {
  // 1. GET 200 with query, read with 'data' listeners
  results.get = await new Promise((ok, ko) => http.get(BASE + '/a?x=1', res => {
    results.listeners.dataBefore = res.listenerCount('data');
    readAll(res).then(b => ok({ status: res.statusCode, body: b.toString() }), ko);
  }).on('error', ko));

  // 2. POST JSON echoed back (the password must reach the server and come back intact)
  const payload = JSON.stringify({ user: 'alice', password: 'pw-secret-1', nested: { token: 't0k' } });
  const post = await req({ host: '127.0.0.1', port: PORT, path: '/echo', method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: 'Bearer abc.def', Cookie: 'a=b' } }, payload);
  results.post = { status: post.status, body: post.body.toString() };

  // 3. 404 with the body written in two write() calls + end()
  results.notFound = await new Promise((ok, ko) => {
    const q = http.request({ host: '127.0.0.1', port: PORT, path: '/missing', method: 'PUT', headers: { 'Content-Type': 'text/plain' } },
      res => readAll(res).then(b => ok({ status: res.statusCode, body: b.toString() }), ko));
    q.on('error', ko);
    q.write('part1-');
    q.write(Buffer.from('part2-'));
    q.end('end');
  });

  // 4. gzip / br: the app gets the compressed bytes untouched
  const gz = await req({ host: '127.0.0.1', port: PORT, path: '/gzip' });
  results.gzip = { status: gz.status, rawBytes: gz.body.length, decoded: zlib.gunzipSync(gz.body).toString() };
  const br = await req({ host: '127.0.0.1', port: PORT, path: '/br' });
  results.br = { status: br.status, decoded: zlib.brotliDecompressSync(br.body).toString() };

  // 5. big body (over the 200000 cap) read with async iteration (the app never listens to 'data')
  results.big = await new Promise((ok, ko) => http.get(BASE + '/big', async res => {
    try { let n = 0; for await (const c of res) n += c.length; ok({ status: res.statusCode, bytes: n }); } catch (e) { ko(e); }
  }).on('error', ko));

  // 6. binary
  const png = await req({ host: '127.0.0.1', port: PORT, path: '/png' });
  results.png = { status: png.status, bytes: png.body.length };

  // 7. no 'response' listener at all: Node must still dump the response (socket freed); the hook adds no listeners
  await new Promise(ok => {
    const q = http.request(BASE + '/nolistener');
    results.listeners.reqResponse = q.listenerCount('response');
    results.listeners.reqError = q.listenerCount('error');
    q.on('close', ok);
    q.end();
  });

  // 8. ECONNREFUSED
  results.refused = await new Promise(ok => {
    const q = http.get('http://127.0.0.1:38993/down');
    q.on('error', e => ok({ code: e.code }));
  });

  // 9. fetch (Node 18+)
  if (typeof fetch === 'function') {
    const fr = await fetch(BASE + '/f?y=2', { headers: { 'X-Api-Key': 'k-123', Accept: 'text/plain' } });
    results.fetchGet = { status: fr.status, body: await fr.text() };
    const fp = await fetch(BASE + '/echo', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'x', clave: 'c-456' }) });
    results.fetchPost = { status: fp.status, body: await fp.text() };
    try { await fetch('http://127.0.0.1:38993/fdown'); results.fetchRefused = 'no error'; }
    catch (e) { results.fetchRefused = (e.cause && e.cause.code) || e.name; }
  }

  // 10. https
  if (!skipHttps) {
    results.https = await new Promise(ok => https.get('https://example.com/', res =>
      readAll(res).then(b => ok({ status: res.statusCode, hasExample: b.toString().indexOf('Example Domain') !== -1 }), e => ok({ error: String(e) })))
      .on('error', e => ok({ error: e.code || String(e) })));
  }

  // let background fetch clone reads and 'close' handlers finish
  await new Promise(ok => setTimeout(ok, 500));
}

srv.listen(PORT, '127.0.0.1', () => {
  main().then(() => { fs.writeFileSync(out, JSON.stringify(results)); srv.close(); },
    e => { results.fatal = String(e && e.stack || e); fs.writeFileSync(out, JSON.stringify(results)); srv.close(); process.exitCode = 1; });
});
