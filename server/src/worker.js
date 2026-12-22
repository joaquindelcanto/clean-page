// Clean Page feedback server (Dec 21, 2026). Runs on Cloudflare Workers with a D1 database, both in the owner's
// Cloudflare account. No libraries.
//
//   POST /v1/reports            a report from the app (anyone; checked, size-limited, flood-limited)
//   GET  /v1/reports            the reports, newest first (owner or reader: Authorization: Bearer <key>)
//   GET  /v1/reports/<id>/picture/<kind>   a report's picture: original, cleaned or transparent (owner or reader)
//   POST /v1/reports/<id>/status    {"status": "new" | "seen" | "done"} (owner or Claude)
//   POST /v1/reports/<id>/notes     {"text": "...", "images": [base64, ...]}: a note on what was done about it,
//                                   with up to four pictures (owner or Claude)
//   GET  /v1/reports/<id>/notes/<n>/images/<k>   a note's picture (owner or Claude)
//   DELETE /v1/reports/<id>/notes/<n>   removes a note (owner only)
//   POST /v1/reports/<id>/replied   {"replied": true | false}: whether the owner has replied to the sender (owner or Claude)
//   GET  /admin                 a page for reading reports in a browser (asks for the owner's key)
//
// ADMIN_TOKEN (the owner's key) and READ_TOKEN (Claude's key, used from the owner's Mac: it can read reports, set
// their status, add notes and mark them replied, but not remove anything) are Worker secrets set by the deploy
// workflow from GitHub's encrypted secrets; they are never in the code.

const KINDS = new Set(["bug", "idea", "question", "other"]);
const STATUSES = new Set(["new", "seen", "done"]);
const MAX_BODY = 8 * 1024 * 1024;          // the whole request (three pictures, as base64)
const MAX_PICTURE = 1900000;               // each picture, after decoding (a D1 row holds at most 2,000,000 bytes)
const PICTURE_KINDS = { original: "image/jpeg", cleaned: "image/jpeg", transparent: "image/png" };
const PER_HOUR = 20;                       // reports from one sender in an hour

