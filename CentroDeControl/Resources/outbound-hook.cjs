'use strict';
// Centro de Control (S45 b): records every outgoing HTTP call of this Node process (http, https, fetch) as ONE JSON
// line in $CENTRODECONTROL_OUTBOUND_LOG (salientes.jsonl), with headers and bodies:
//   {"v":1,"t":"2026-11-27T11:30:14.027-05:00","src":"node","method":"POST","url":"http://h:p/path?q","status":200,
//    "ms":156,"reqHeaders":{},"reqBody":"…","reqBodyBytes":123,"resHeaders":{},"resBody":"…","resBodyBytes":456,
//    "error":null,"truncated":false}
// Loaded with NODE_OPTIONS=--require <this file> into EVERY Node project the app launches, so it must never change the
// app's behaviour: plain ES5-style code (Node 16+), every hook path in try/catch, no listeners added to the app's
// objects (a 'response'/'error'/'data' listener changes Node's semantics), streams observed, never consumed, and the
// original return values handed back untouched. Secrets are masked in the log copy only.
(function () {
  // second name: a project launched before the app was renamed can still start Node processes (they load this file)
  var file = process.env.CENTRODECONTROL_OUTBOUND_LOG || process.env.ERPCONTROL_OUTBOUND_LOG;
  if (!file || global.__centrodecontrolOutbound) return;
  global.__centrodecontrolOutbound = true;

  var fs = require('fs');
  var CAP = 200000;
  var SECRET_HEADERS = { 'authorization': 1, 'cookie': 1, 'set-cookie': 1, 'x-api-key': 1, 'proxy-authorization': 1 };
  var SECRET_KEY = /clave|password|passwd|contrasen|pass$|pwd|token|secret/i;
  var TEXT_TYPE = /^text\/|json|xml|javascript|ecmascript|x-www-form-urlencoded|graphql|csv|yaml|html|event-stream/i;
  var BINARY_TYPE = /^(image|audio|video|font)\/|octet-stream|application\/(pdf|zip|gzip|x-tar|x-7z|x-rar|wasm|vnd\.|msword|x-protobuf|protobuf|grpc)/i;

  try { install(); } catch (e) { /* never break the app */ }

  // ---------- record helpers ----------
  function pad(n, w) { n = String(n); while (n.length < w) n = '0' + n; return n; }
  function stamp(d) {
    var off = -d.getTimezoneOffset();
    var sign = off >= 0 ? '+' : '-';
    off = Math.abs(off);
    return d.getFullYear() + '-' + pad(d.getMonth() + 1, 2) + '-' + pad(d.getDate(), 2) + 'T' +
      pad(d.getHours(), 2) + ':' + pad(d.getMinutes(), 2) + ':' + pad(d.getSeconds(), 2) + '.' + pad(d.getMilliseconds(), 3) +
      sign + pad(Math.floor(off / 60), 2) + ':' + pad(off % 60, 2);
  }
  function append(rec) {
    try { fs.appendFileSync(file, JSON.stringify(rec) + '\n'); } catch (e) { /* never break the app for a log line */ }
  }
  function errorCode(err) {
    if (!err) return 'error';
    var e = err.cause && (err.cause.code || err.cause.message) ? err.cause : err;
    var why = e.code || (e.name === 'TimeoutError' ? 'timeout' : (e.name && e.name !== 'Error' ? e.name : e.message)) || 'error';
    return String(why).split('\n')[0];
  }

  function newBody() { return { chunks: [], kept: 0, bytes: 0, truncated: false, marker: null }; }
  function toBuffer(chunk, enc) {
    if (chunk === null || chunk === undefined) return null;
    if (typeof chunk === 'string') return Buffer.from(chunk, typeof enc === 'string' && Buffer.isEncoding(enc) ? enc : 'utf8');
    if (Buffer.isBuffer(chunk)) return chunk;
    if (ArrayBuffer.isView(chunk)) return Buffer.from(chunk.buffer, chunk.byteOffset, chunk.byteLength);
    if (chunk instanceof ArrayBuffer) return Buffer.from(chunk);
    return null;
  }
  // Keeps a COPY of at most CAP bytes (the app may reuse its buffers) and keeps counting past the cap.
  function collect(body, chunk, enc) {
    var buf = toBuffer(chunk, enc);
    if (!buf || !buf.length) return;
    body.bytes += buf.length;
    var room = CAP - body.kept;
    if (room <= 0) { body.truncated = true; return; }
    if (buf.length > room) { buf = buf.slice(0, room); body.truncated = true; }
    body.chunks.push(Buffer.from(buf));
    body.kept += buf.length;
  }

  function decode(buf, encoding, truncated) {
    var zlib = require('zlib');
    var c = zlib.constants;
    var opts = { maxOutputLength: CAP * 20 };
    if (truncated) opts.finishFlush = c.Z_SYNC_FLUSH;
    if (encoding === 'gzip' || encoding === 'x-gzip') return zlib.gunzipSync(buf, opts);
    if (encoding === 'deflate') { try { return zlib.inflateSync(buf, opts); } catch (e) { return zlib.inflateRawSync(buf, opts); } }
    if (encoding === 'br') {
      var bo = { maxOutputLength: CAP * 20 };
      if (truncated) bo.finishFlush = c.BROTLI_OPERATION_FLUSH;
      return zlib.brotliDecompressSync(buf, bo);
    }
    return null;
  }
  function looksText(ct, buf) {
    if (TEXT_TYPE.test(ct)) return true;
    if (BINARY_TYPE.test(ct)) return false;
    var n = Math.min(buf.length, 1024);
    for (var i = 0; i < n; i++) if (buf[i] === 0) return false;
    return true;
  }
  function maskJson(v, hit, depth) {
    if (depth > 64 || v === null || typeof v !== 'object') return v;
    if (Array.isArray(v)) { var a = []; for (var i = 0; i < v.length; i++) a.push(maskJson(v[i], hit, depth + 1)); return a; }
    var o = {};
    for (var k in v) {
      if (!Object.prototype.hasOwnProperty.call(v, k)) continue;
      if (SECRET_KEY.test(k)) { o[k] = '***'; hit.n++; } else o[k] = maskJson(v[k], hit, depth + 1);
    }
    return o;
  }
  function maskText(text, ct) {
    var head = text.replace(/^\s+/, '').charAt(0);
    if (head === '{' || head === '[') {
      try {
        var hit = { n: 0 };
        var masked = maskJson(JSON.parse(text), hit, 0);
        return hit.n ? JSON.stringify(masked) : text;
      } catch (e) {
        // cut or invalid JSON: mask "key": value pairs textually
        return text.replace(/"((?:[^"\\]|\\.)*)"(\s*:\s*)("(?:[^"\\]|\\.)*"?|-?\d[\d.eE+-]*|true|false|null)/g,
          function (all, key, sep) { return SECRET_KEY.test(key) ? '"' + key + '"' + sep + '"***"' : all; });
      }
    }
    if (/x-www-form-urlencoded/i.test(ct)) {
      return text.replace(/(^|&)([^=&]*)=([^&]*)/g, function (all, lead, key) {
        var k = key;
        try { k = decodeURIComponent(key.replace(/\+/g, ' ')); } catch (e) { /* keep raw */ }
        return SECRET_KEY.test(k) ? lead + key + '=***' : all;
      });
    }
    return text;
  }
  // -> { text: string|null, bytes: number|null, truncated: bool }
  function render(body, ct, encoding) {
    if (body.marker) return { text: body.marker, bytes: null, truncated: false };
    if (!body.bytes) return { text: null, bytes: 0, truncated: false };
    ct = String(ct || '');
    var buf = Buffer.concat(body.chunks, body.kept);
    var truncated = body.truncated;
    var size = body.bytes;
    encoding = String(encoding || '').toLowerCase().trim();
    if (encoding && encoding !== 'identity') {
      var plain = null;
      try { plain = decode(buf, encoding, truncated); } catch (e) { plain = null; }
      if (plain) {
        if (!truncated) size = plain.length;
        if (plain.length > CAP) { plain = plain.slice(0, CAP); truncated = true; }
        buf = plain;
      } else {
        return { text: '[binario ' + body.bytes + ' bytes · ' + (ct || 'desconocido') + ' · ' + encoding + ']', bytes: body.bytes, truncated: truncated };
      }
    }
    if (!looksText(ct, buf)) return { text: '[binario ' + size + ' bytes · ' + (ct || 'desconocido') + ']', bytes: body.bytes, truncated: truncated };
    return { text: maskText(buf.toString('utf8'), ct), bytes: body.bytes, truncated: truncated };
  }
  function maskHeaders(h) {
    var out = {};
    for (var k in h) {
      if (!Object.prototype.hasOwnProperty.call(h, k)) continue;
      var v = h[k];
      if (SECRET_HEADERS[k.toLowerCase()]) v = '***';
      else if (Array.isArray(v)) v = v.join(', ');
      else v = String(v);
      out[k] = v;
    }
    return out;
  }
  function headerValue(h, name) {
    for (var k in h) if (Object.prototype.hasOwnProperty.call(h, k) && k.toLowerCase() === name) return String(h[k]);
    return '';
  }
  function record(call) {
    var req = render(call.reqBody, headerValue(call.reqHeaders, 'content-type'), '');
    var res = render(call.resBody, headerValue(call.resHeaders, 'content-type'),
      call.decodeResponse ? headerValue(call.resHeaders, 'content-encoding') : '');
    append({
      v: 1, t: stamp(call.start), src: 'node', method: call.method, url: call.url,
      status: call.status === undefined ? null : call.status,
      ms: call.status === null || call.status === undefined ? null : Date.now() - call.start.getTime(),
      reqHeaders: maskHeaders(call.reqHeaders || {}), reqBody: req.text, reqBodyBytes: req.bytes,
      resHeaders: maskHeaders(call.resHeaders || {}), resBody: res.text, resBodyBytes: res.bytes,
      error: call.error || null, truncated: !!(req.truncated || res.truncated)
    });
  }

  // ---------- http / https ----------
  function requestHeaders(req) {
    var out = {};
    var names = typeof req.getRawHeaderNames === 'function' ? req.getRawHeaderNames() : Object.keys(req.getHeaders());
    for (var i = 0; i < names.length; i++) out[names[i]] = req.getHeader(names[i]);
    return out;
  }
  function responseHeaders(res) {
    var out = {};
    var raw = res.rawHeaders || [];
    for (var i = 0; i + 1 < raw.length; i += 2) out[raw[i]] = out[raw[i]] === undefined ? raw[i + 1] : out[raw[i]] + ', ' + raw[i + 1];
    return out;
  }
  function requestUrl(req, scheme) {
    var path = req.path || '/';
    if (/^[a-z]+:\/\//i.test(path)) return path; // absolute form (request through an HTTP proxy)
    var host = req.getHeader('host') || req.host || 'localhost'; // Host carries the port when it is not the default
    return (req.protocol || scheme + ':') + '//' + host + path;
  }
  function finishHttp(call) {
    if (call.done) return;
    call.done = true;
    try {
      var req = call.req;
      call.req = null;
      if (req) {
        try { call.reqHeaders = requestHeaders(req); } catch (e) { call.reqHeaders = {}; }
        try { call.url = requestUrl(req, call.scheme); } catch (e) { /* keep the url computed at start */ }
      }
      record(call);
    } catch (e) { /* never break the app */ }
  }
  function observeResponse(call, res) {
    call.status = res.statusCode;
    call.resHeaders = responseHeaders(res);
    // push() is what the HTTP parser feeds: it sees the body whether the app reads it with 'data', read(),
    // async iteration, pipe or not at all, and it does not switch the stream's mode.
    var originalPush = res.push;
    res.push = function (chunk, enc) {
      var ret = originalPush.apply(this, arguments);
      try {
        if (chunk === null) finishHttp(call);
        else { call.viaPush = true; collect(call.resBody, chunk, enc); }
      } catch (e) { /* ignore */ }
      return ret;
    };
    var originalEmit = res.emit;
    res.emit = function (ev, arg) {
      try {
        if (ev === 'data') { if (!call.viaPush) collect(call.resBody, arg); }
        else if (ev === 'aborted') { call.error = call.error || 'aborted'; finishHttp(call); }
        else if (ev === 'error') { call.error = call.error || errorCode(arg); finishHttp(call); }
        else if (ev === 'end' || ev === 'close') finishHttp(call);
      } catch (e) { /* ignore */ }
      return originalEmit.apply(this, arguments);
    };
  }
  function track(req, scheme) {
    try {
      var call = { start: new Date(), scheme: scheme, req: req, method: String(req.method || 'GET').toUpperCase(), url: '',
        reqBody: newBody(), resBody: newBody(), decodeResponse: true, ended: false, done: false };
      try { call.url = requestUrl(req, scheme); } catch (e) { /* computed again at the end */ }
      var originalWrite = req.write;
      var originalEnd = req.end;
      req.write = function (chunk, enc) {
        try { if (!call.ended) collect(call.reqBody, chunk, enc); } catch (e) { /* ignore */ }
        return originalWrite.apply(this, arguments);
      };
      req.end = function (chunk, enc) {
        try { if (!call.ended && typeof chunk !== 'function') collect(call.reqBody, chunk, enc); call.ended = true; } catch (e) { /* ignore */ }
        return originalEnd.apply(this, arguments);
      };
      // emit is wrapped instead of adding listeners: a 'response' listener stops Node from dumping an unread
      // response and an 'error' listener would swallow errors the app does not handle.
      var originalEmit = req.emit;
      req.emit = function (ev, arg) {
        try {
          if (ev === 'response' && arg && !call.res) { call.res = true; observeResponse(call, arg); }
          else if (ev === 'error') { call.error = call.error || errorCode(arg); finishHttp(call); }
          else if (ev === 'abort') { call.error = call.error || 'aborted'; }
          else if (ev === 'close' && !call.res) { call.error = call.error || 'sin respuesta'; finishHttp(call); }
        } catch (e) { /* ignore */ }
        return originalEmit.apply(this, arguments);
      };
    } catch (e) { /* ignore */ }
    return req;
  }

  // ---------- fetch ----------
  function fetchHeaders(h, out) {
    if (!h) return;
    if (typeof h.forEach === 'function' && typeof h.get === 'function') { h.forEach(function (v, k) { out[k] = v; }); return; }
    if (Array.isArray(h)) { for (var i = 0; i < h.length; i++) if (h[i] && h[i].length >= 2) out[String(h[i][0])] = String(h[i][1]); return; }
    if (typeof h === 'object') for (var k in h) if (Object.prototype.hasOwnProperty.call(h, k)) out[k] = String(h[k]);
  }
  function fetchCall(input, init) {
    var isRequest = !!input && typeof input === 'object' && typeof input.url === 'string' && typeof input.method === 'string';
    var url = typeof input === 'string' ? input : isRequest ? input.url : (input && input.href) || String(input);
    try { url = new URL(url).href; } catch (e) { /* keep as given */ }
    var call = { start: new Date(), method: String((init && init.method) || (isRequest && input.method) || 'GET').toUpperCase(), url: url,
      reqHeaders: {}, reqBody: newBody(), resBody: newBody(), decodeResponse: false, done: false };
    if (isRequest) fetchHeaders(input.headers, call.reqHeaders);
    if (init && init.headers) fetchHeaders(init.headers, call.reqHeaders);
    var body = init && init.body !== undefined && init.body !== null ? init.body : null;
    if (body !== null) {
      if (typeof body === 'string' || body instanceof ArrayBuffer || ArrayBuffer.isView(body)) collect(call.reqBody, body);
      else if (typeof URLSearchParams === 'function' && body instanceof URLSearchParams) {
        collect(call.reqBody, body.toString());
        if (!headerValue(call.reqHeaders, 'content-type')) call.reqHeaders['content-type'] = 'application/x-www-form-urlencoded;charset=UTF-8';
      } else call.reqBody.marker = '[stream]';
    } else if (isRequest && input.body) call.reqBody.marker = '[stream]';
    return call;
  }
  function finishFetch(call) {
    if (call.done) return;
    call.done = true;
    try { record(call); } catch (e) { /* never break the app */ }
  }
  function observeFetch(call, res) {
    call.status = res.status;
    call.resHeaders = {};
    fetchHeaders(res.headers, call.resHeaders);
    if (!res.body) { finishFetch(call); return; }
    // the clone is read in the background (fetch has already decoded gzip/br); the app's promise never waits for it
    var reader = res.clone().body.getReader();
    var pump = function () {
      reader.read().then(function (step) {
        try {
          if (step.done) { finishFetch(call); return; }
          collect(call.resBody, step.value);
          if (call.resBody.truncated) { finishFetch(call); reader.cancel().then(null, function () {}); return; }
          pump();
        } catch (e) { finishFetch(call); }
      }, function (err) { call.error = errorCode(err); finishFetch(call); });
    };
    pump();
  }

  function install() {
    ['http', 'https'].forEach(function (name) {
      try {
        var mod = require(name);
        var original = mod.request;
        mod.request = function () { return track(original.apply(this, arguments), name); };
        mod.get = function () { var req = mod.request.apply(this, arguments); req.end(); return req; };
      } catch (e) { /* ignore */ }
    });
    // ESM `import { request } from 'http'` reads the builtin's live bindings only after this sync
    try { require('module').syncBuiltinESMExports(); } catch (e) { /* ignore */ }

    // fetch (Node 18+): wrapped at load time, so frameworks that patch fetch later (Next.js) still go through it.
    // The app gets the ORIGINAL promise back; our branch handles its own rejection.
    if (typeof global.fetch === 'function') {
      var originalFetch = global.fetch;
      global.fetch = function (input, init) {
        var call = null;
        try { call = fetchCall(input, init); } catch (e) { call = null; }
        var p = originalFetch.apply(this, arguments);
        if (call) {
          try {
            p.then(function (res) { try { observeFetch(call, res); } catch (e) { finishFetch(call); } },
              function (err) { try { call.error = errorCode(err); finishFetch(call); } catch (e) { /* ignore */ } });
          } catch (e) { /* ignore */ }
        }
        return p;
      };
    }
  }
})();
