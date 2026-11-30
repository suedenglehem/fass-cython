# fass — natural language → validated FFmpeg commands

`fass` turns a plain-English editing request into a **validated** FFmpeg
command — and, by default, stops there: it never executes. A parser
(deterministic rules by default, optional LLM) produces a strict, schema-bound
*edit plan*;
a deterministic planner and builder turn the plan into an argv array. The
model never produces shell — argv is the source of truth, and a POSIX
rendering is derived from it (`shlex.join`), never parsed back.

```
instruction ──> NLU (rules | llm) ──> EditPlan (strict schema)
                                      │
                    planner (remux vs re-encode, presets, warnings)
                                      │
                            builder ──> argv: list[str]
                                      │
                render_posix (shlex.join) — display/copy only
```

**Linux deployment, native Windows deployment.** The Docker stack (the
primary deployment) uses the NVIDIA runtime for the GPU path and
installs via `setup.sh` (Linux only). **`install.sh` is the one front
door for both deployments**: it asks which one you want — or takes every
setting from a file with `--config FILE` (all keys documented in
`install.yaml.example`) — and runs the right installer. The
**dockerless** option is Linux without Docker and without admin
rights: a self-contained CLI — its own Python, the static FFmpeg
release, sqlite — dropped entirely inside your user folder (Quick start
below; full details under **Dockerless CLI installer**). There is also a **native Windows
10 deployment** — no Docker, no WSL — with bundled FFmpeg 9.1-full +
TSDuck, set up by `windows\win-setup.ps1` and served by
`windows\serve.ps1`; see [Windows deployment](#windows-deployment).
macOS is not supported.

## Quick start

```bash
python3 -m venv .venv
./.venv/bin/python -m pip install -e ".[api]"     # add ,dev for tests,
                                                  # ,storage for remote
                                                  # volume mapping
                                                  # (FTP/SFTP/SCP/S3),
                                                  # ,mcp for
                                                  # `fass mcp`

./.venv/bin/python -m fass "cut from 00:10 to 00:30 and resize to 720p" clip.mp4
./.venv/bin/python -m fass "replace the audio with song.mp3" clip.mp4 --asset song=song.mp3
./.venv/bin/python -m fass serve                  # web UI + JSON API on :8000
```

On Windows, the two steps above are `windows\win-setup.ps1` (venv +
install + bundled binaries) and `windows\serve.ps1` (the service) — see
[Windows deployment](#windows-deployment).

**Linux, no Docker, no admin rights** — the dockerless CLI installer is
two commands and needs nothing preinstalled (no python, no ffmpeg, no
root; everything lands under `~/.local/share/fass`):

```bash
curl -fsSL https://github.com/suedenglehem/jrottenberg-ffmpeg-sm_75_120/releases/latest/download/install_cli.sh -o install_cli.sh
bash install_cli.sh
```

It fetches three sha-pinned pieces — a standalone CPython 3.12, the
static ffmpeg/ffprobe/ffplay release (found automatically through
`FASS_HOME`, no PATH edits), and the fass wheel plus every dependency
installed fully **offline** — writes a sqlite-backed `.fass-config.json`
and a `bin/fass` entry point, then smoke-tests the whole chain. After it:
`fass env`, `fass serve --port 8000`, or
`fass "<instruction>" clip.mp4 -o out.mp4 --execute`. Re-run it anytime
with `--offline DIR` (no network), `--prefix DIR`, `--add-path`. See
**Dockerless CLI installer (no admin rights)** below. In a fass-cython
checkout, `./install.sh` is the unified front door for BOTH deployments
(docker included): run without arguments for an interview, or give it
`--config install.yaml` (all settings in one file, see
`install.yaml.example`) for zero questions — docker mode then maps the
file onto `setup.sh` flags, dockerless mode onto `install_cli.sh` + the
LLM config section.

Every request returns one of four structured outcomes — `ready`,
`needs_clarification`, `unsupported`, `error`. Ambiguity is a first-class
answer, never a silent partial plan.

## Rules adapter (to work w/o LLM)

fass works fully **without any LLM** — no API key, no endpoint, no
network beyond the deployment itself. The adapter resolves as:
`rules` — always the deterministic parser; `llm` — the LLM only (an
error if no provider is configured); `auto` (the default everywhere —
CLI, API, UI) — **the LLM only when a provider is configured**
(Config tab or env vars), the rules otherwise.

What the rules are: a hand-written, deterministic parser — a curated
catalog of the phrasings fass supports (every feature in
[What it understands](#what-it-understands): trims, resizes, watermarks,
transcodes, GPU filters, combiners, quality comparisons, …), each
mapped onto the same strict, schema-bound edit plan the LLM would
produce. There is no model in the loop: the same instruction yields the
same plan, on every machine, every run, and the parser needs no
network. Ambiguity is still an explicit `needs_clarification`, never a
silent partial plan.

The LLM is an optional layer on top, not a dependency. Where it adds
value: tolerance for phrasings outside the rules' catalog, and a
post-build review of the generated command (fail-open — an unreachable
LLM never blocks a generation). Everything else — planner, argv
builder, validation gate — is deterministic either way: the model only
ever *plans*; it never writes shell.

## Web UI

`fass serve` (or the docker image) puts a single-page web UI at the
service's root — seven tabs, plus a footer (ffmpeg build, fass version,
[GitHub issues](https://github.com/suedenglehem/fass/issues), and an
"if you're still clueless" video). The page is one self-contained HTML
file with no CDN dependencies (shaka-player is bundled locally for the
Player tab), so it works on a networked box as well as an isolated one.

**Every tab, field, button and popup is documented one by one on its own
page → [WEBUI.md](WEBUI.md).** What is where, in one line each:

| Tab | |
|---|---|
| **FFmpeg** | the workhorse: natural-language request in, validated command out; Execute / copy plus the **preflight**, **vmaf 1.0** and **play2** buttons |
| **Files** | the `/input` + `/output` panes (name / size / date, disk free) and the right-click menu: as input, to input, clipboard, ffprobe, mediainfo, first frame, vca |
| **Runs** | the executed-command table — status, exit, search, stop and the per-run actions |
| **Player** | http-served HLS / DASH in the browser with the bundled shaka player: live / vod badges, play / stop, the play2 lane |
| **Info / Log** | four views: **Media info** (ffprobe JSON, TSAnalyze, Bitrate, VCA), **Run log**, **Prompts**, **Presets** |
| **RAG** | query the documentation service behind the RAG evidence; **rag help** opens the full `ffmpeg -h full` page in a new tab |
| **Config** | the deployment settings (folders, ports, LLM, database, GPU, API key, timeouts) with Save / Apply |

The REST endpoints behind every control are in [API.md](API.md); the
deployment-side behaviour the tabs surface (ports, `serve_http`, the log
volume, GPU grants) is covered in the
[Docker deployment](#docker-deployment) section below.

## CLI

Subcommands (the bare form is `generate`):

```bash
fass "INSTRUCTION" [input] [options]        # generate (the default)
fass probe FILE                             # ffprobe JSON for one file
fass env                                    # this FFmpeg build vs the registry
fass serve [--host 0.0.0.0] [--port 8000]   # web UI + JSON API
fass worker [--host 0.0.0.0] [--port 8001]  # fass-worker sidecar (Apply)
fass mcp [--transport stdio|streamable-http] [--host 127.0.0.1] [--port 8765]
fass feedback --useful | --incorrect [--category C] [--note S]
         [--error "ffmpeg error you saw"] [--instruction S --consent]
fass examples                               # supported-feature summary + examples
```

`generate` flags:

- **instruction**, **input** (positional) — the request and the main
  input (a file from the input folder, or a stream URL)
- **-o / --output** — output filename, or a stream URL to send to
  (`rtmp://`, `rtmps://`, `rtsp://`, `rtsps://`, `srt://`, `udp://`,
  `rtp://`, `tcp://`)
- **--watermark IMAGE** — a logo to burn in
- **--asset id=path** or **--asset id=kind:path** (repeatable; kind
  `video` | `audio` | `image` | `source`) — extra typed inputs
- **--adapter {auto,rules,llm}** — default `auto` (the LLM only when a
  provider is configured, the rules otherwise — see [No LLM
  required](#no-llm-required--the-rules-adapter))
- **--previous PLAN.json** — revision: only what the new instruction
  changes changes
- **--metadata FILE** — pre-collected ffprobe JSON for the input (skip
  the probe)
- **--preflight** — check the local FFmpeg build before planning
- **--json** — print the full JSON response (always on with `--case`)
- **--execute** — DEV: run the generated command locally
- **--batch FILE|DIR …** — batch: the *same* instruction over many
  files, one at a time in sorted order. A directory contributes its
  top-level video files only (the registry's video containers — no
  recursion); an explicit file is taken exactly as given (a missing
  name is reported as a failure, not dropped). Validate-only unless
  **--execute**; a file the pipeline rejects or that exits non-zero is
  reported and **skipped** — the loop always continues. Ends with a
  per-file table (filename, status, exit code, output or error
  snippet); the process exits 0 only when every file succeeded.
  **--batch-out DIR** — every result is written into DIR under the
  input's own name; without it each file keeps its plan's default
  output name. One-file flags (`input`, `-o`, `--previous`,
  `--metadata`) are rejected in batch mode; shared assets
  (`--watermark` / `--asset`) apply to every file. The web-UI
  equivalent is a `*` in the Input field
  ([Batch mode](#ffmpeg-tab--generate))
- **--case FILE** — a whole test case in one JSON file:
  `{"instruction", "assets": {"main": file, …}, "assets_dir"?,
  "output"?, "adapter"?, "execute"?}` — asset paths are relative to
  `assets_dir` (default: the case file's directory); implies `--json`
- **--version**

## HTTP API

`fass serve` is a JSON API (FastAPI) at `http://<host>:8000`, and the
web UI is just one of its clients — every tab feature works with curl.
Every domain outcome is a structured **200** with a
`status` — `ready`, `needs_clarification`, `unsupported`, `error`
(`cancelled` when an in-flight generation is aborted); 4xx is reserved
for malformed requests. There is **no authentication by default** —
anyone who can reach port 8000 can generate commands, execute them and
rewrite the deployment config — but the Config tab's **API key**
section (before Appearance) carries two switches: the **API/MCP**
master ticker — off, every `/v1/*` call answers 404 (API-absent: the
API looks unmapped, not locked) and `fass mcp` refuses to start — and
the **enable api key** ticker — on, every `/v1/*` call must carry
`Authorization: Bearer <key>` (the key is at least 16 characters) or
gets 401, while the page, `/static`, `/media` and `/keys` routes stay
open for the player. Either way, run fass on a trusted network or
behind an authenticating proxy. Execution itself stays off without
`FASS_ALLOW_EXECUTE=1` (the docker image sets it).

The five most-used groups are below; the **complete endpoint
reference** — all routes, request fields, responses and curl examples —
is in [API.md](API.md).

**1 · Generate** — `POST /v1/commands` plans the edit. On `ready`,
`arguments` is the argv array and `command` its POSIX rendering — the
same JSON the CLI prints with `--json`:

```bash
curl -s http://127.0.0.1:8000/v1/commands \
  -H 'content-type: application/json' -d '{
    "instruction": "resize to 1280x720 using the gpu",
    "assets": {"main": "10_input1.ts"},
    "output_filename": "gpu_720p.mp4",
    "adapter": "rules"
  }'
# → {"status": "ready",
#    "arguments": ["ffmpeg", "-y", "-hide_banner", "-loglevel", "info",
#                  "-i", "/input/10_input1.ts",
#                  "-vf", "format=yuv420p,hwupload_cuda,scale_cuda=w=1280:h=720,hwdownload,format=yuv420p",
#                  "-map", "0:v:0", "-map", "0:a?",
#                  "-c:v", "libx264", "-crf", "23", "-pix_fmt", "yuv420p",
#                  "-c:a", "libfdk_aac", "-b:a", "160k", "-movflags", "+faststart",
#                  "/output/gpu_720p.mp4"],
#    "command": "ffmpeg -y -hide_banner … gpu_720p.mp4",
#    "plan": {…}, "summary": […], "defaults": […], "warnings": […]}
```

`assets` is a **map of id → path/URL** and must include `main` (the
input video) — unless `output_filename` is set: an empty input is then
legitimate (the instruction may describe media generated from nothing —
'generate video using lavfi…' — and reaches the generator as the stated
fact 'input file is not set'); extra ids bind further inputs (a value
may be `"kind:path"` to pin the kind). `target_shell` takes only `"posix"` —
the rendering is derived from argv, never parsed back. `preflight:
true` checks the local FFmpeg build before planning; `generation_id`
makes an in-flight generation cancellable (`POST /v1/commands/cancel`);
`previous_plan` revises an existing plan.

**2 · Execute** — `POST /v1/runs` runs the ready argv — on deployments
with execution enabled only (the docker image sets it; elsewhere 403).
Post the **array**, never a shell string; a multi-pass plan posts
`steps` (each pass's argv, final pass last), `serve_http: true`
http-serves a generated HLS playlist for the Player tab:

```bash
curl -s http://127.0.0.1:8000/v1/runs \
  -H 'content-type: application/json' -d '{
    "arguments": [ …the ready response's "arguments"… ],
    "instruction": "resize to 1280x720 using the gpu"
  }'
# → {"run": {"id": "…", "status": "running",
#            "output": "…", "http": false, …}}
```

`GET /v1/runs/{id}` polls the run, `GET /v1/runs/{id}/log` its log,
`POST /v1/runs/{id}/stop` stops it.

**3 · List player streams** — `GET /v1/streams` — the HLS / DASH
playlists currently served from the output volume's `http/` tree
(`serve_http` runs, the Files tab's hls play), each with a playable
`url`:

```bash
curl -s http://127.0.0.1:8000/v1/streams
# → {"streams": [{"name": "titan.m3u8", "kind": "hls",
#                 "path": "http/shotrun/titan.m3u8",
#                 "url": "http://127.0.0.1:3011/http/shotrun/titan.m3u8",
#                 "size": 244, "live": false, …}],
#    "http_base_url": "http://127.0.0.1:3011",
#    "total_size": 1138584, "file_count": 6}
```

**4 · Build info** — `GET /v1/env` — the FFmpeg build fass validates
against: fass version, build info, registry version, and the presence
of every encoder, filter and bitstream filter the registry references
— what a `preflight: true` generation checks:

```bash
curl -s http://127.0.0.1:8000/v1/env
# → {"available": true, "version": "v1.618033.6638fa2",
#    "registry_version": "2.12.0",
#    "encoders": {"video:libx264": {"encoder": "libx264", "present": true}, …},
#    "filters": {"scale_cuda": {"present": true}, …}, …}
```

**5 · Pointwise VMAF scoring** — `POST /v1/vmaf` scores `distorted`
against `reference` frame by frame — the FFmpeg tab's "vmaf 1.0" button
as an API. Both fields are **bare filenames** resolved against the
volumes (reference: input → output; distorted: output → input); the
reference is the ground truth. Probing picks the filter chain
automatically — an 8-branch matrix over interlace × size (yadif
deinterlace on whichever side is interlaced, distorted scaled to the
reference's size, fps matched) — and `mode` routes the compute:
`"auto"` (default: GPU first, CPU fallback), `"cpu"` or `"gpu"`
(pinned; a pinned `gpu` with no GPU is a 502). Durations are
independent: with a >1 s difference the first call answers **409** with
the advisory and scoring over the shorter file proceeds only after a
re-post with `"confirm": true` (the run itself always uses
`eof_action=pass`):

```bash
curl -s http://127.0.0.1:8000/v1/vmaf \
  -H 'content-type: application/json' -d '{
    "reference": "input.mp4",
    "distorted": "dist_720p.mp4"
  }'
# → 409 {"detail": "dist_720p.mp4 is 8.0 s, input.mp4 10.0 s — VMAF
#     would be computed over the shorter file (8.0 s). Confirm to
#     continue."}
curl -s http://127.0.0.1:8000/v1/vmaf \
  -H 'content-type: application/json' -d '{
    "reference": "input.mp4",
    "distorted": "dist_720p.mp4",
    "mode": "auto",
    "confirm": true
  }'
# → {"status": "ok",
#    "id": "8f2c1ab0-…", "score_file": "8f2c1ab0-….json",
#    "reference": "input.mp4", "distorted": "dist_720p.mp4",
#    "mode": "gpu", "gpu_path": "full",
#    "branch": "c2",
#    "branch_label": "reference progressive, distorted progressive, different sizes",
#    "model": "vmaf_v0.6.1",
#    "steps": ["reference: input.mp4 — unchanged (progressive, 1920x1080, 30fps)",
#              "distorted: dist_720p.mp4 — resized 1280x720 -> 1920x1080 (bicubic)",
#              "duration: computed over the shorter file (8.0 s of 10.0 s)",
#              "path: GPU full (scale_cuda on NVIDIA GeForce RTX 3080 Ti, libvmaf on CPU)",
#              "model: vmaf_v0.6.1 — 1080p-calibrated"],
#    "command": "ffmpeg -hwaccel cuda -hwaccel_output_format cuda \
#      -i /input/dist_720p.mp4 -i /input/input.mp4 \
#      -filter_complex '[0:v]scale_cuda=1920:1080:interp_algo=bicubic:format=yuv420p,hwdownload,setpts=PTS-STARTPTS[dd];[1:v]setpts=PTS-STARTPTS[rd];[dd][rd]libvmaf=model=…:log_fmt=json:log_path=…:eof_action=pass' \
#      -f null -",
#    "durations": {"reference": 10.0, "distorted": 8.0},
#    "frames": 240,
#    "pooled": {"mean": 87.93, "min": 52.1, "max": 99.4,
#               "harmonic_mean": 84.2},
#    "elapsed": 18.4,
#    "json": {"model": "…", "frames": [{"frame_num": 0, "vmaf": 87.91}, …]}}
```

**The same request on CPU and on GPU** — pin `mode` to see exactly where
the compute goes:

```bash
# CPU — decode, scaling/deinterlace and the VMAF computation all on the CPU
curl -s http://127.0.0.1:8000/v1/vmaf \
  -H 'content-type: application/json' -d '{
    "reference": "input.mp4",
    "distorted": "dist_720p.mp4",
    "mode": "cpu"
  }'
# → … "mode": "cpu", "gpu_path": "none",
#    "steps": […, "path: CPU (all filters + libvmaf on CPU)", …],
#    "command": "ffmpeg -i /output/dist_720p.mp4 -i /input/input.mp4 \
#      -filter_complex '[0:v]scale=1920:1080:flags=bicubic,setpts=PTS-STARTPTS[dd];[1:v]setpts=PTS-STARTPTS[rd];[dd][rd]libvmaf=model=version=vmaf_v0.6.1:log_fmt=json:log_path=…:eof_action=pass' \
#      -f null -"

# GPU — decode on the GPU; on a build with libvmaf_cuda (the CUDA libvmaf
# rebuild) the VMAF computation itself runs on the GPU too. Requires BOTH
# Config-tab switches on (gpu.enabled + gpu.vmaf_gpu) — else refused:
curl -s http://127.0.0.1:8000/v1/vmaf \
  -H 'content-type: application/json' -d '{
    "reference": "input.mp4",
    "distorted": "dist_720p.mp4",
    "mode": "gpu"
  }'
# → … "mode": "gpu", "gpu_path": "score",
#    "steps": […, "path: GPU score (decode, scaling and the VMAF computation
#       itself on NVIDIA GeForce RTX 3080 Ti — libvmaf_cuda)", …],
#    "command": "ffmpeg -hwaccel cuda -hwaccel_output_format cuda \
#      -i /output/dist_720p.mp4 -hwaccel cuda -hwaccel_output_format cuda \
#      -i /input/input.mp4 \
#      -filter_complex '[0:v]scale_cuda=1920:1080:interp_algo=bicubic:format=yuv420p,setpts=PTS-STARTPTS[dd];[1:v]scale_cuda=1920:1080:interp_algo=bicubic:format=yuv420p,setpts=PTS-STARTPTS[rd];[dd][rd]libvmaf_cuda=model=version=vmaf_v0.6.1:log_fmt=json:log_path=…:eof_action=pass' \
#      -f null -"
```

- **`gpu_path`** — which stage produced the score: `"score"` (the whole
  chain on the GPU — decode, scaling and the VMAF computation itself;
  needs a build with the `libvmaf_cuda` filter and no fps resample — by
  far the fastest on long files), `"full"` (GPU decode +
  scale/deinterlace, then `hwdownload` and libvmaf on the CPU),
  `"decode_accel"` (GPU decode only, all filters on the CPU) or `"none"`
  on a CPU run.
- **The GPU switches are a hard gate** (user 2026-11-26) — vmaf touches
  the GPU only when **both** Config-tab switches are on: *GPU and nvenc
  enabled* (`gpu.enabled`) **and** *compute vmaf using gpu*
  (`gpu.vmaf_gpu`). A card merely being visible is **not** permission —
  it may be busy with the LLM or a running encode. Either switch off:
  `mode: "auto"` scores on the CPU (the `steps` say why), and a pinned
  `"mode": "gpu"` fails with the switch named instead of silently
  taking the card. Both on: `mode: "auto"` jobs route to the
  GPU-scoring chain — as if `"mode": "gpu"` had been sent — and an
  explicit `"cpu"` or `"gpu"` passes through. Without the
  `libvmaf_cuda` filter the jobs take the previous GPU paths and say
  so in `steps`.

- **Transparency** — `command` is the exact ffmpeg command that produced
  the score and `steps` names every extra step taken (which file was
  deinterlaced, what was resized to what, the fps resample, the duration
  truncation, GPU vs CPU and which card, the model). Scoring is a
  sensitive domain — the response never lets a number stand without its
  provenance.
- **The score is kept** — the libvmaf JSON document is stored in the
  scores volume (Config → Volumes → `/scores`) as `<uuid4>.json`, and
  `<timestamp> <uuid> <reference> <distorted>` is appended to
  `master.txt`; the scores remote mapping (SMB/S3/WebDAV) receives both
  files after every score, best-effort.
- **The model is picked automatically** — the reference's height chooses
  the scoring model: anything taller than 1440p (i.e. 4K/2160p references
  and up) automatically gets the 4K-calibrated `vmaf_4k_v0.6.1`,
  everything at or below 1440p the 1080p-calibrated `vmaf_v0.6.1`. The
  choice is reported in `model` and in `steps` (`"model: …
  (4K-calibrated)"`). The 4K model must be loadable in the build —
  `FASS_VMAF_MODEL_4K` (a full path), a `vmaf_4k_v0.6.1.pkl`/`.json` in
  `FASS_VMAF_MODEL_DIR`, or the libvmaf built-in registry — and the
  static image build doesn't bundle it, so a taller-than-1440p reference
  is a 400 until the model file is provided.
- **>4K reference** — the reference above 3840 px triggers a second
  409 proposing to score at 4K-fit dimensions with the 4K model
  (`vmaf_4k_v0.6.1`, when the image ships it); without the 4K model the
  same request is a plain 400 ("scale the input to 4K first").
**6 · Video complexity (VCA)** — `POST /v1/vca` runs the fork's per-frame
complexity filter (`vca` on the CPU, `vca_cuda` on an sm_75+ GPU) over
one file of either volume and answers **202** + a job id; the source is
read in place (no remux). The filter and its options come from the
config `vca` section, and `mode` (`"config"` default = follow the
config; `auto` / `cpu` / `gpu` override) routes the compute — with
Dede's hard rule: a file at or under `vca.cpu_max_s` seconds (default
60) **always** runs on the CPU filter, even `"gpu"` (the job note says
so); beyond it `auto` takes `vca_cuda` when an eligible GPU is visible
and the build ships the filter, else the CPU with the reason in
`notes`, and `"gpu"` is strict (a 502 without one). Poll
`GET /v1/vca/{job_id}` while the job runs (`analyzing` carries the live
"N frames, HH:MM:SS" progress + percent, like VMAF); the finished
`result` carries the per-frame series stats **and** the full chart page
(E above h, crosshair tooltips) the Info tab renders in its iframe:

```bash
curl -s -X POST http://127.0.0.1:8000/v1/vca \
  -H 'content-type: application/json' \
  -d '{"target": "input", "file": "movie.mp4", "mode": "auto"}'
# → {"job_id": "9f2c1ab0d3e1", "target": "input", "file": "movie.mp4",
#    "filter": "vca_cuda", "mode": "auto",
#    "notes": [], "duration": 212.4}
```

- **Errors** — 400 bare-name/format problems, 404 file not in either
  volume, 502 probe or ffmpeg failure (a pinned `gpu` with no card
  names the missing GPU), 503 the output volume not mounted.

The complete endpoint reference (all 65 routes, request fields,
responses and curl examples) is in [API.md](API.md).

## MCP — fass as a tool for agents

`fass mcp` speaks the Model Context Protocol, so any MCP client (Claude
Code, an agent, a test harness) can drive fass directly. stdio by
default (the client spawns the process); `--transport streamable-http`
exposes a network endpoint on host:port. Install the extra:
`pip install -e ".[mcp]"` (mcp v1 — 2.x renamed FastMCP).

Four tools, all returning the same JSON the CLI's `--json` prints:

- **generate**(instruction, assets, output?, adapter?) — `assets` maps
  ids to file paths (`main` required; `watermark` for a logo image; free
  ids like `in1` / `in2` for extras); a value may be `kind:path`
  (video / audio / image / source) to pin the kind
- **run_case**(case_path) — a case described entirely by a JSON file
  (the `--case` schema); with `"execute": true` the ready command(s)
  also run and the return code is recorded as `execute_rc`
- **probe**(file) — ffprobe metadata: streams, codecs, duration,
  resolution
- **env_info**() — the local FFmpeg build fass validates against:
  version, registry version, and the presence of every encoder/filter
  the registry references

Bare filenames resolve against `$FASS_INPUT_DIR` / `$FASS_OUTPUT_DIR`
exactly like the rest of fass, so a harness that stages a case's media
into its input dir can reference the files by their original names.

## What it understands

**Shape**: N typed inputs — video, audio, image, local capture sources
(the web UI has a "+ add input" row for each — or several `-i file` tokens
typed straight into the main input field) → one output that is a file
**or** a stream destination. Multiple inputs is what makes "replace the
audio with song.mp3" and "watermark it with a and b" work.

- **Trim / cut** (frame-accurate), **resize** (aspect-preserving, exact
  dims, letterbox), **grayscale**, **crop** (center), **rotate** (quarter
  turns), **speed** (0.25–8×, video and audio together)
- **Filter effects** — brightness / contrast / saturation (`eq`), fade in /
  out (video and audio), blur & sharpen, **burned-in text or a live
  timecode** (`drawtext`), volume / loudness normalization, low- / high-pass,
  bass & treble, echo, limiter, delay, silence padding
- **Transform filters** — audio dynamics (`acompressor`, `compand`,
  `dynaudnorm`, `adrc`, `adynamicequalizer`, `adeclick`, `silenceremove`,
  `hdcd`), video cleanup (`yadif` deinterlace, `decimate` duplicate-frame
  drop, `chromakey`, `drawbox`, arbitrary-angle `rotate`), frame-rate
  (`fps`/`framerate`), color space (`colorspace`/`colormatrix`), aspect
  ratio (`setdar`/`setsar`) — every chain validated against the filter
  registry, with semantic-trap warnings (asetrate changes pitch **and**
  speed; decimate drops frames; colorspace is metadata-only, …)
- **Diagnostic analysis** — "detect silences", "how loud is this", "detect
  black frames", "where are the black bars", "detect interlacing", "detect
  frozen frames", "audio statistics", "frame info", "bounding box"
  (`silencedetect`, `volumedetect`, `astats`, `ashowinfo`, `blackdetect`,
  `cropdetect`, `freezedetect`, `idet`, `showinfo`, `bbox`) — an
  all-diagnostic plan decodes through the filters and discards the stream
  (`-f null -`, no output file), raising the log level to info so the
  results land in the run log
- **Combiners** — two typed inputs through a labeled filter graph:
  `crossfade a.mp4 and b.mp4` (xfade; offset computed from the first
  input's duration, a "2-second crossfade" sets the transition duration;
  "crossfade the audio" → acrossfade), `stack them side by side /
  vertically` (hstack / vstack), `concatenate a.mp4 and b.mp4` (concat;
  "without the audio" drops it), `mix the audio` (amix), `merge the
  audio tracks` (amerge), `join the audio to 5.1` (join), "join / merge
  the two videos" = end-to-end
- **Quality comparison** — `compare a.mp4 against b.mp4 with psnr`
  (also ssim; libvmaf on builds that ship the filter + model): the
  reference clip is the **first** input (`-i ref -i main`), the metric
  runs frame by frame, the summary lands in the run log (null muxer —
  nothing is written) — full workflow:
  [Quality comparison](#quality-comparison-vmaf--psnr--ssim)
- **Two-pass stabilization** — `stabilize the shaky clip`: a
  vidstabdetect pass measures the shake into a `.trf` next to the
  output, the final pass applies vidstabtransform — the response
  carries the plan's `steps` and the execution layer runs them in order
- **Double-pass encoding** — fass runs at most TWO ffmpeg passes, never
  more (a "triple pass" / "3-pass encode" request is refused as
  unsupported). The plan model produces two native shapes: the
  **two-pass vidstab** plan above, and a **two-pass H.264 CPU encode**
  (`double pass h264, about 100 MB` / `two pass, video bitrate 5M`) —
  pass 1 writes x264 stats, pass 2 does the final encode; H.264 on the
  CPU only (never GPU/QSV, never an ABR ladder), allowed only when the
  request also names a size target or a video bitrate, and VOD only
  (a file or VOD hls/dash output — never a live or stream destination).
  Both run as ONE job and the execution layer collates the two passes'
  logs into a single run. For encoders the plan model does not
  double-pass — **x265 / nvenc / AV1** — the image ships user-facing
  scripts under `/opt/multistaged/` (`twopass_x265.sh`,
  `twopass_nvenc.sh`, `twopass_av1.sh`, and a `vidstab.sh` wrapper;
  VOD-only, exactly two stages, see `/opt/multistaged/README.md` for
  usage). Note: 9.0.2's `hevc_nvenc` has no `-pass`, so the nvenc
  script is a SINGLE invocation with `-multipass qres`
  (quarter-resolution analysis) rather than two.
- **Encrypted VOD output** — HLS **AES-128** and DASH **CENC AES-CTR**,
  keyed from the Config tab's "Shaka player" section (VOD only):
  - **HLS AES-128** — the `aes-128 key` field (32 hex chars) is written
    at app start and on every config save to `/keys/encryption.key`
    (16 binary bytes) and `/keys/keyinfo.txt` (line 1 = the key URI,
    line 2 = the file path); the VOD HLS encode then uses
    `-hls_key_info_file /keys/keyinfo.txt`, so the playlist's
    `EXT-X-KEY` URI points at the app's own `/keys` route and a player
    fetches and decrypts transparently — the 9.0.2 muxer writes ONE
    `EXT-X-KEY` with a constant all-zero IV for the whole playlist,
    which both ffmpeg and Shaka read back fine. **AES-128 with mpegts
    segments only** — SAMPLE-AES and fragmented-mp4 encryption are
    refused, and an explicit "plain / unencrypted hls" omits the key
    for that one encode. Decoding an encrypted HLS *input* (an m3u8
    whose `EXT-X-KEY` URI is http) takes `-protocol_whitelist
    file,crypto,data,http,tcp` before `-i` (the muxer opens key files
    with a restricted whitelist) — on the FFmpeg tab's direct-command
    path (the plan model does not express input-side options).
  - **DASH CENC** — the `dash key` + `dash kid` fields (32 hex each)
    become `-format_options
    "encryption_scheme=cenc-aes-ctr:encryption_key=…:encryption_kid=…"`,
    which the dash muxer forwards to the fmp4 segment muxer — the media
    is fully encrypted (the init segment carries the `sinf` → `tenc`
    protection boxes with `default_isProtected=1`) and round-trips with
    the key. Decoding: this build's `dash` format is MUX-ONLY (no DASH
    demuxer) and 9.0.2 renamed the key option — reassemble the
    fragmented mp4 (init segment + its chunk `.m4s` files concatenated)
    and read it with the BMFF demuxer's `-decryption_key <32 hex>`
    before `-i` (direct-command path; the old `-cenc_decryption_key`
    no longer exists). Known 9.0.2 upstream limitation: the MPD
    carries no ContentProtection / `default_KID` / pssh box, so a
    player that needs them to pick the key will not find them in the
    manifest — the media still decrypts with the key.
- **Interlaced output** — `transcode to mpegts h264 3Mbps 1080p interlaced
  tff` (also `bff`, "top field first", "bottom frame first"): the scaling
  runs first, then `tinterlace=interleave_top|bottom` merges consecutive
  progressive frames into interlaced ones (an already-interlaced source is
  only re-signaled) and `setparams=field_mode=tff|bff` + `-flags
  +ilme+ildct` make the encoder encode and signal the field order. Only
  MPEG-2 (mpegts), ProRes and H.264 output can carry it — H.265 / AV1 /
  VVC / VP9 / VP8, hardware (nvenc / QSV) encoding, stream copy, a
  multi-bitrate ladder and audio-only output are refused; a missing or
  contradictory field order is a clarification
- **Container conversion** — a broad, codec-matrix-validated set: video in
  MP4 / MOV / MKV / WebM / MPEG-TS / MXF / AVI / FLV / GIF / WebP / OGV with
  H.264 / H.265 / AV1 (libaom, the default) / SVT-AV1 / VP9 / VP8 / Theora /
  VVC / MPEG-2 / ProRes / MJPEG, audio in MP3 / AAC / FLAC / Opus /
  ALAC / AC-3 / E-AC-3 / PCM, HLS, and more (see
  [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)). The default AAC encoder is
  `libfdk_aac` (better quality per bitrate) — the built-in `aac` stays
  only on an explicit native-AAC request, and a plan encoding fdk on a
  build without `libfdk_aac` falls back to the built-in with a warning.
  When the probes show the input
  streams already match, it **remuxes** (`-c copy`) instead of re-encoding —
  with bitstream filters in **both directions**: Annex-B restamp
  (`h264_mp4toannexb` / `hevc_mp4toannexb`) for mp4/mov → MPEG-TS, ADTS strip
  (`aac_adtstoasc`) for MPEG-TS → mp4/mov. Remuxes also accept **named
  bitstream filters** with validated options (`h264_metadata level=4.1`,
  `setts`, `filter_units`, `trace_headers`, `showinfo` (FFmpeg 7.1+), …) —
  any of them on top of the automatic ones; "trim" in a copy context is a
  stream-copy cut (`-ss`/`-t` with `-c copy`)
- **Encoding options** — target bitrate (`cbr 10 Mbps`, or per stream:
  `video h265 3Mbps … audio aac 128kbps` → `-b:v 3000k -maxrate 3000k
  -bufsize 6000k` + `-b:a 128k`), **GOP** (`gop 50` / "a gop of 50" →
  `-g 50`), pixel format (8-bit / 10-bit / 4:4:4), H.264 profile &
  preset, audio resampling (sample rate / channels), and **per-encoder
  options**: NVENC / QSV rate control,
  ProRes profile, x264 / x265 / VVC tuning, encoder-specific flags — plus
  **GPU encoding** (nvenc) when a deployment exposes a GPU. On a GPU
  deployment the encoder choice is a **deployment default**, not only an
  explicit ask: a plain `re-encode as h265` lands on `hevc_nvenc` (AV1
  on `av1_nvenc` when the GPU can encode it) with a note in the
  explanation; `no gpu` (or `on cpu`, `cpu encode`, …) in the
  instruction keeps the CPU encoder. H.264 stays on libx264. The
  **GPU filter-consume rule** still applies on top: `resize to 1080p on
  the gpu` picks the CUDA filter (`scale_cuda`) and the mention is
  absorbed by the filter — an explicit encoder word (`nvenc`)
  re-enables GPU encoding
- **Muxer / format options** — `+faststart`, HLS segment settings
  (`hls_time`, segment type), MPEG-TS flags, MP3 ID3 tags, …, validated
  against the plan's actual output container
- **Watermarks** — one or several static images (preset positions, margin,
  percent scale): the first binds with `--watermark`, each extra one with
  `--asset name=image:file`; they overlay in the order the plan lists them;
  **audio replacement** from a second bound input, **audio keep / remove** —
  and compositions of any of the above, in the order stated
- **HDR → SDR tone-mapping** — `tone map this HDR clip to SDR`: detected
  from probe metadata (PQ / HLG transfer), built as
  `format=gbrpf32le,tonemap=tonemap=hable:desat=0,format=yuv420p` — the
  default output is 8-bit Rec.709, and a 10-bit `main10` re-encode keeps
  the HDR. HDR10+ and Dolby Vision are rejected explicitly
- **Batch mode** — `fass "resize to 720p" --batch clips/` (or an explicit
  file list) runs the same instruction over every top-level video file in a
  directory, one at a time; a failing file is reported and skipped, and
  `--batch-out DIR` sends every result into one folder
- **Subtitles** — bind an srt / ass / ssa / vtt file; **burned** into the
  video by default (libass, forces a re-encode) or muxed as a **selectable
  soft track** (MP4 / MOV / MKV — compatible with stream-copy)
- **Capture sources** — `lavfi:` synthetic sources, `v4l2:` cameras, and
  alsa / dshow / avfoundation / x11grab bind as typed inputs
- **Stream I/O** — inputs and outputs may be stream URLs (rtmp, rtsp, srt,
  http(s), udp, rtp, tcp — allowlisted); a stream destination's scheme fixes the
  container (rtmp→flv, rtsp→rtsp, srt→srt, udp/tcp→mpegts) and is disclosed
  in the response
- **Chained processings** — name the output `/input/<file>` (e.g.
  `/input/step1.mp4`) and the result is written into the input folder
  instead of the output folder, so the next command picks it up by bare
  name: `scale to 480p` → `/input/step1.mp4`, then `scale to 240p` on
  `step1.mp4`
- **Revisions** — pass the previous plan back (`--previous plan.json` on the
  CLI, `previous_plan` in the API) and only what the new instruction changes
  changes

The full web API (every endpoint — `POST /v1/commands`, `POST /v1/runs`,
the files / media / config endpoints), the security model, the validation
levels, the test suite, and the roadmap live in
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Quality comparison (VMAF / PSNR / SSIM)

Measure how far a clip drifted from its reference — the Netflix vmaf docs'
command order, as a standalone analysis:

```bash
./.venv/bin/python -m fass "compare main.mp4 against ref.mp4 with psnr" main.mp4 --asset ref=video:ref.mp4
./.venv/bin/python -m fass "give me the vmaf against ref.mp4" main.mp4 --asset ref=video:ref.mp4
./.venv/bin/python -m fass "measure ssim between the two clips" main.mp4 --asset ref=video:ref.mp4
```

- **Reference binding** — the reference clip is bound with `--asset`
  (`--asset ref=video:ref.mp4`) and named in the request; a metric-less
  "compare against ref.mp4" / "how much quality loss" asks which metric
  (PSNR or SSIM — libvmaf is offered only when you name it)
- **Input order** — the reference is input 0 (the first `-i`), the main
  (distorted) input 1; the metric's pads take `[distorted][reference]`.
  When the sizes differ the main input is scaled to the reference's
  (the reference is the ground truth); fps / pixel-format mismatches are
  noted, not converted (resampling would distort the measurement)
- **Metrics** — `psnr` and `ssim` on every build; `libvmaf` needs a build
  that ships the filter (FFmpeg 7.0+ — present in the docker image's 9.0,
  absent from 6.1.1; the plan discloses it as a warning). The VMAF model
  comes from `FASS_VMAF_MODEL` (a full path) or `FASS_VMAF_MODEL_DIR`
  (`vmaf_v0.6.1.pkl` / `vmaf_v0.6.1.json`); with neither set, the
  filter's built-in model applies
- **Diagnostic output** — the scores go to the ffmpeg log (the run log /
  UI log tab, log level raised to info); the plan runs against the null
  muxer (`-f null -`) — **no output file is produced**
- **Standalone only** — a comparison cannot share one request with trims,
  watermarks, subtitles, audio replacement, combiners or filter edits;
  the NLU asks for a follow-up (apply the edit first, then compare the
  result against the reference)
- **Pointwise VMAF** — for frame-by-frame VMAF with a kept score file,
  use `POST /v1/vmaf` (the FFmpeg tab's "vmaf 1.0" button; see
  [HTTP API](#http-api)) instead: it deinterlaces/resizes to align the
  pair, scores over the shortest file and stores the JSON score in the
  scores volume with the exact command + steps that produced it
- **Timeline alignment** — `setpts=PTS-STARTPTS` re-bases each input's
  pad only when its probe shows the stream carries packet pts; a raw
  bitstream (a bare Annex-B `.hevc`) demuxes without any, so the filter
  is skipped for that pad and the run notes it (frames compare in
  arrival order)

## play2 — live side-by-side (SBS) HLS

The FFmpeg tab's **play2** button (next to **vmaf 1.0**) is a live
visual comparison: the current **Input** file on the **left** (the
source) and the current **Output** file on the **right** (the derived /
transcoded clip), encoded in real time and played in the **Player**
tab. Use it to eyeball a transcode against the original — desyncs,
banding, deinterlace artifacts — while it is still happening.

- **What you see** — two equal tiles (the bigger input's aspect),
  each inside a 1 px frame (**input** = green, **output** = blue), a
  20 px gap between the frames, an `input` / `output` label under each
  tile, and the play position in seconds in the bottom bar (`12.34
  s`) — all on a black 1920x1080 @ 60 canvas. Each clip is normalized
  first: deinterlace (interlaced frames only), constant 60 fps, scaled
  to the tile size, yuv420p — a drift between the two halves is
  visible immediately.
- **Encoding** — H.264 1920x1080 at 60 fps, GOP 20, CBR at the
  **bitrate play2 (kbps)** Config-tab field (default 5 000 = the 5M
  reference; the buffer is auto 2×) + AAC-LC 128 k/48 kHz, 2 s
  MPEG-TS segments in an **event** playlist (every segment is kept, so
  the Player can rewind through the whole comparison). A GPU
  deployment takes the GPU path only when the FULL nvidia pipeline is
  available (`gpu.enabled` + `h264_nvenc` + the CUDA filters
  `yadif_cuda`/`scale_cuda`/`overlay_cuda` — an encoder alone is not
  enough); anything else takes the CPU path — `bwdif` + `libx264` —
  and the run notes it. Native Windows takes the GPU path when its
  bundled ffmpeg carries the CUDA filters (the `fdk-cuda75-ptx` build
  does, since 2026-11-26 — the endpoint probes the very ffmpeg on PATH
  the .ps1 twins invoke, so pick and run can never diverge); an older
  or foreign build falls back to the CPU twin with an honest note.
  Audio is the source clip's (the
  left one).
- **The scripts own the presentation** — the pipeline and the encoding
  are scripts, not code: two bash scripts baked into the image
  (`/opt/play2/sbs_hls_cpu.sh`, `/opt/play2/sbs_hls_nvidia.sh`) plus
  **PowerShell twins for native Windows** (`sbs_hls_cpu.ps1`,
  `sbs_hls_nvidia.ps1` — the GPU one is a full CUDA filtergraph:
  `hwupload_cuda` + `yadif_cuda` + `scale_cuda` + two `overlay_cuda` +
  `h264_nvenc`), because bash cannot be assumed there (a user's box may
  have no Git,
  and the WSL `bash` in System32 runs scripts in a Linux that never
  sees `H:\`). fass picks launcher + script per platform and only
  hands them absolute paths and env (`LOOP=1`, plus `VBIT` / `VBUF`
  from the bitrate field). Tweak titles, overlays or the encode by
  editing the scripts in `tests/double_view/` (the .ps1 must keep the
  .sh's pixel math and env contract) and rebuilding the image — fass
  never rewrites the pipeline.
- **It runs until stopped** — fass passes `LOOP=1` (`-stream_loop -1`
  on both inputs), so the comparison loops forever instead of dying
  after one pass; it is a live stream, not a file to finish.
- **The button tracks the real run** — play2 ↔ **Stop** (danger): a
  1.5 s poll of the run record flips the label back on its own
  whenever the run goes terminal, no matter where the stop came from —
  the button, the Player tab's stop, the Runs tab, a crash, or the run
  record vanishing. Re-entering the FFmpeg tab re-syncs it.
- **Where it lands** — a fixed stream tree `{output}/http/play2/`
  (wiped and recreated on every start), playlist
  `http/play2/stream.m3u8`, listed by `GET /v1/streams` and **live**
  in the Player tab's streams table while the run runs. On start the
  UI jumps to the Player tab and auto-plays once the first playlist
  lands.
- **Stop** — the ordinary run stop: the script and its child ffmpeg
  share one process group (POSIX) / process tree (Windows), so
  stopping the run kills both.
- **Gates** — bare filenames in BOTH fields (the vmaf 1.0 gate); 404 a
  file missing from its volume, 422 a non-video name, 409 a second
  play2 while one already plays, 503 with execution disabled or the
  script missing from the deployment.

The API is `POST /v1/streams/play2` (bare names, like `/v1/vmaf`):

```bash
curl -s http://127.0.0.1:8000/v1/streams/play2 \
  -H 'content-type: application/json' -d '{
    "input": "10_input1.ts",
    "output": "trans_720p.ts"
  }'
# → {"run_id": "…", "playlist": "http/play2/stream.m3u8",
#    "url": "http://127.0.0.1:3011/http/play2/stream.m3u8",
#    "encoder": "h264_nvenc"}
```

Stop it with the ordinary `POST /v1/runs/{run_id}/stop`.

## Docker deployment

fass packaged with FFmpeg 9.0 + NVIDIA hardware acceleration, in a single
container. The published image (`boris271142/fass:latest`) is **fully
code-stripped**: it is built from the Cython-compiled wheel in the public
dist (`fass-cython`) — the container ships the compiled binary modules
only, with **zero `.py` and `.c` sources inside**, and behaves exactly
like the release it is pinned to (same entrypoint, commands and version).
The image's FFmpeg (base `boris271142/ffmpeg-sm_75_120`, tag
`:git-vca-cuda`: FFmpeg **git master** rebuilt with the **VCA** block-analysis
filters and RIST) is compiled with **CUDA compute
compatibility 7.5** — the compute capability of NVIDIA's **Turing**
generation: its CUDA filter stack (`scale_cuda`, `overlay_cuda`, the
`hwupload`/`hwdownload` bridges, GPU decode) is built as **compute_75
PTX**, which the driver JITs forward to every newer architecture up to
**sm_120**. Supported NVIDIA card generations:

- **Turing (sm_75)** — GeForce RTX 20 series (2070 / 2080 / 2080 Ti), T4
- **Ampere (sm_80 / sm_86)** — A100, A10 / A30 / A40, GeForce RTX 30
  series (3060 – 3090 Ti), RTX A2000 – A6000
- **Ada Lovelace (sm_89)** — L4 / L40 / L40S, GeForce RTX 40 series,
  RTX 4000 Ada
- **Hopper (sm_90)** — H100 / H200
- **Blackwell (sm_100 / sm_120)** — B100 / B200 / GB200, GeForce RTX 50
  series

So **Turing (2018) and every newer generation works**; older generations
— Pascal (sm_61: GTX 10xx, P4 / P100), Volta (sm_70: V100) and anything
earlier — are **not** supported. (The stock `jrottenberg/ffmpeg` image
goes the other way: its CUDA kernels cover sm_86 only, breaking cards
older than Ampere — which is why the base is rebuilt.) The floor applies
to the CUDA *filters*: NVENC / NVDEC / CUVID are header-only (ffnvcodec)
driver APIs and are not gated by it.

The base also carries the **VCA** filter pair from
[VCA-FFmpeg](https://github.com/cd-athena/VCA-FFmpeg) (ACM MM '26): per-block
DCT-energy + brightness analysis written to CSV — `vca` on CPU, `vca_cuda`
on GPU (bit-exact CSVs): `-vf "hwupload_cuda,vca_cuda=blocksize=32:file=/output/vca.csv" -f null -`
runnable straight from the FFmpeg tab. The base also builds **libvmaf with CUDA** — the `libvmaf_cuda` filter
that the VMAF tab's `on gpu` path scores with. That rebuild matters:
libvmaf 3.0.0's meson embeds each CUDA kernel as bare `nvcc --ptx` with
no arch flag, so it defaults to **sm_52** PTX that modern drivers no
longer JIT — the filter looks present, then `assert(0)`s in
`init_fex_cuda` on first use. The base recompiles the kernels as a
sm_75-PTX + sm_86-SASS fatbin (JIT-able across the same sm_75…sm_120
range) and hard-fails the build if any kernel module is not a fatbin;
it also bundles the CUDA compat driver at the path the nvidia container
runtime mounts the host driver to, so GPU-less containers (the
`fass-worker` sidecar) can launch the ffmpeg binary at all. Full detail:
the base builder's README
([suedenglehem/jrottenberg-ffmpeg-sm_75_120](https://github.com/suedenglehem/jrottenberg-ffmpeg-sm_75_120)).

```bash
docker compose -f docker/compose.yaml up -d --build   # → http://<host>:8000
```

The web UI gets a **Config tab**: host-folder mappings for `/input`,
`/output`, `/log` (each optionally mapped to a remote FTP / SFTP / SCP
/ S3 store), stream port mappings (in: `udp://host:port` binds to `0.0.0.0`
inside; out: `srt/rtmp://host:port` rewrites to the docker gateway),
GPU on/off (on → H.265 and, when the GPU can, AV1 are nvenc-encoded by
default; H.264 stays on libx264), and the LLM provider (Anthropic, or
any OpenAI-compatible endpoint). Execution is enabled in the
image: the UI's **Runs** tab starts the generated command inside the
container, follows its log live, stops it, and links the result file; an
output named `/input/<file>` lands in the input volume so a later run can
pick it up by bare name (chained processings). The Config tab's
**Apply** button recreates the container from the saved config via a
`fass-worker` sidecar (a container cannot recreate itself). Full details:
[docker/README.md](docker/README.md).

**First-run sample** — a fresh install seeds the input folder with a
10-second **`test.mp4`**: `testsrc2` video + a 440 Hz sine audio track,
generated by the fass image's own ffmpeg (a container run as the
installing user, so the file is yours to delete) — something to open in
the Files tab and try a first command on immediately. It is created only
when missing (a re-run or `--upgrade` never overwrites it; delete it and
the next setup re-creates it), and a failed generation is a warning,
never an install failure.

**File ownership (no sudo)** — in the published dist `setup.sh` records
the installing user in `docker/.env` (`FASS_UID`/`FASS_GID`), and the
`fass`/`fass-worker` containers run as that user: every file the
install creates — streams, run logs, job records, `config.json`,
scores — belongs to a plain user. Full uninstall is
**`./setup.sh --remove`**: it stops and removes the whole stack — every
fass container (app, worker, RAG + http sidecars, the default fass-db)
and the stack network — and destroys the app state in `docker-data`
(the config AND the database contents; the postgres-owned db files go
through the same docker root-helper, no host sudo). Media folders and
pulled images are kept; anything left is plain `rm -rf`. A tty confirms
the removal; `--yes` skips the question, and off a tty `--remove`
refuses without it (a destructive command never runs unconfirmed). The
install needs **no sudo and no user/group administration ever**; if an
older install left root-owned files, `./setup.sh --upgrade` re-owns
them — through the docker daemon itself, still without sudo. Details:
[docker/README.md — File ownership](docker/README.md#file-ownership-no-sudo).

**Multicast input/output** — multicast does not cross the compose
bridge's NATted ports, so for it fass runs in the **host network
namespace** — the machine-local `docker/compose.local.yaml` overlay
documented in
[docker/README.md](docker/README.md#multicast-host-network-mode).
Only `fass` goes host-mode (the sidecars stay on the bridge, reachable
on `127.0.0.1`), so a multicast group source works verbatim — a minute
of `239.1.1.1:1234` on host NIC `192.168.0.30`, in the Runs tab's Enter
mode:

```sh
ffmpeg -i "udp://239.1.1.1:1234?localaddr=192.168.0.30&fifo_size=1000000&overrun_nonfatal=1" \
  -t 60 -c copy /output/multicast.ts
```

The host firewall must allow the group's UDP port (`sudo ufw allow
1234/udp`) — without it the receiver fails silently. The Config tab's
Streaming section shows a green/red **multicast** indicator right of
the section title — **what it is for**: whether the *kernel side* is
multicast-capable, the prerequisite for receiving a multicast group
source at all. At process start (once per process, cached — also in
`GET /v1/env` and the container log) fass runs `ip link show` over
every container interface: green **multicast enabled** when at least
one interface carries the MULTICAST flag, red **multicast disabled**
when none, a neutral note when it cannot be determined. Linux sets the
flag by default, so it stays green in bridge mode too — what actually
makes the host's groups reachable is host network mode + the host
firewall, as above. Full setup, the sender example and the overlay
details:
[docker/README.md — Multicast](docker/README.md#multicast-host-network-mode).

**RIST input/output** — the base image's ffmpeg speaks `rist://`
natively (the git-master build + librist 0.2.20, built into
`boris271142/ffmpeg-sm_75_120` itself — the in-repo RIST rebuild stage
is gone). A working send/receive pair, verified end-to-end (8 s of
1280x720 H.264, 4.7 MB received, loopback):

```sh
# 1 · receiver FIRST — the @ switches the URL to a listening socket
ffmpeg -i "rist://@0.0.0.0:5000?rist_profile=main" \
  -map 0 -c copy received.ts

# 2 · sender (second shell — docker exec -it fass bash)
ffmpeg -re -f lavfi -i "testsrc2=size=1280x720:rate=30" \
  -c:v libx264 -preset veryfast -tune zerolatency \
  -pix_fmt yuv420p -g 30 \
  -f mpegts \
  "rist://127.0.0.1:5000?rist_profile=main"
```

- **Start the receiver first** — the `@` before the host marks a
  *listening* socket (no `@` = connect to a remote). A sender that
  starts first finds nothing to handshake with; receiver, then sender.
- **`?rist_profile=main` is a no-op** — main is librist's built-in
  default profile, and `rist_profile` is NOT a librist URL parameter:
  the session runs identically without it, with a benign
  `Unknown or invalid parameter rist_profile` line on stderr (librist
  parses the URL query itself and warns about what it doesn't know).
- **The reader never self-terminates** — when the sender stops, the
  main-profile session times out ("Session Timeout after 2s of no
  data") but the read loop keeps polling with a frozen frame count;
  stop the reader explicitly (Ctrl-C / kill).
- **The sender's final error is cosmetic** — at teardown it exits
  non-zero with `Error closing file: Generic error in an external
  library`; every frame was already delivered.
- **Read without saving** —
  `ffmpeg -i "rist://@0.0.0.0:5000?rist_profile=main" -f null -`; the
  running `frame=` / `time=` stats are the proof the stream flows.
- **Verbose librist logs** — librist's INFO level maps to ffmpeg's
  VERBOSE, so `-loglevel verbose` is what shows the session lines; the
  `Failed to set data output thread to RR scheduler with prio of 99`
  warning is benign (no `CAP_SYS_NICE` in the container).
- **In fass itself** — `rist://` is on the stream-URL allowlist: a
  `rist://` URL works in the FFmpeg tab's Input / Output fields and in
  Enter mode (a stream destination fixes the container to mpegts,
  like every other live scheme). Cross-host, the port is plain UDP —
  expose it in the compose file.

## Windows deployment

fass runs **natively on Windows 10** — no Docker, no WSL. The Linux
code paths are untouched (every Windows branch is `os.name == "nt"`
guarded); the same test suite is green on both platforms.

**Setup (one-time, idempotent, no admin rights):**

```powershell
powershell -ExecutionPolicy Bypass -File windows\win-setup.ps1
```

Creates the venv, installs fass with `api+dev+db+storage` extras +
`httpx` + `psutil`, creates the volume dirs, and **fetches the bundled
binaries** (they are deliberately not committed — GitHub's 100 MB file
limit): the **main FFmpeg binary** — the custom **`fdk-cuda75-ptx`
dynamic build** from `suedenglehem/ffmpeg-sm_75_120-win10`
(libfdk_aac + xHE-AAC, NVENC h264/hevc/av1, and since 2026-11-26 all
11 **CUDA filters** — compute_75 PTX, driver-JIT'd across the
sm_75…sm_120 range — libvmaf; the release tag is pinned and the zip is
self-contained with its DLLs → `windows\ffmpeg-fdk-*\bin`) — with FFmpeg
**9.1-full_build** from gyan.dev as the fallback (unpacked with your
7-Zip, or a downloaded standalone `7zr.exe`), plus the latest **TSDuck
Win64 portable** from GitHub. An existing `windows\ffmpeg-*` build is
respected, never overwritten, and the PATH bootstrap prefers the fdk
build when several sit side by side. The setup prints a capability
probe: NVENC encoders, CUDA filters, libfdk_aac presence.

**Serve:**

```powershell
powershell -ExecutionPolicy Bypass -File windows\serve.ps1
```

Starts `fass serve` on :8000 hidden, pidfile + log in `%TEMP%`,
`/healthz` probe, refuses foreign port holders, stops the previous
instance by exact PID. Re-running it restarts. The bundled binaries are
prepended to PATH for the server and every ffmpeg it spawns, so a
machine-wide ffmpeg (e.g. Cygwin's) can never win the lookup
(`FASS_NO_BUNDLED_PATH=1` opts out).

**Persistence: SQLite.** A standalone deployment **always runs on
sqlite3** (`db.engine=sqlite`, database `data/fass.db` — one file, WAL,
no server; the same schema and the same fail-open semantics as the
docker postgres). `win-setup.ps1` seeds exactly that; the Config tab's
**DB** engine select shows it and hides the server/auth fields. Never
point the native deployment at a PostgreSQL server — there is no
`fass-db` container to be found (user 2026-11-26). The rule is
symmetric (2026-11-29): **a dockerized fass always runs postgres** — a
`db.engine=sqlite` config inside a container is *refused* at the connect
point, so **check connection** / **connect** / the health warning all
answer with exactly that reason and the db is left untouched; edit
`config.json` back to `postgres` to recover.

**Which ffmpeg / ffprobe.** fass resolves the two tools it spawns in a
fixed order (2026-11-29, `fass/binaries.py`): **`FASS_FFMPEG`** /
**`FASS_FFPROBE`** in the environment (taken verbatim — PATH semantics
keep their meaning, and a broken path fails honestly at spawn), then
**the install folder** `$FASS_HOME/bin/<tool>` (`XDG_DATA_HOME`-aware,
default `~/.local/share/fass/bin`; `%LOCALAPPDATA%\fass\bin` on
Windows), then the bare name on **PATH** — so a dockerized fass (no
env, no install folder) behaves exactly as always. The resolved tool
is used at *every* spawn site (CLI `--execute`, the worker, Runs from
the web UI, the preflight test run, VMAF/VCA, thumbnails, every
ffprobe), and the replacement happens only at spawn time — displayed,
validated and recorded commands stay the canonical `ffmpeg …` literal.
The static Linux bundle of the fork — **ffmpeg + ffprobe + ffplay**
plus the libvmaf models, released as a zip (`static-v*` on
`suedenglehem/jrottenberg-ffmpeg-sm_75_120`) — unzips into the install
folder's `bin/` so each tool sits beside the `lib/` it finds through
its `$ORIGIN/lib` RUNPATH (glibc/libstdc++/libcuda stay dynamic by
design; ffplay's SDL2 is bundled there too).

**Dockerless CLI installer (no admin rights).** One file, one command
(2026-11-29):

```
curl -fsSL https://github.com/suedenglehem/jrottenberg-ffmpeg-sm_75_120/releases/latest/download/install_cli.sh -o install_cli.sh
bash install_cli.sh
```

Everything lands under `~/.local/share/fass` (or `--prefix DIR`): a
bundled standalone **CPython 3.12** (pinned URL + sha256 — the target
needs no python), the static release's **ffmpeg / ffprobe / ffplay**
(`bin/` + `lib/` + `share/` — exactly the install folder the resolution
order above finds, so no PATH work), the fass wheel with **all** deps
installed fully **offline** from the pinned `fass-cli-bundle-*` tarball,
the entry point `bin/fass` (exports the `FASS_HOME`/`FASS_CONFIG`
defaults), and a `.fass-config.json` preconfigured for **sqlite** with
an absolute `data/fass.db` path. No admin rights, no docker, no system
package, and nothing outside the install folder — PATH is untouched
unless `--add-path`. `--offline DIR` installs with no network at all
when the three pinned files were fetched beforehand; `--reinstall`
redoes an install. Afterwards: `fass env`, `fass serve --port 8000`
(web UI; add an `llm` section to the config), or the CLI
(`fass "<instruction>" in.mp4 -o out.mp4 --execute`). Releases live on
the **public** ffmpeg-fork repo as `cli-v*` (the fass repo is private —
the installer's downloads must be anonymous), the same repo as the
static zip; rebuild + republish bumps every pin automatically via
`scripts/cli_release.sh` (the fass-cython build repo). Linux x86_64
only — the native Windows path stays `win-setup.ps1` + `serve.ps1`.

**RAG, standalone.** The RAG service is `windows\rag-local.ps1` — the
same compiled `rag.server` from the repo venv against the baked corpus,
no Docker (`-Stop` stops it; `-Port` moves it). `win-setup.ps1` seeds
`rag.enabled=true` + `url=http://127.0.0.1:8100`, so the RAG tab is
live once the launcher runs.

**Volumes:** `media\input` (files to process) and `media\output`
(results) are the native stand-ins for the container's `/input` and
`/output`; `serve.ps1` sets `FASS_INPUT_DIR`/`FASS_OUTPUT_DIR`
(pre-set env wins). Native drive paths (`H:\videos\clip.mp4`) work as
input/output names exactly like volume paths.

**Player streams:** no fass-http sidecar — `serve.ps1`'s FastAPI server
serves the stream tree itself at `http://<this host>:8000/http/...`
(HLS/DASH with byte-range seeking). The seeded config leaves
`streaming.http_base_url` empty, which is exactly that signal: the
Player tab derives same-origin URLs. Set a base (the sidecar URL) to
hand serving back to nginx, as on the Docker deployment.

**GPU:** NVENC (h264/hevc/av1) and NVDEC run on any NVIDIA card with a
current driver — nvidia-smi is read directly (no Docker GPU runtime).
The GPU *filter* surface follows the active build's probe: since
2026-11-26 the main fdk build (`fdk-cuda75-ptx`) ships the **full CUDA
filter set** (`yadif_cuda`, `scale_cuda`, `overlay_cuda`, `pad_cuda`,
`transpose_cuda`, … embedded as compute_75 PTX, driver-JIT'd forward on
sm_75→Blackwell), so play2 and CUDA-filter plans run on the GPU
natively; the gyan full_build fallback carries its own CUDA/Vulkan set
(`scale_vulkan`, …). Plans degrade to CPU filters for whatever the
probe does not see.

**What differs from the Docker deployment:**

- **No Docker control in the Config tab** — there is no container to
  recreate, so Apply-to-container and the compose preview are dropped
  (Save persists the config, that is all the native deployment needs).

- **libfdk_aac comes from the main binary** — the custom static
  fdk-cuda build (not a free Windows build: none carries it). On a
  build *without* `libfdk_aac` the product's default AAC encoder falls
  back to the native `aac` with a visible warning; asking for fdk
  explicitly gets a named preflight warning instead of a silent
  substitution — that fallback stays for any other dropped-in build.
- **Kill semantics**: Ctrl+Break is delivered to the ffmpeg process
  group — ffmpeg's console handler finalizes the output file, the
  exact analogue of SIGTERM (an escalation via psutil/`taskkill /T /F`
  follows if it ignores it).
- **play2** (live SBS HLS) and the **docker self-swap** (Apply) are
  disabled — they are container features; the endpoints answer a
  graceful 503. Multicast probing degrades (no `ip` on Windows) —
  the Config tab's Streaming indicator reports it.
- Stream-host rewrite (the docker gateway placeholder) is a no-op.

## Safety

- argv arrays only — model output is schema-validated, the builder emits
  flags from a fixed vocabulary; no shell, no eval
- **no execution by default** — the service only generates, and a human
  reviews and runs the command. Execution is an opt-in per deployment
  (`FASS_ALLOW_EXECUTE=1`; the docker image sets it). Even there, only argv
  from the builder's own fixed vocabulary can run — every flag, codec,
  format, filter and value is checked against the registry before the
  process starts, and paths resolve into the deployment's input / output
  volumes (see [docker/README.md](docker/README.md#execution))
- run output is served back only when the file lives inside the input or
  output volume — never a path outside them
- asset URLs are limited to an allowlist of streaming schemes (`file://`,
  `ftp://`, … are rejected)
- output never overwrites the input; `-y` is emitted only when the
  Config tab's "output file already exists → overwrite it" option is
  on (default off — a standard warning is issued instead)

Spec: `ffmpeg-assistant-rag-prd.md`
