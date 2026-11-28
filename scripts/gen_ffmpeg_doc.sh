#!/usr/bin/env bash
# Regenerate the searchable HTML of `ffmpeg -h full` served by the web
# UI at /ffmpeg_full.html (the RAG tab's "ffmpeg options" link).
#
# RULE (Dede, 2026-11-28): on EVERY new ffmpeg docker image fass adopts,
# re-run this script against that image and commit the result — the page
# must always describe the build the container actually carries.
#
#   scripts/gen_ffmpeg_doc.sh [IMAGE]
#
# IMAGE defaults to the current base (git-vca-cuda). The output lands in
# fass/static/ffmpeg_full.html — package data, so it rides into the
# image inside the wheel (the /static directory pattern).
set -euo pipefail
cd "$(dirname "$0")/.."

IMAGE="${1:-boris271142/ffmpeg-sm_75_120:git-vca-cuda}"
OUT="fass/static/ffmpeg_full.html"
RAW="$(mktemp)"
trap 'rm -f "$RAW" "$RAW.ver"' EXIT

command -v docker >/dev/null || { echo "docker is required (the page must come from the image itself)" >&2; exit 1; }

echo "reading ffmpeg -h full from $IMAGE ..."
docker run --rm --entrypoint ffmpeg "$IMAGE" -h full > "$RAW"
docker run --rm --entrypoint ffmpeg "$IMAGE" -version 2>/dev/null | head -1 > "$RAW.ver" || true
[ -s "$RAW" ] || { echo "empty help output — wrong image/entrypoint?" >&2; exit 1; }

IMG_TAG="$IMAGE" RAW_FILE="$RAW" VER_FILE="$RAW.ver" OUT_FILE="$OUT" \
        GEN_DATE="$(date -u +%Y-%m-%d)" \
python3 - <<'PYEOF'
import html, os, re, sys

raw = open(os.environ["RAW_FILE"], encoding="utf-8", errors="replace").read().splitlines()
ver = open(os.environ["VER_FILE"], encoding="utf-8", errors="replace").read().strip()
image, out, date = os.environ["IMG_TAG"], os.environ["OUT_FILE"], os.environ["GEN_DATE"]

# Sections: a section starts at a column-0 line ending in ':' ("vca AVOptions:",
# "Global options ...:", ...); everything before the first one is the preamble.
sections = []           # (title, [lines]) — title None = preamble
raw = [l for l in raw if l.strip() != "Exiting with exit code 0"]
for line in raw:
    if line and not line[0].isspace() and line.endswith(":"):
        sections.append((line[:-1], []))
    elif sections:
        sections[-1][1].append(line)
    else:
        if sections and sections[0][0] is None:
            sections[0][1].append(line)
        else:
            sections.insert(0, (None, [line]))

opts_rx = re.compile(r"^\s+-{1,2}[A-Za-z0-9_\-.:]+")   # option line for the count
n_opts = sum(1 for _, body in sections for l in body if opts_rx.match(l))

parts = []
anchors, i = [], 0
for title, body in sections:
    if title is None:
        continue
    i += 1
    sid = f"s{i}"
    anchors.append((sid, title))
    parts.append(
        f'<section id="{sid}" data-t="{html.escape(title.lower())}">'
        f'<h2>{html.escape(title)}</h2><pre>{html.escape(chr(10).join(body).rstrip())}</pre></section>\n')
pre_body = html.escape(chr(10).join(sections[0][1]).rstrip())

opts = "\n".join(
    f'<option value="#{sid}">{html.escape(t)}</option>' for sid, t in anchors)