export default {
    async fetch(request, env) {
        const url = new URL(request.url);
        const path = url.pathname.replace(/\/+$/, "") || "/";
        try {
            if (path === "/v1/reports" && request.method === "POST") return await receive(request, env);
            if (path === "/v1/reports" && request.method === "GET") return await list(request, env, url);
            let m = path.match(/^\/v1\/reports\/([0-9a-fA-F-]{36})\/picture(?:\/(original|cleaned|transparent))?$/);
            if (m && request.method === "GET") return await picture(request, env, m[1].toLowerCase(), m[2] || "original");
            m = path.match(/^\/v1\/reports\/([0-9a-fA-F-]{36})\/status$/);
            if (m && request.method === "POST") return await setStatus(request, env, m[1].toLowerCase());
            m = path.match(/^\/v1\/reports\/([0-9a-fA-F-]{36})\/notes$/);
            if (m && request.method === "POST") return await addNote(request, env, m[1].toLowerCase());
            m = path.match(/^\/v1\/reports\/([0-9a-fA-F-]{36})\/notes\/(\d+)$/);
            if (m && request.method === "DELETE") return await removeNote(request, env, m[1].toLowerCase(), Number(m[2]));
            m = path.match(/^\/v1\/reports\/([0-9a-fA-F-]{36})\/notes\/(\d+)\/images\/(\d+)$/);
            if (m && request.method === "GET") return await noteImage(request, env, m[1].toLowerCase(), Number(m[2]), Number(m[3]));
            m = path.match(/^\/v1\/reports\/([0-9a-fA-F-]{36})\/replied$/);
            if (m && request.method === "POST") return await setReplied(request, env, m[1].toLowerCase());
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

    // pictures: {original, cleaned, transparent} as base64; an older app sends one "picture" (the original)
    const given = Object.assign({}, typeof r.pictures === "object" && r.pictures ? r.pictures : {});
    if (r.picture && !given.original) given.original = r.picture;
    const pictures = [];
    for (const [kind, type] of Object.entries(PICTURE_KINDS)) {
        if (!given[kind]) continue;
        let bytes;
        try { bytes = Uint8Array.from(atob(String(given[kind])), (c) => c.charCodeAt(0)); }
        catch { return json({ error: "A picture couldn't be read." }, 400); }
        const jpeg = bytes.length > 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
        const png = bytes.length > 8 && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47;
        if (type === "image/jpeg" ? !jpeg : !png) return json({ error: "A picture isn't the expected kind of file." }, 400);
        if (bytes.length > MAX_PICTURE) return json({ error: "A picture is too large." }, 413);
        pictures.push({ kind, type, bytes });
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
                  clip(r.os, 80), clip(r.device, 80), clip(r.details, 8000), clip(r.log, 40000), pictures.length > 0 ? 1 : 0),
        env.DB.prepare("INSERT INTO limits (key, at) VALUES (?, ?)").bind(key, Date.now()),
    ];
    for (const p of pictures) {
        statements.push(env.DB.prepare("INSERT INTO attachments (report_id, kind, type, data) VALUES (?, ?, ?, ?)").bind(id, p.kind, p.type, p.bytes));
    }
    await env.DB.batch(statements);
    return json({ ok: true, id }, 201);
}

// MARK: reading (owner only)

async function list(request, env, url) {
    if (!(await isOwner(request, env, true))) return json({ error: "Not allowed." }, 401);
    const since = url.searchParams.get("since") || "1970-01-01";
    const status = url.searchParams.get("status");
    const limit = Math.min(Math.max(Number(url.searchParams.get("limit") || "200"), 1), 500);
    let q = "SELECT id, created, kind, message, contact, platform, version, os, device, details, log, has_picture, status, replied, " +
            "(SELECT group_concat(kind) FROM attachments WHERE report_id = reports.id) AS pictures, " +
            "(SELECT json_group_array(json_object('id', n.id, 'created', n.created, 'author', n.author, 'text', n.text, " +
            "  'images', json((SELECT json_group_array(i.id) FROM note_images i WHERE i.note_id = n.id)))) " +
            " FROM (SELECT * FROM notes WHERE report_id = reports.id ORDER BY created, id) n) AS notes FROM reports WHERE created >= ?";
    const args = [since];
    if (status && STATUSES.has(status)) { q += " AND status = ?"; args.push(status); }
    if (url.searchParams.get("reply") === "needed") q += " AND contact != '' AND replied IS NULL";
    q += " ORDER BY created DESC LIMIT ?";
    args.push(limit);
    const rows = (await env.DB.prepare(q).bind(...args).all()).results || [];
    for (const r of rows) { try { r.notes = JSON.parse(r.notes || "[]"); } catch { r.notes = []; } }
    return json({ reports: rows });
}

async function picture(request, env, id, kind) {
    if (!(await isOwner(request, env, true))) return json({ error: "Not allowed." }, 401);
    const row = await env.DB.prepare("SELECT type, data FROM attachments WHERE report_id = ? AND kind = ?").bind(id, kind).first();
    if (!row) return text("Not found", 404);
    return new Response(new Uint8Array(row.data), { headers: { "content-type": row.type, "cache-control": "private, no-store" } });
}

async function setStatus(request, env, id) {
    if (!(await isOwner(request, env, true))) return json({ error: "Not allowed." }, 401);
    const r = await body(request);
    if (!r || !STATUSES.has(r.status)) return json({ error: "Unknown status." }, 400);
    const done = await env.DB.prepare("UPDATE reports SET status = ? WHERE id = ?").bind(r.status, id).run();
    if (!done.meta || !done.meta.changes) return json({ error: "No such report." }, 404);
    return json({ ok: true });
}

// MARK: keeping track (owner or Claude)

async function addNote(request, env, id) {
    const who = await keyOf(request, env);
    if (!who) return json({ error: "Not allowed." }, 401);
    const r = await body(request, MAX_BODY);
    const text = r && typeof r.text === "string" ? r.text.trim().slice(0, 4000) : "";
    if (!text) return json({ error: "A note needs some text." }, 400);
    const images = [];
    for (const given of Array.isArray(r.images) ? r.images.slice(0, 5) : []) {
        const p = decodePicture(given);
        if (p.error) return json({ error: p.error }, 400);
        images.push(p);
    }
    if (images.length > 4) return json({ error: "A note can have at most four pictures." }, 400);
    if (!(await env.DB.prepare("SELECT 1 FROM reports WHERE id = ?").bind(id).first())) return json({ error: "No such report." }, 404);
    const count = await env.DB.prepare("SELECT count(*) AS n FROM notes WHERE report_id = ?").bind(id).first();
    if (count && count.n >= 100) return json({ error: "That report has as many notes as it can hold." }, 400);
    const added = await env.DB.prepare("INSERT INTO notes (report_id, created, author, text) VALUES (?, ?, ?, ?)")
        .bind(id, new Date().toISOString(), who, text).run();
    const note = added.meta && added.meta.last_row_id;
    if (images.length && note) {
        await env.DB.batch(images.map((p) => env.DB.prepare("INSERT INTO note_images (note_id, report_id, type, data) VALUES (?, ?, ?, ?)")
            .bind(note, id, p.type, p.bytes)));
    }
    return json({ ok: true, note });
}

async function noteImage(request, env, id, note, image) {
    if (!(await isOwner(request, env, true))) return json({ error: "Not allowed." }, 401);
    const row = await env.DB.prepare("SELECT type, data FROM note_images WHERE id = ? AND note_id = ? AND report_id = ?").bind(image, note, id).first();
    if (!row) return text("Not found", 404);
    return new Response(new Uint8Array(row.data), { headers: { "content-type": row.type, "cache-control": "private, no-store" } });
}

/// A JPEG or PNG sent as base64: {type, bytes}, or {error}.
function decodePicture(given) {
    let bytes;
    try { bytes = Uint8Array.from(atob(String(given)), (c) => c.charCodeAt(0)); } catch { return { error: "A picture couldn't be read." }; }
    const jpeg = bytes.length > 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
    const png = bytes.length > 8 && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47;
    if (!jpeg && !png) return { error: "A picture must be a JPEG or PNG." };
    if (bytes.length > MAX_PICTURE) return { error: "A picture is too large (at most 1.9 MB)." };
    return { type: jpeg ? "image/jpeg" : "image/png", bytes };
}

async function removeNote(request, env, id, note) {
    if (!(await isOwner(request, env))) return json({ error: "Not allowed." }, 401);
    await env.DB.batch([
        env.DB.prepare("DELETE FROM note_images WHERE note_id = ? AND report_id = ?").bind(note, id),
        env.DB.prepare("DELETE FROM notes WHERE id = ? AND report_id = ?").bind(note, id),
    ]);
    return json({ ok: true });
}

async function setReplied(request, env, id) {
    if (!(await isOwner(request, env, true))) return json({ error: "Not allowed." }, 401);
    const r = await body(request);
    if (!r || typeof r.replied !== "boolean") return json({ error: "Say replied: true or false." }, 400);
    const done = await env.DB.prepare("UPDATE reports SET replied = ? WHERE id = ?").bind(r.replied ? new Date().toISOString() : null, id).run();
    if (!done.meta || !done.meta.changes) return json({ error: "No such report." }, 404);
    return json({ ok: true });
}

async function body(request, max = 20000) {
    const length = Number(request.headers.get("content-length") || "0");
    if (length > max) return null;
    const t = await request.text();
    if (t.length > max) return null;
    try { return JSON.parse(t); } catch { return null; }
}

/// The owner's key; with `claude`, Claude's key too (it can read reports, set status, add notes and mark them
/// replied; nothing else).
async function isOwner(request, env, claude = false) {
    const who = await keyOf(request, env);
    return who === "owner" || (claude && who === "claude");
}

/// Whose key the request carries: "owner", "claude" or "".
async function keyOf(request, env) {
    const header = request.headers.get("authorization") || "";
    const given = header.startsWith("Bearer ") ? header.slice(7) : "";
    if (!given) return "";
    if (await same(given, env.ADMIN_TOKEN)) return "owner";
    if (await same(given, env.READ_TOKEN)) return "claude";
    return "";
}

// compares scrambled forms, so the time taken says nothing about the key
async function same(given, expected) {
    if (!expected) return false;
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
  .pics { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; margin-top: 10px; }
  .pics figure { margin: 0; } .pics figcaption { font-size: 12px; color: var(--muted); margin-top: 4px; text-align: center; }
  .pics img { width: 100%; border-radius: 6px; display: block; cursor: zoom-in; }
  .checker { background: repeating-conic-gradient(#ccc 0% 25%, #fff 0% 50%) 0 0 / 16px 16px; border-radius: 6px; }
  body { max-width: 1100px; }
  .notes { margin-top: 10px; border-top: 1px solid var(--line); padding-top: 8px; }
  .note { display: flex; gap: 8px; align-items: flex-start; margin: 4px 0; }
  .note .who { font-size: 12px; font-weight: 600; color: var(--muted); white-space: nowrap; padding-top: 1px; }
  .note .text { white-space: pre-wrap; flex: 1; }
  .note button { padding: 0 8px; font-size: 12px; }
  textarea { font: inherit; width: 100%; box-sizing: border-box; min-height: 54px; padding: 6px 10px; border-radius: 8px; border: 1px solid var(--line); background: transparent; color: inherit; }
  .replied { font-size: 14px; display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin-top: 4px; }
  .replied button { padding: 3px 10px; font-size: 13px; }
  .needs { color: #d97706; font-weight: 600; }
  .noteimgs { display: flex; gap: 8px; flex-wrap: wrap; margin: 4px 0 6px; }
  .noteimgs img { max-height: 160px; max-width: 100%; border-radius: 6px; cursor: zoom-in; border: 1px solid var(--line); }
  .hint { font-size: 12px; color: var(--muted); }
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
    <select id="filter"><option value="">All</option><option value="new" selected>New</option><option value="seen">Seen</option><option value="done">Done</option><option value="reply">Needs a reply</option></select>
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
  const r = await api("/v1/reports" + (status === "reply" ? "?reply=needed" : status ? "?status=" + status : ""));
  const data = await r.json();
  const list = $("list"); list.textContent = "";
  $("count").textContent = data.reports.length + (data.reports.length === 1 ? " report" : " reports");
  for (const rep of data.reports) {
    const card = el("div", "card");      // (Done reports used to be dimmed; the owner asked for them at full strength, Dec 22)
    const head = el("div");
    head.append(el("span", "kind", rep.kind));
    head.append(el("span", "meta", new Date(rep.created).toLocaleString() + " · " + [rep.platform, rep.version, rep.os, rep.device].filter(Boolean).join(" · ")));
    card.append(head);
    card.append(el("div", "message", rep.message));
    if (rep.contact) {
      // whether the owner has replied to the person who sent it
      const line = el("div", "replied");
      const mark = async (replied) => { await api("/v1/reports/" + rep.id + "/replied", { method: "POST", body: JSON.stringify({ replied }) }); load(); };
      if (rep.replied) {
        line.append(el("span", "", "✓ Replied to " + rep.contact + " · " + new Date(rep.replied).toLocaleDateString()));
        const undo = el("button", "", "Mark as Not Replied");
        undo.onclick = () => { if (confirm("Mark this report as not replied yet?")) mark(false); };
        line.append(undo);
      } else {
        line.append(el("span", "", "Reply to: " + rep.contact));
        if (rep.status === "done") line.append(el("span", "needs", "· needs a reply"));
        const write = el("button", "primary", "Write Email");
        write.title = "Start an email to " + rep.contact + " with what they sent and the notes";
        write.onclick = () => { window.location.href = mailto(rep); };
        line.append(write);
        const b = el("button", "", "Mark as Replied");
        b.onclick = () => { if (confirm("Mark as replied to " + rep.contact + "?")) mark(true); };
        line.append(b);
      }
      card.append(line);
      if (!rep.replied && (rep.notes || []).some((n) => (n.images || []).length))
        card.append(el("div", "hint", "Emails can't carry pictures by themselves: drag the pictures from the notes below into the email."));
    } else {
      card.append(el("div", "meta", "No email given, so no reply needed."));
    }
    if (rep.details) { const d = el("details"); d.append(el("summary", "meta", "Details")); d.append(el("pre", "", rep.details)); card.append(d); }
    if (rep.log) { const d = el("details"); d.append(el("summary", "meta", "Problem log")); d.append(el("pre", "", rep.log)); card.append(d); }
    const kinds = (rep.pictures || "").split(",").filter(Boolean);
    if (kinds.length) {
      // the photo as shown in the app, the cleaned picture and the transparent one, side by side
      const grid = el("div", "pics");
      const order = ["original", "cleaned", "transparent"], names = { original: "Original", cleaned: "Cleaned", transparent: "Transparent" };
      for (const k of order) {
        if (!kinds.includes(k)) continue;
        const fig = el("figure"), holder = el("div", k === "transparent" ? "checker" : ""), img = el("img");
        holder.append(img); fig.append(holder); fig.append(el("figcaption", "", names[k])); grid.append(fig);
        api("/v1/reports/" + rep.id + "/picture/" + k).then(async (p) => {
          img.src = URL.createObjectURL(await p.blob());
          img.onclick = () => window.open(img.src, "_blank");
        });
      }
      card.append(grid);
    }
    const bar = el("div", "bar"); bar.style.marginTop = "10px"; bar.style.marginBottom = "0";
    for (const s of ["new", "seen", "done"]) {
      const b = el("button", s === rep.status ? "primary" : "", s === "new" ? "New" : s === "seen" ? "Seen" : "Done");
      b.onclick = async () => { await api("/v1/reports/" + rep.id + "/status", { method: "POST", body: JSON.stringify({ status: s }) }); load(); };
      bar.append(b);
    }
    card.append(bar);
    // notes: what was done about it, by the owner ("You") or Claude
    const notes = el("div", "notes");
    notes.append(el("div", "meta", "Notes"));
    for (const n of rep.notes || []) {
      const row = el("div", "note");
      row.append(el("span", "who", (n.author === "claude" ? "Claude" : "You") + " · " + new Date(n.created).toLocaleDateString()));
      row.append(el("span", "text", n.text));
      const x = el("button", "", "Remove"); x.title = "Remove this note";
      x.onclick = async () => { if (confirm("Remove this note?")) { await api("/v1/reports/" + rep.id + "/notes/" + n.id, { method: "DELETE" }); load(); } };
      row.append(x);
      notes.append(row);
      if ((n.images || []).length) {
        // pictures with the note; drag one into an email to send it
        const imgs = el("div", "noteimgs");
        for (const k of n.images) {
          const img = el("img"); img.alt = "Picture with the note"; imgs.append(img);
          api("/v1/reports/" + rep.id + "/notes/" + n.id + "/images/" + k).then(async (p) => {
            img.src = URL.createObjectURL(await p.blob());
            img.onclick = () => window.open(img.src, "_blank");
          });
        }
        notes.append(imgs);
      }
    }
    const area = el("textarea"); area.placeholder = "Add a note: what was done, what's left, what you told them…";
    const add = el("button", "primary", "Add Note"); add.style.marginTop = "6px";
    add.onclick = async () => {
      const t = area.value.trim(); if (!t) return;
      await api("/v1/reports/" + rep.id + "/notes", { method: "POST", body: JSON.stringify({ text: t }) }); load();
    };
    notes.append(area, add);
    card.append(notes);
    list.append(card);
  }
}
// a new email in the default mail program: to the sender, with what they sent and the notes, to write a reply from
function mailto(rep) {
  const when = new Date(rep.created).toLocaleDateString(undefined, { year: "numeric", month: "long", day: "numeric" });
  const kinds = { bug: "problem", idea: "idea", question: "question", other: "message" };
  const lines = ["Hi,", "", "Thank you for writing to us about Clean Page.", "", "", ""];
  lines.push("---", "What you sent on " + when + (rep.version ? " (Clean Page " + rep.version + (rep.platform ? ", " + rep.platform : "") + ")" : "") + ":", "");
  for (const l of String(rep.message).split("\\n")) lines.push("> " + l);
  const notes = rep.notes || [];
  if (notes.length) {
    lines.push("", "Notes (for writing the reply; remove before sending):");
    for (const n of notes) lines.push("- " + n.text + ((n.images || []).length ? " [" + n.images.length + (n.images.length === 1 ? " picture" : " pictures") + " on the reports page]" : ""));
  }
  let body = lines.join("\\n");
  if (body.length > 6000) body = body.slice(0, 6000) + "…";
  const subject = "Your Clean Page " + (kinds[rep.kind] || "message");
  return "mailto:" + encodeURIComponent(rep.contact).replace("%40", "@") + "?subject=" + encodeURIComponent(subject) + "&body=" + encodeURIComponent(body);
}
show();
</script></body></html>`;
