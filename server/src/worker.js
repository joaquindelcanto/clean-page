// Clean Page feedback server (Dec 21, 2026). Runs on Cloudflare Workers with a D1 database, both in the owner's
// Cloudflare account. No libraries.
//
//   POST /v1/reports            a report from the app (anyone; checked, size-limited, flood-limited)
//   GET  /v1/reports            the reports, newest first (owner only: Authorization: Bearer <ADMIN_TOKEN>)
//   GET  /v1/reports/<id>/picture   a report's picture (owner only)
//   POST /v1/reports/<id>/status    {"status": "new" | "seen" | "done"} (owner only)
//   GET  /admin                 a page for reading reports in a browser (asks for the owner's key)
//
// ADMIN_TOKEN is a Worker secret set by the deploy workflow from GitHub's encrypted secrets; it is never in the code.

const KINDS = new Set(["bug", "idea", "question", "other"]);
const STATUSES = new Set(["new", "seen", "done"]);
const MAX_BODY = 3 * 1024 * 1024;          // the whole request
const MAX_PICTURE = 1900000;               // a page photo, after decoding (a D1 row holds at most 2,000,000 bytes)
const PER_HOUR = 20;                       // reports from one sender in an hour

export default {
    async fetch(request, env) {
        const url = new URL(request.url);
        const path = url.pathname.replace(/\/+$/, "") || "/";
        try {
            if (path === "/v1/reports" && request.method === "POST") return await receive(request, env);
            if (path === "/v1/reports" && request.method === "GET") return await list(request, env, url);
            let m = path.match(/^\/v1\/reports\/([0-9a-fA-F-]{36})\/picture$/);
            if (m && request.method === "GET") return await picture(request, env, m[1].toLowerCase());
            m = path.match(/^\/v1\/reports\/([0-9a-fA-F-]{36})\/status$/);
            if (m && request.method === "POST") return await setStatus(request, env, m[1].toLowerCase());
            if (path === "/admin" && request.method === "GET") return adminPage();
            if (path === "/" && request.method === "GET") return text("Clean Page feedback. Send feedback from inside the app.");
            return text("Not found", 404);
        } catch (e) {
            return json({ error: "Something went wrong on the server." }, 500);
        }
    },

    // Once a day: the flood counters are only needed for an hour.
    async scheduled(event, env) {
        await env.DB.prepare("DELETE FROM limits WHERE at < ?").bind(Date.now() - 86400000).run();
    },
};

// MARK: receiving

async function receive(request, env) {
    const length = Number(request.headers.get("content-length") || "0");
    if (length > MAX_BODY) return json({ error: "The report is too large." }, 413);
    const body = await request.text();
    if (body.length > MAX_BODY) return json({ error: "The report is too large." }, 413);
    let r;
    try { r = JSON.parse(body); } catch { return json({ error: "The report couldn't be read." }, 400); }
    if (typeof r !== "object" || r === null) return json({ error: "The report couldn't be read." }, 400);

    const id = String(r.id || "").toLowerCase();
    if (!/^[0-9a-f-]{36}$/.test(id)) return json({ error: "The report has no ID." }, 400);
    const kind = String(r.kind || "");
    if (!KINDS.has(kind)) return json({ error: "Unknown kind of report." }, 400);
    const message = clip(r.message, 10000).trim();
    if (!message) return json({ error: "The report is empty." }, 400);
    const contact = clip(r.contact, 200).trim();
    if (contact && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(contact)) return json({ error: "That email address doesn't look right." }, 400);

    let picture = null;
    if (r.picture) {
        try { picture = Uint8Array.from(atob(String(r.picture)), (c) => c.charCodeAt(0)); }
        catch { return json({ error: "The picture couldn't be read." }, 400); }
        const jpeg = picture.length > 3 && picture[0] === 0xff && picture[1] === 0xd8 && picture[2] === 0xff;
        if (!jpeg) return json({ error: "The picture must be a JPEG." }, 400);
        if (picture.length > MAX_PICTURE) return json({ error: "The picture is too large." }, 413);
    }

    // flood limit, by a scrambled form of the sender's internet address that changes every day
    const day = new Date().toISOString().slice(0, 10);
    const ip = request.headers.get("cf-connecting-ip") || "unknown";
    const key = await sha256(day + "|" + ip + "|" + (env.ADMIN_TOKEN || ""));
    const hourAgo = Date.now() - 3600000;
    const recent = await env.DB.prepare("SELECT COUNT(*) AS n FROM limits WHERE key = ? AND at > ?").bind(key, hourAgo).first();
    if (recent && recent.n >= PER_HOUR) return json({ error: "Too many reports for now. Please try again in an hour." }, 429);

    const existing = await env.DB.prepare("SELECT id FROM reports WHERE id = ?").bind(id).first();
    if (existing) return json({ ok: true, id });            // already stored: the app sent it again

    const statements = [
        env.DB.prepare(`INSERT INTO reports (id, created, kind, message, contact, platform, version, os, device, details, log, has_picture)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`)
            .bind(id, new Date().toISOString(), kind, message, contact || null, clip(r.platform, 40), clip(r.version, 60),
                  clip(r.os, 80), clip(r.device, 80), clip(r.details, 4000), clip(r.log, 40000), picture ? 1 : 0),
        env.DB.prepare("INSERT INTO limits (key, at) VALUES (?, ?)").bind(key, Date.now()),
    ];
    if (picture) statements.push(env.DB.prepare("INSERT INTO pictures (report_id, data) VALUES (?, ?)").bind(id, picture));
    await env.DB.batch(statements);
    return json({ ok: true, id }, 201);
}