page = """<!doctype html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ffmpeg options — full help (__DATE__)</title>
<style>
:root { --bg:#f9f9f9; --surface:#ffffff; --ink:#191919; --ink2:#666666;
        --border:rgba(11,11,11,.10); --head:#1b64be; --headink:#ffffff;
        --accent:#257de0; --code:#eef4fc; }
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) { --bg:#0b0b0b; --surface:#191919;
    --ink:#efefef; --ink2:#9c9c9c; --border:rgba(255,255,255,.10);
    --head:#2370cd; --headink:#ffffff; --accent:#338ced; --code:#17232f; } }
:root[data-theme="dark"] { --bg:#0b0b0b; --surface:#191919; --ink:#efefef;
  --ink2:#9c9c9c; --border:rgba(255,255,255,.10); --head:#2370cd;
  --headink:#ffffff; --accent:#338ced; --code:#17232f; }
body { margin:0; background:var(--bg); color:var(--ink);
  font:14px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif; }
header { position:sticky; top:0; z-index:2; background:var(--head);
  color:var(--headink); padding:10px 16px; display:flex; gap:12px;
  align-items:center; flex-wrap:wrap; }
header strong { font-size:16px; }
header .meta { font-size:12px; opacity:.85; }
header input, header select { font:inherit; padding:5px 8px; border-radius:6px;
  border:1px solid var(--border); background:var(--surface); color:var(--ink);
  min-width:180px; }
header .count { font-size:12px; opacity:.9; margin-left:auto; }
main { max-width:1080px; margin:0 auto; padding:16px; }
.intro { background:var(--surface); border:1px solid var(--border);
  border-radius:8px; padding:12px 16px; font-size:13px; color:var(--ink2); }
.intro code { background:var(--code); border-radius:4px; padding:1px 4px; }
section { background:var(--surface); border:1px solid var(--border);
  border-radius:8px; margin:10px 0; overflow:hidden; }
section h2 { margin:0; padding:8px 16px; font-size:14px; background:var(--code);
  border-bottom:1px solid var(--border); }
section pre { margin:0; padding:10px 16px; overflow-x:auto;
  font:12.5px/1.45 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;
  white-space:pre; }
section:target { outline:2px solid var(--accent); }
.nomatch { display:none; padding:24px; color:var(--ink2); text-align:center; }
</style></head><body>
<header>
  <strong>ffmpeg options</strong>
  <span class="meta">__VER__ — image <span class="mono">__IMG__</span> — generated __DATE__</span>
  <select id="jump" title="jump to a section"><option value="">jump to section…</option>
__OPTS__
  </select>
  <input id="q" type="search" placeholder="search options — e.g. lowpass" autocomplete="off">
  <span class="count" id="count"></span>
</header>
<main>
<div class="intro">This is <code>ffmpeg -h full</code> from the build fass runs
inside its container — __NSECT__ sections, about __NOPT__ documented options:
global, per-file and per-stream CLI options, and every option of every encoder,
decoder, muxer, demuxer, filter, bitstream filter and protocol the build ships
(including the fork's <code>vca</code> / <code>vca_cuda</code> complexity
filters). Regenerated with <code>scripts/gen_ffmpeg_doc.sh &lt;image&gt;</code>
on every new ffmpeg docker image.</div>
<div id="sections">
__SECTIONS__
</div>
<pre class="intro" id="preamble" style="white-space:pre-wrap">__PRE__</pre>
<div class="nomatch" id="nomatch">no section matches the search</div>
</main>
<script>
var secs = Array.prototype.slice.call(document.querySelectorAll("#sections > section"));
var q = document.getElementById("q"), count = document.getElementById("count");
var nomatch = document.getElementById("nomatch");
function apply() {
  var v = q.value.trim().toLowerCase(), n = 0;
  secs.forEach(function (s) {
    var hit = !v || s.getAttribute("data-t").indexOf(v) >= 0 ||
              (s.textContent.toLowerCase().indexOf(v) >= 0);
    s.style.display = hit ? "" : "none";
    if (hit) n++;
  });
  count.textContent = v ? n + " of " + secs.length + " sections" : "";
  nomatch.style.display = (v && n === 0) ? "block" : "none";
}
q.addEventListener("input", apply);
document.getElementById("jump").addEventListener("change", function () {
  if (this.value) window.location.hash = this.value.slice(1);
});
count.textContent = secs.length + " sections";
</script>
</body></html>
"""
page = (page.replace("__VER__", html.escape(ver) if ver else "ffmpeg (version line unavailable)")
            .replace("__IMG__", html.escape(image))
            .replace("__DATE__", date)
            .replace("__OPTS__", opts)
            .replace("__SECTIONS__", "".join(parts))
            .replace("__NSECT__", str(len(anchors)))
            .replace("__NOPT__", str(n_opts))
            .replace("__PRE__", pre_body))
open(out, "w", encoding="utf-8").write(page)
print(f"{out}: {len(anchors)} sections, ~{n_opts} option lines, {len(page)//1024} KiB")
PYEOF
echo "done — $OUT (commit it with the base-image bump)"
