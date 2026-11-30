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
`windows\serve.ps1`; see [Windows deployment](Deployment.md#windows-deployment).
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
[Windows deployment](Deployment.md#windows-deployment).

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
volume, GPU grants) is covered in
[Docker deployment](Deployment.md#docker-deployment).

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
Every domain outcome is a structured **200** with a `status` — `ready`,
`needs_clarification`, `unsupported`, `error` (`cancelled` when an
in-flight generation is aborted); 4xx is reserved for malformed
requests. There is **no authentication by default** — anyone who can
reach port 8000 can generate commands, execute them and rewrite the
deployment config. The Config tab's **API key** section carries the
two switches: the **API/MCP** master ticker — off, every `/v1/*` call
answers 404 (API-absent) and `fass mcp` refuses to start — and the
**enable api key** ticker — on, every `/v1/*` call must carry
`Authorization: Bearer <key>` (the key is at least 16 characters) or
gets 401, while the page, `/static`, `/media` and `/keys` routes stay
open for the player. Execution itself stays off without
`FASS_ALLOW_EXECUTE=1` (the docker image sets it). Either way, run
fass on a trusted network or behind an authenticating proxy.

The **complete endpoint reference** — all routes, request fields,
responses and curl examples (generate + cancel/progress, runs,
streams, VMAF, vviz, VCA, media info, files, presets, RAG, config &
self-management, volumes, encryption keys, run logs, the UI's own
routes, database) — is in [API.md](API.md).

## MCP — fass as a tool for agents

`fass mcp` speaks the Model Context Protocol, so any MCP client (Claude
Code, an agent, a test harness) can drive fass directly — stdio by
default (the client spawns the process), `--transport streamable-http`
for a network endpoint. It exposes four tools — **generate**,
**run_case**, **probe**, **env_info** — all returning the same JSON the
CLI's `--json` prints, with bare filenames resolved against the
deployment volumes.

**Install (the `[mcp]` extra), the transports, and every tool's
arguments and schema — all on their own page → [MCP.md](MCP.md).**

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
  [API.md](API.md)) instead: it deinterlaces/resizes to align the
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

## Deployment

Both deployment paths are documented on their own page →
**[Deployment.md](Deployment.md)**:

- **Docker deployment** — the compose stack + `setup.sh` (the
  battle-tested installer): host-folder volumes, ports, the LLM adapter,
  the database, the GPU grant, the fass-http sidecar for served streams,
  the log volume, multicast and the firewall notes.
- **Windows deployment** — the native install and the `windows\` scripts
  (installer, win-setup, serve), the local RAG sidecar, the
  one-command start, ports and the firewall note.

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
