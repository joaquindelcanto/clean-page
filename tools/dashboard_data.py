#!/usr/bin/env python3
"""Collects the state of Clean Page's builds for the "Clean Page builds" dashboard.

Reads only public information from GitHub (releases, Actions runs and their logs) and the git history,
using the `gh` command, and writes three JSON files into the folder given as the first argument:
  platforms.json  one row per platform: current version, its state, the latest build check, upcoming changes
  builds.json     every build per platform (releases, TestFlight uploads, builds under way), newest first,
                  plus a "Next build" row for each app with changes that no build has picked up yet
  changes.json    the changes in each build, and the upcoming ones, per platform
  refresh.json    when this data was collected and when the next scheduled refresh is due (every 3 hours)
  release.json    the next desktop release: version, notes (from docs/NEXT-RELEASE.md) and a link that opens
                  GitHub's new-release form already filled in, for the owner to review and publish
Run it from the repository folder:  python3 tools/dashboard_data.py /tmp/dash
"""
import json, os, re, subprocess, sys, urllib.parse
from datetime import datetime, timedelta, timezone

REPO = "joaquindelcanto/clean-page"
# The scheduled task "Refresh the Clean Page builds dashboard" runs at minute 34 of every third hour, Austin time
# (12:34, 3:34, 6:34 and 9:34, morning and evening). Change these if its schedule changes.
REFRESH_HOURS = 3
REFRESH_MINUTE = 34
REFRESH_TZ = "America/Chicago"
PLATFORMS = ["Mac", "Windows", "Ubuntu", "iPhone & iPad"]
CHANNEL = {"Mac": "GitHub release (.dmg), in-app updates", "Windows": "GitHub release (.zip)",
           "Ubuntu": "GitHub release (.deb)", "iPhone & iPad": "TestFlight"}
CHECK = {"Mac": ("build.yml", None), "Windows": ("desktop.yml", "windows"),
         "Ubuntu": ("desktop.yml", "ubuntu"), "iPhone & iPad": ("ios.yml", None)}
RELEASE_JOB = {"Mac": "mac", "Windows": "windows", "Ubuntu": "ubuntu"}
ASSET = {"Mac": "Clean-Page.dmg", "Windows": "Clean-Page-Windows.zip", "Ubuntu": "Clean-Page-Ubuntu-amd64.deb"}


def gh(path):
    return json.loads(subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True).stdout)