// MARK: reading (owner only)

async function list(request, env, url) {
    if (!(await isOwner(request, env))) return json({ error: "Not allowed." }, 401);
    const since = url.searchParams.get("since") || "1970-01-01";
    const status = url.searchParams.get("status");
    const limit = Math.min(Math.max(Number(url.searchParams.get("limit") || "200"), 1), 500);
    let q = "SELECT id, created, kind, message, contact, platform, version, os, device, details, log, has_picture, status FROM reports WHERE created >= ?";
    const args = [since];
    if (status && STATUSES.has(status)) { q += " AND status = ?"; args.push(status); }
    q += " ORDER BY created DESC LIMIT ?";
    args.push(limit);
    const rows = await env.DB.prepare(q).bind(...args).all();
    return json({ reports: rows.results || [] });
}

async function picture(request, env, id) {
    if (!(await isOwner(request, env))) return json({ error: "Not allowed." }, 401);
    const row = await env.DB.prepare("SELECT data FROM pictures WHERE report_id = ?").bind(id).first();
    if (!row) return text("Not found", 404);
    return new Response(new Uint8Array(row.data), { headers: { "content-type": "image/jpeg", "cache-control": "private, no-store" } });
}

async function setStatus(request, env, id) {
    if (!(await isOwner(request, env))) return json({ error: "Not allowed." }, 401);
    let r;
    try { r = await request.json(); } catch { return json({ error: "Couldn't read that." }, 400); }
    if (!STATUSES.has(r.status)) return json({ error: "Unknown status." }, 400);
    await env.DB.prepare("UPDATE reports SET status = ? WHERE id = ?").bind(r.status, id).run();
    return json({ ok: true });
}

async function isOwner(request, env) {
    const header = request.headers.get("authorization") || "";
    const given = header.startsWith("Bearer ") ? header.slice(7) : "";
    const expected = env.ADMIN_TOKEN || "";
    if (!given || !expected) return false;
    // compare scrambled forms, so the time taken says nothing about the key
    const [a, b] = await Promise.all([sha256(given), sha256(expected)]);
    let diff = 0;
    for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
    return diff === 0;
}

// MARK: helpers

function clip(value, max) {
    if (value === undefined || value === null) return "";
    return String(value).slice(0, max);
}

