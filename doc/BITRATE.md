# fass Bitrate tab — the true rate profile of one file

Part of the fass docs: [README.md](../README.md) (install, deployment, CLI) ·
[WEBUI.md](WEBUI.md) (every other tab, field, button and popup) ·
[API.md](API.md) (every REST endpoint the tabs call).

## The pane

There is no file field here any more: right-click any video file in the
Files tab → **graph br** and the pane lands here with that file chosen
(the label names it and its volume) — and **Clear** never clears the
choice, it resets only the settings. Settings on one line: **Interval**
(the seconds each point covers — blank = 1 s, shorter = a spikier line) +
**Limit** (measure this many seconds of content — blank/0 = the whole
file) + **From (s)** (start the window grid at this exact second — blank/0
= from the top; packet stamps are read, so 97 means 97) + **Scale** +
**Axis min** / **Axis max**. **Start** begins, **Stop** ends it early
(the samples it gathered stay), **Clear** empties the graph. Below them:
the tiles (current / min / max / mean / samples / elapsed) and the Plotly
line — the packet timeline is read at file speed, so the whole curve
usually appears within a couple of seconds even for large files. Each
sample covers a WINDOW, not an instant, and the line is drawn as a step
across it — so the trace ends where the content ends: a 10-second file
draws to 10.0 even though its last sample starts at 9.0, and it ends
together with a **vmaf** overlay of the same file. The bitrate line is
green and a touch thicker than the two score overlays — vmaf orange, vca
light gray — fixed colors, so the three traces cannot be mistaken for
each other in any theme.

## Scale and the axis window

**Scale** puts that line on a **linear** or a **log** y-axis (the choice is
remembered per browser). Either way the axis is never Plotly's auto-range: it
keeps a margin around the trace and snaps both ends to round numbers, and it
writes the window it chose into the axis title — `bitrate (b/s, 1.1M–1.4M)`,
so a flat 1.2 Mb/s file reads as a flat line at a readable height instead of a
rail at the bottom of a 0–10 Mb/s axis. Log is for the spiky case: it keeps a
200 kb/s dip and a 20 Mb/s peak on one plot, which means its window snaps
outward to `{1,2,5}×10ⁿ` (`bitrate (b/s, log, 100k–5M)`) and needs positive
samples — a 0 sample is left out of the window, since a log axis cannot draw
one.

**Axis min** / **Axis max** override that automatic window with one you type —
`250k` and `300k` (or `250000`/`300000`, `2.5M`, `1.5mbit/s`, suffixes and
spaces both fine) — for the case the round-number window hides: a 250 kb/s
file that swings 3 % looks flat between 100k and 500k, and is a readable slope
between 250k and 300k. The override is the VIEW only (the tiles, the samples
and the note stay the measured numbers), a trace that leaves the window is
clipped out of sight on purpose, the title says so —
`bitrate (b/s, manual 250k–300k)` — and clearing both fields hands the axis
back. Typing only one bound keeps the automatic end opposite it, so **Axis
min** = `250k` lifts the floor without pinning the ceiling. Invalid input
(negative, a log axis asked to reach 0, a max below a min) is named next to
the fields and the automatic window stays, and a typed window that no sample
falls inside falls back too, with a word about it — a flat line the numbers
do not support is worse than a wide axis. The window is not remembered
between sessions: a stale clip would silently hide the next file.

## From (s)

**From (s)** starts the window grid inside the file, so the interesting
minute of a long one is the part you watch. Because the packet timestamps
are read directly, nothing "lands" on a keyframe: **the second you type is
the second you get** — the grid starts exactly there, `start_effective_s`
echoes it, and the x axis (`file time (s)`) keeps the file's own seconds,
so a run from 97 s plots at 97 s and the elapsed tile counts only the
seconds it actually measured. A start with nothing after it is refused
with the file's length instead of drawing an empty graph, and a live
source has no position to start from, so a start time belongs to files.

## What is measured

The file's **first video track** is read directly — ffprobe reports every
packet (`packet=pts_time,dts_time,size`) and each interval sums the sizes
of the packets that PTS into it, ×8 over the interval: the true b/s of
that window, dips and spikes and all. No re-encode, no rewrap, no
pacing, no wall-clock waiting — the numbers are the file's own packet
bytes on the file's own timeline, gathered in one sequential read pass. A
failed probe or measurement shows ONE plain sentence in the pane; the raw
error and the exact ffprobe command go to the Log tab's `bitrate.log`.
The endpoints are `POST /v1/bitrate`, `GET /v1/bitrate/{job_id}`,
`POST /v1/bitrate/{job_id}/cancel`
([API §6](API.md#6-bitrate-visualisation-vviz)).

## The vmaf overlay

**vmaf** (shown only when the chosen file lives in the **output** volume)
brings the quality number onto the same plot. Every output file fass
creates has a row in the scores ledger; when a scoring job (the FFmpeg
tab's **vmaf** button) has rated this file, the button adds the score as a
second line on a right-hand **0–100** axis — its per-frame values are
stamped to seconds with the file's fps, so bitrate and quality share the
file-time axis (the legend names the model version it was scored with;
scores longer than 4000 points are thinned, honestly reported). If the
file has no score yet, the popup prompts: **run vmaf first**. A re-encode
of the same output resets its row — both score kinds, the old ones
describe the old bytes — and when the database cannot be read the popup
says exactly that instead of guessing.

## The vca overlay

**vca** (also output files only) pairs the bitrate with the video's
**complexity**: when a VCA run (the Files tab's right-click **vca**) has
analysed this file, the button adds its E curve — per-frame mean
normalized low-pass DCT energy — as a line on its own right-hand axis
(E is a complexity measure, not a 0–100 quality score, so it never
shares the vmaf axis), seconds-stamped exactly like the vmaf overlay. A
finished run keeps its CSV in the scores volume (`<uuid4>_vca.csv`) and
stamps the same ledger row the button reads; if no analysis was kept for
this file the popup prompts: **run vca first** — and once more an
unreadable database is reported as such, never as "not computed". The
startup sweep and the lazy check on read purge orphans of **both**
kinds: a vanished output takes its row and its score files with it, a
vanished score file downgrades only its own flag.