def gh_text(path):
    r = subprocess.run(["gh", "api", path], capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else ""


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout


def platforms_for(files):
    """Which apps a commit changes, from the files it touches (documentation and build scripts count for none)."""
    hit = set()
    for f in files:
        if f.startswith("Core/") or f.startswith("macOS/Resources/"):
            hit.update(PLATFORMS)
        elif f.startswith("Shared/"):
            hit.update(["Mac", "iPhone & iPad"])
        elif f.startswith("macOS/") and not f.endswith(".command"):
            hit.add("Mac")
        elif f.startswith("desktop/CleanPage.Shared/"):
            hit.update(["Windows", "Ubuntu"])
        elif f.startswith(("desktop/CleanPage.Windows/", "desktop/windows/")):
            hit.add("Windows")
        elif f.startswith(("desktop/CleanPage.Linux/", "desktop/linux/")):
            hit.add("Ubuntu")
        elif f.startswith("iOS/") and not f.endswith(".command"):
            hit.add("iPhone & iPad")
    return hit


def commits(rev_range):
    """(sha, date, title, platforms) for each commit in a range, oldest first."""
    out = git("log", "--reverse", "--format=%x1e%H%x1f%cI%x1f%s", "--name-only", rev_range)
    result = []
    for block in out.split("\x1e")[1:]:
        head, _, names = block.partition("\n")
        sha, date, title = head.split("\x1f")
        result.append((sha, date, title, platforms_for([n for n in names.split("\n") if n.strip()])))
    return result


def testflight_label(sha, run_number):
    """The number TestFlight shows, worked out the way ios-release.yml makes it: version (commits.run)."""
    try:
        spec = git("show", f"{sha}:iOS/project.yml")
        m = re.search(r"MARKETING_VERSION:\s*\"?([\d.]+)", spec)
        version = m.group(1) if m else "?"
        return f"{version} ({git('rev-list', '--count', sha).strip()}.{run_number})"
    except subprocess.CalledProcessError:
        return f"run {run_number}"


def state_of(run):
    if run is None:
        return "None yet"
    if run.get("status") != "completed":
        return "Building"
    return {"success": "Passed", "failure": "Failed", "cancelled": "Cancelled"}.get(run.get("conclusion"), run.get("conclusion") or "Unknown")


def main(out):
    os.makedirs(out, exist_ok=True)
    platform_rows, build_rows, change_rows = [], [], []

    # releases (Mac, Windows, Ubuntu), oldest first
    releases = sorted(gh(f"repos/{REPO}/releases?per_page=30"), key=lambda r: r["published_at"] or "")
    release_runs = gh(f"repos/{REPO}/actions/workflows/release.yml/runs?per_page=30").get("workflow_runs", [])
    published = {p: [] for p in RELEASE_JOB}          # platform -> [(tag, date, url, state)]
    for rel in releases:
        tag = rel["tag_name"]
        assets = {a["name"] for a in rel.get("assets", [])}
        runs = [r for r in release_runs if r.get("head_branch") == tag or r.get("display_title", "").endswith(tag)]
        jobs = {}
        if runs:
            for j in gh(f"repos/{REPO}/actions/runs/{runs[0]['id']}/jobs").get("jobs", []):
                jobs[j["name"]] = j
        for p, job in RELEASE_JOB.items():
            j = jobs.get(job)
            if ASSET[p] in assets:
                state = "Published"
            elif j is not None:
                state = {"in_progress": "Building", "queued": "Building"}.get(j["status"], "Failed" if j.get("conclusion") == "failure" else "Not built")
            else:
                continue                                  # this release had no build for the platform
            published[p].append((tag, rel["published_at"], rel["html_url"], state))

    for p, rels in published.items():
        prev = None
        for tag, date, url, state in rels:
            label = tag.lstrip("v")
            rng = f"{prev}..{tag}" if prev else tag
            items = [c for c in commits(rng) if p in c[3]][-20:]
            build_rows.append({"platform": p, "build": label, "date": date, "state": state, "url": url, "changes": len(items),
                               "summary": "\n".join(t for _, _, t, _ in reversed(items))})
            for sha, cdate, title, _ in reversed(items):
                change_rows.append({"platform": p, "build": label, "date": cdate, "change": title, "commit": sha[:7],
                                    "url": f"https://github.com/{REPO}/commit/{sha}"})
            if state == "Published":
                prev = tag

    # TestFlight uploads (iPhone & iPad), oldest first
    tf_runs = sorted(gh(f"repos/{REPO}/actions/workflows/ios-release.yml/runs?per_page=50").get("workflow_runs", []),
                     key=lambda r: r["created_at"])
    prev_sha = picked_sha = None
    for run in tf_runs:
        state = state_of(run)
        label = testflight_label(run["head_sha"], run["run_number"])
        if state == "Building":
            state = "Building, then upload to TestFlight"
        if state == "Passed":
            jobs = gh(f"repos/{REPO}/actions/runs/{run['id']}/jobs").get("jobs", [])
            log = gh_text(f"repos/{REPO}/actions/jobs/{jobs[0]['id']}/logs") if jobs else ""
            m = re.search(r"Uploaded Clean Page (\S+) \(([\d.]+)\)", log)
            label = f"{m.group(1)} ({m.group(2)})" if m else label
            state = "Uploaded to TestFlight"
        rng = f"{prev_sha}..{run['head_sha']}" if prev_sha else run["head_sha"]
        items = [c for c in commits(rng) if "iPhone & iPad" in c[3]] if state != "Failed" else []
        build_rows.append({"platform": "iPhone & iPad", "build": label, "date": run["created_at"], "state": state,
                           "url": run["html_url"], "changes": len(items),
                           "summary": "\n".join(t for _, _, t, _ in reversed(items[-20:]))})
        for sha, cdate, title, _ in reversed(items[-20:]):
            change_rows.append({"platform": "iPhone & iPad", "build": label, "date": cdate, "change": title, "commit": sha[:7],
                                "url": f"https://github.com/{REPO}/commit/{sha}"})
        if state == "Uploaded to TestFlight":
            prev_sha = run["head_sha"]
        if state != "Failed" and state != "Cancelled":
            picked_sha = run["head_sha"]           # changes up to here are in a build, finished or under way

    # upcoming changes: on main since each platform's newest published build
    last_point = {p: next((t for t, _, _, s in reversed(r) if s == "Published"), None) for p, r in published.items()}
    last_point["iPhone & iPad"] = picked_sha
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    for p in PLATFORMS:
        start = last_point.get(p)
        items = [c for c in commits(f"{start}..origin/main" if start else "origin/main") if p in c[3]]
        for sha, cdate, title, _ in reversed(items):
            change_rows.append({"platform": p, "build": "Upcoming", "date": cdate, "change": title, "commit": sha[:7],
                                "url": f"https://github.com/{REPO}/commit/{sha}"})
        if items:
            build_rows.append({"platform": p, "build": "Next build", "date": now, "state": "Waiting for a build",
                               "url": f"https://github.com/{REPO}/commits/main", "changes": len(items),
                               "summary": "\n".join(t for _, _, t, _ in reversed(items[-20:]))})

    # one row per platform
    build_rows.sort(key=lambda r: r["date"], reverse=True)
    for i, p in enumerate(PLATFORMS):
        mine = [b for b in build_rows if b["platform"] == p]
        current = next((b for b in mine if b["state"] in ("Published", "Uploaded to TestFlight")), None)
        building = next((b for b in mine if b["state"].startswith("Building")), None)
        wf, job = CHECK[p]
        runs = gh(f"repos/{REPO}/actions/workflows/{wf}/runs?branch=main&per_page=1").get("workflow_runs", [])
        check, check_date, check_url = "None yet", None, None
        if runs:
            run = runs[0]
            check, check_date, check_url = state_of(run), run["updated_at"], run["html_url"]
            if job and run.get("status") == "completed":
                j = next((j for j in gh(f"repos/{REPO}/actions/runs/{run['id']}/jobs").get("jobs", []) if j["name"] == job), None)
                if j:
                    check = state_of(j)
        platform_rows.append({
            "platform": p, "order": i, "channel": CHANNEL[p],
            "current": current["build"] if current else "None yet",
            "currentDate": current["date"] if current else None,
            "currentUrl": current["url"] if current else None,
            "building": building["build"] if building else "",
            "check": check, "checkDate": check_date, "checkUrl": check_url,
            "upcoming": sum(1 for c in change_rows if c["platform"] == p and c["build"] == "Upcoming"),
            "upcomingList": "\n".join(c["change"] for c in change_rows if c["platform"] == p and c["build"] == "Upcoming"),
        })

    # the next desktop release, ready to review and publish
    release_rows = []
    notes_file = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs", "NEXT-RELEASE.md")
    if os.path.exists(notes_file):
        text = re.sub(r"<!--.*?-->", "", open(notes_file).read(), flags=re.S).strip()
        version, _, notes = text.partition("\n")
        version, notes = version.strip(), notes.strip()
        published = any(r["tag_name"] == "v" + version for r in releases)
        query = urllib.parse.urlencode({"tag": "v" + version, "target": "main", "title": "Clean Page " + version,
                                        "body": notes}, quote_via=urllib.parse.quote)
        release_rows.append({
            "version": version, "title": "Clean Page " + version, "notes": notes, "published": published,
            "waiting": sum(1 for c in change_rows if c["build"] == "Upcoming" and c["platform"] != "iPhone & iPad"),
            "url": f"https://github.com/{REPO}/releases/new?{query}",
        })

    code = open(__file__).read()
    meta = [{"label": "dashboard_data.py", "value": code, "type": "code", "lang": "python"},
            {"label": "Source", "value": f"GitHub repository {REPO}: releases, Actions runs and logs, git history"},
            {"label": "Collected", "value": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}]
    # when this was collected, and when the scheduled task (every REFRESH_HOURS) should next run
    now_dt = datetime.now(timezone.utc).replace(microsecond=0)
    from zoneinfo import ZoneInfo
    local = now_dt.astimezone(ZoneInfo(REFRESH_TZ)).replace(minute=REFRESH_MINUTE, second=0)
    nxt = local.replace(hour=local.hour - local.hour % REFRESH_HOURS)
    while nxt <= now_dt + timedelta(minutes=5):
        nxt += timedelta(hours=REFRESH_HOURS)
    refresh_rows = [{"refreshedAt": now_dt.strftime("%Y-%m-%dT%H:%M:%SZ"),
                     "nextAt": nxt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                     "everyHours": REFRESH_HOURS}]

    for name, rows in (("platforms", platform_rows), ("builds", build_rows), ("changes", change_rows),
                       ("release", release_rows), ("refresh", refresh_rows)):
        with open(os.path.join(out, name + ".json"), "w") as f:
            json.dump({"rows": rows, "meta": meta}, f, indent=1)
    print(len(platform_rows), "platforms,", len(build_rows), "builds,", len(change_rows), "changes")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "dashboard-data")