async function sha256(s) {
    const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
    return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

const SECURITY = {
    "x-content-type-options": "nosniff",
    "referrer-policy": "no-referrer",
    "x-frame-options": "DENY",
};

function json(data, status = 200) {
    return new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json; charset=utf-8", ...SECURITY } });
}

function text(s, status = 200) {
    return new Response(s, { status, headers: { "content-type": "text/plain; charset=utf-8", ...SECURITY } });
}

// MARK: the owner's page

function adminPage() {
    const csp = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src blob:; connect-src 'self'; base-uri 'none'; form-action 'none'";
    return new Response(ADMIN_HTML, {
        headers: { "content-type": "text/html; charset=utf-8", "content-security-policy": csp, "cache-control": "no-store", ...SECURITY },
    });
}

// Everything from reports is shown with textContent, never as HTML.
const ADMIN_HTML = `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><title>Clean Page feedback</title>
<style>
  :root { color-scheme: light dark; --line: #8884; --muted: #888; --accent: #1f6feb; }
  body { font: 15px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", Ubuntu, sans-serif; margin: 0 auto; max-width: 860px; padding: 24px 18px 60px; }
  h1 { font-size: 22px; margin: 0 0 14px; }
  .bar { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; margin-bottom: 16px; }
  button, select, input { font: inherit; padding: 6px 12px; border-radius: 8px; border: 1px solid var(--line); background: transparent; color: inherit; }
  button.primary { background: var(--accent); color: white; border-color: var(--accent); }
  .card { border: 1px solid var(--line); border-radius: 12px; padding: 14px 16px; margin-bottom: 12px; }
  .meta { color: var(--muted); font-size: 13px; }
  .kind { display: inline-block; font-size: 12px; font-weight: 600; text-transform: uppercase; letter-spacing: .04em; padding: 2px 8px; border-radius: 999px; border: 1px solid var(--line); margin-right: 6px; }
  .message { white-space: pre-wrap; margin: 8px 0; }
  details { margin-top: 6px; } pre { white-space: pre-wrap; font-size: 12px; background: #8881; padding: 8px; border-radius: 8px; }
  img { max-width: 100%; border-radius: 8px; margin-top: 8px; }
  .done { opacity: .55; }
  #login { max-width: 420px; }
</style></head><body>
<h1>Clean Page feedback</h1>
<div id="login" hidden>
  <p>Paste your feedback key. It's in your Mac's Keychain as "Clean Page feedback key".</p>
  <div class="bar"><input id="key" type="password" autocomplete="off" style="flex:1" placeholder="Feedback key">
  <button class="primary" id="go">Open</button></div>
  <label class="meta"><input type="checkbox" id="remember" checked> Remember on this computer</label>
</div>
<div id="main" hidden>
  <div class="bar">
    <select id="filter"><option value="">All</option><option value="new" selected>New</option><option value="seen">Seen</option><option value="done">Done</option></select>
    <button id="refresh">Refresh</button><span class="meta" id="count"></span><span style="flex:1"></span><button id="forget">Forget key</button>
  </div>
  <div id="list"></div>
</div>
<script>
const $ = (id) => document.getElementById(id);
let key = "";
try { key = localStorage.getItem("cpKey") || sessionStorage.getItem("cpKey") || ""; } catch (e) {}
function show() { $("login").hidden = !!key; $("main").hidden = !key; if (key) load(); }
$("go").onclick = () => {
  key = $("key").value.trim(); $("key").value = "";
  try { ($("remember").checked ? localStorage : sessionStorage).setItem("cpKey", key); } catch (e) {}
  show();
};
$("forget").onclick = () => { try { localStorage.removeItem("cpKey"); sessionStorage.removeItem("cpKey"); } catch (e) {} key = ""; show(); };
$("refresh").onclick = () => load();
$("filter").onchange = () => load();
async function api(path, options) {
  const r = await fetch(path, Object.assign({ headers: { authorization: "Bearer " + key, "content-type": "application/json" } }, options || {}));
  if (r.status === 401) { key = ""; try { localStorage.removeItem("cpKey"); } catch (e) {} show(); throw new Error("key"); }
  return r;
}
function el(tag, cls, text) { const e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; }
async function load() {
  const status = $("filter").value;
  const r = await api("/v1/reports" + (status ? "?status=" + status : ""));
  const data = await r.json();
  const list = $("list"); list.textContent = "";
  $("count").textContent = data.reports.length + (data.reports.length === 1 ? " report" : " reports");
  for (const rep of data.reports) {
    const card = el("div", "card" + (rep.status === "done" ? " done" : ""));
    const head = el("div");
    head.append(el("span", "kind", rep.kind));
    head.append(el("span", "meta", new Date(rep.created).toLocaleString() + " · " + [rep.platform, rep.version, rep.os, rep.device].filter(Boolean).join(" · ")));
    card.append(head);
    card.append(el("div", "message", rep.message));
    if (rep.contact) card.append(el("div", "meta", "Reply to: " + rep.contact));
    if (rep.details) { const d = el("details"); d.append(el("summary", "meta", "Details")); d.append(el("pre", "", rep.details)); card.append(d); }
    if (rep.log) { const d = el("details"); d.append(el("summary", "meta", "Problem log")); d.append(el("pre", "", rep.log)); card.append(d); }
    if (rep.has_picture) {
      const b = el("button", "", "Show picture"); const wrap = el("div"); wrap.append(b); card.append(wrap);
      b.onclick = async () => { const p = await api("/v1/reports/" + rep.id + "/picture"); const img = el("img"); img.src = URL.createObjectURL(await p.blob()); b.replaceWith(img); };
    }
    const bar = el("div", "bar"); bar.style.marginTop = "10px"; bar.style.marginBottom = "0";
    for (const s of ["new", "seen", "done"]) {
      const b = el("button", s === rep.status ? "primary" : "", s === "new" ? "New" : s === "seen" ? "Seen" : "Done");
      b.onclick = async () => { await api("/v1/reports/" + rep.id + "/status", { method: "POST", body: JSON.stringify({ status: s }) }); load(); };
      bar.append(b);
    }
    card.append(bar);
    list.append(card);
  }
}
show();
</script></body></html>`;
