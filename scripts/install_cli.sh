#!/usr/bin/env bash
# fass CLI installer — Linux x86_64, 100% per-user: NO admin rights, NO
# docker, NO system package installs, NOTHING written outside the install
# folder (plus the optional ~/.bashrc PATH line behind --add-path).
#
# What you get:
#   <prefix>/python              standalone CPython 3.12 (astral
#                                python-build-standalone; glibc >= 2.17)
#   <prefix>/bin/ffmpeg|ffprobe|ffplay|lib|share
#                                the static release (GitHub
#                                jrottenberg-ffmpeg-sm_75_120 static-v3 =
#                                FFmpeg 9.1 line, git-2c28a8c, six extra
#                                codec libs incl. davs2/xevd/zvbi/
#                                fdk-xhe-aac/svtjpegxs/vvenc) —
#                                fass finds these by itself: FASS_HOME/bin
#                                is entry 2 of the binaries.py resolution
#                                order (FASS_FFMPEG/FASS_FFPROBE env wins).
#   <prefix>/bin/fass            the entry point (wrapper; sets the
#                                FASS_HOME + FASS_CONFIG defaults)
#   site-packages inside python  the fass wheel + its dependencies,
#                                installed OFFLINE from the bundle
#   <prefix>/.fass-config.json   sqlite persistence at
#                                <prefix>/data/fass.db (absolute path —
#                                works from ANY cwd)
#
# Usage:
#   ./install_cli.sh                      # -> ~/.local/share/fass
#   ./install_cli.sh --prefix DIR         # somewhere else
#   ./install_cli.sh --offline DIR        # take the 3 downloads from DIR
#                                         # (no network at all)
#   ./install_cli.sh --add-path           # append the PATH line to
#                                         # ~/.bashrc (user file, marked,
#                                         # idempotent)
#   ./install_cli.sh --no-ui              # skip the web UI dependencies
#                                         # (fastapi/uvicorn); CLI only
#   ./install_cli.sh --reinstall          # re-extract / re-install over
#                                         # an existing install
#
# Requires only: bash, tar, curl-or-wget, and one sha256 tool
# (sha256sum | shasum | openssl).

set -euo pipefail

# ---- pinned components (cli_release.sh bumps these per release) ----------
PY_URL="https://github.com/astral-sh/python-build-standalone/releases/download/20261124/cpython-3.12.16%2B20261124-x86_64-unknown-linux-gnu-install_only.tar.gz"
PY_NAME="cpython-3.12.16+20261124-x86_64-unknown-linux-gnu-install_only.tar.gz"
PY_SHA="6774c7f49ee21c1723f7ac91961a5bf9f3ee3ae6e4d82ff58bd358958b546461"
FF_URL="https://github.com/suedenglehem/jrottenberg-ffmpeg-sm_75_120/releases/download/static-v3/ffmpeg-static-x86_64-linux-gnu.zip"
FF_NAME="ffmpeg-static-x86_64-linux-gnu.zip"
FF_SHA="2f20abf878a7e3b758cb7fb3953421fdada4926b08930f182792d675982bddb4"
BUNDLE_URL="https://github.com/suedenglehem/jrottenberg-ffmpeg-sm_75_120/releases/download/cli-v2/fass-cli-bundle-v2.tar.gz"
BUNDLE_NAME="fass-cli-bundle-v2.tar.gz"
BUNDLE_SHA="ecda3d3ee51f545f03b025b76e60a44077b055673eebcf162dc195b2b1685198"
# ---------------------------------------------------------------------------

PREFIX="${FASS_CLI_PREFIX:-$HOME/.local/share/fass}"
OFFLINE=""
ADD_PATH=0
WITH_UI=1
REINSTALL=0

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix)   PREFIX="$2"; shift 2 ;;
        --offline)  OFFLINE="$2"; shift 2 ;;
        --add-path) ADD_PATH=1; shift ;;
        --no-ui)    WITH_UI=0; shift ;;
        --reinstall) REINSTALL=1; shift ;;
        -h|--help)  sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
    esac
done

[ "$(uname -s)" = Linux ] || { echo "FATAL: this installer is for Linux x86_64" >&2; exit 1; }
[ "$(uname -m)" = x86_64 ] || { echo "FATAL: x86_64 only (uname -m = $(uname -m))" >&2; exit 1; }
if [ -f /.dockerenv ] && [ "${FASS_ALLOW_CONTAINER:-0}" != 1 ]; then
    echo "FATAL: this is the inside of a container — the dockerized fass uses" >&2
    echo "       compose (setup.sh), not this installer. Set FASS_ALLOW_CONTAINER=1" >&2
    echo "       if you really know better." >&2
    exit 1
fi

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
    elif command -v openssl >/dev/null 2>&1; then openssl dgst -sha256 "$1" | awk '{print $NF}'
    else echo "FATAL: need sha256sum, shasum or openssl to verify downloads" >&2; exit 1; fi
}

fetch() {  # $1=basename $2=url $3=sha256
    local name="$1" url="$2" sha="$3" dest="$PREFIX/downloads/$1"
    if [ -n "$OFFLINE" ] && [ -f "$OFFLINE/$name" ]; then
        cp -f "$OFFLINE/$name" "$name.local"; dest="$PREFIX/downloads/$name"
        mv -f "$name.local" "$dest"
    fi
    if [ -f "$dest" ] && [ "$(sha256 "$dest")" = "$sha" ]; then
        echo "  have   $name (sha256 OK)"; return 0
    fi
    [ -n "$OFFLINE" ] && { echo "FATAL: --offline: $name not in $OFFLINE" >&2; exit 1; }
    echo "  get    $name"
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 3 --progress-bar -o "$dest.part" "$url"
    else
        wget -q --show-progress -O "$dest.part" "$url"
    fi
    [ "$(sha256 "$dest.part")" = "$sha" ] || {
        echo "FATAL: sha256 mismatch for $name — the download is corrupt or the" >&2
        echo "       pin is stale (did the component get republished?)" >&2
        rm -f "$dest.part"; exit 1; }
    mv -f "$dest.part" "$dest"
}

echo "fass CLI installer — target: $PREFIX"
mkdir -p "$PREFIX/downloads" "$PREFIX/bin" "$PREFIX/data"

# ---- [1] standalone CPython 3.12 -----------------------------------------
echo "== [1/6] python"
fetch "$PY_NAME" "$PY_URL" "$PY_SHA"
if [ $REINSTALL = 1 ] || [ ! -x "$PREFIX/python/bin/python3.12" ]; then
    rm -rf "$PREFIX/python"
    tar xzf "$PREFIX/downloads/$PY_NAME" -C "$PREFIX"
else
    echo "  have   python (use --reinstall to redo)"
fi
PY="$PREFIX/python/bin/python3.12"
"$PY" --version

# ---- [2] static ffmpeg/ffprobe/ffplay into <prefix>/bin ------------------
# (binaries.py entry 2: FASS_HOME/bin/<tool>, RUNPATH $ORIGIN/lib finds the
#  bundled lib/ — nothing on PATH is required or touched)
echo "== [2/6] ffmpeg static release"
fetch "$FF_NAME" "$FF_URL" "$FF_SHA"
# unzip with the python we just installed (no `unzip` binary needed);
# zipfile does not carry exec bits -> chmod the tools explicitly
"$PY" -m zipfile -e "$PREFIX/downloads/$FF_NAME" "$PREFIX/bin/"
chmod +x "$PREFIX/bin/ffmpeg" "$PREFIX/bin/ffprobe" "$PREFIX/bin/ffplay" 2>/dev/null || true
chmod +x "$PREFIX/bin/qt-faststart" "$PREFIX/bin/zmqsend" 2>/dev/null || true

# ---- [3] fass wheel + pinned deps (offline) ------------------------------
echo "== [3/6] fass wheel"
fetch "$BUNDLE_NAME" "$BUNDLE_URL" "$BUNDLE_SHA"
rm -rf "$PREFIX/wheels" "$PREFIX/deps" "$PREFIX/downloads/bundle"
mkdir -p "$PREFIX/wheels" "$PREFIX/deps" "$PREFIX/downloads/bundle"
tar xzf "$PREFIX/downloads/$BUNDLE_NAME" -C "$PREFIX/downloads/bundle"  # layout: wheels/ deps/
mv -f "$PREFIX/downloads/bundle/wheels/"*.whl "$PREFIX/wheels/"
mv -f "$PREFIX/downloads/bundle/deps/"*.whl "$PREFIX/deps/"
EXTRA="[api]"
[ $WITH_UI = 1 ] || EXTRA=""
echo "  pip install --no-index (offline) $(basename "$PREFIX/wheels/"*.whl) $EXTRA"
FWHEEL="$(ls "$PREFIX/wheels/"*.whl | head -1)"
# install_only builds ship pip, but bootstrap it if a release ever doesn't:
"$PY" -m pip --version >/dev/null 2>&1 || "$PY" -m ensurepip --upgrade >/dev/null
"$PY" -m pip install --no-index --quiet --find-links "$PREFIX/deps" \
    "${FWHEEL}${EXTRA}"

# ---- [4] wrapper ----------------------------------------------------------
echo "== [4/6] entry point"
cat > "$PREFIX/bin/fass" <<EOF
#!/bin/sh
# fass — per-user install installed by install_cli.sh ($(date -u +%F)).
# FASS_HOME makes fass find <home>/bin/ffmpeg+ffprobe (binaries.py entry 2);
# FASS_CONFIG points at this install's sqlite config unless you override it.
export FASS_HOME="\${FASS_HOME:-$PREFIX}"
export FASS_CONFIG="\${FASS_CONFIG:-$PREFIX/.fass-config.json}"
exec "$PREFIX/python/bin/fass" "\$@"
EOF
chmod +x "$PREFIX/bin/fass"

# ---- [5] config: sqlite, absolute db path --------------------------------
echo "== [5/6] config"
if [ ! -f "$PREFIX/.fass-config.json" ]; then
    # exact DBConfig fields only (extra="forbid"); host/user/password keep
    # their defaults — sqlite ignores them
    printf '{\n  "db": {\n    "engine": "sqlite",\n    "database": "%s/data/fass.db"\n  }\n}\n' \
        "$PREFIX" > "$PREFIX/.fass-config.json"
    echo "  wrote $PREFIX/.fass-config.json (sqlite, $PREFIX/data/fass.db)"
else
    echo "  keep   existing $PREFIX/.fass-config.json"
fi

# ---- [6] smoke: version + the binary resolution the wheel will use ------
echo "== [6/6] smoke"
"$PREFIX/bin/fass" --version
FASS_HOME="$PREFIX" FASS_SMOKE_PREFIX="$PREFIX" "$PY" - <<'PYEOF'
import os, subprocess, sys
from fass.binaries import ffmpeg_bin, ffprobe_bin
want = os.environ["FASS_SMOKE_PREFIX"] + os.sep + "bin" + os.sep
for name, tool in (("ffmpeg", ffmpeg_bin()), ("ffprobe", ffprobe_bin())):
    if not tool.startswith(want):
        sys.exit(f"FAIL: {name} resolved to {tool}, not inside {want}")
    out = subprocess.run([tool, "-hide_banner", "-version"],
                         capture_output=True, text=True, timeout=60)
    first = (out.stdout or out.stderr).splitlines()[0] if (out.stdout or out.stderr) else "?"
    if out.returncode != 0:
        sys.exit(f"FAIL: {name} ({tool}) rc={out.returncode}")
    print(f"  resolved {name} -> {tool}")
    print(f"    {first}")
PYEOF

if [ $ADD_PATH = 1 ]; then
    MARK="# fass CLI (install_cli.sh)"
    LINE="export PATH=\"$PREFIX/bin:\$PATH\""
    grep -qF "$MARK" "$HOME/.bashrc" 2>/dev/null || printf '\n%s\n%s\n' "$MARK" "$LINE" >> "$HOME/.bashrc"
    echo "PATH: appended to ~/.bashrc (re-open the shell or 'source ~/.bashrc')"
else
    echo "PATH: add it yourself if you want 'fass' everywhere:"
    echo "  export PATH=\"$PREFIX/bin:\$PATH\""
fi

cat <<EOF

Done — dockerless fass at $PREFIX (no admin rights were needed).
Try:
  fass env                              # registry/probes
  fass "<your instruction>" in.mp4 -o out.mp4 --execute
  fass serve --port 8000                # web UI (Config tab sets the LLM)
LLM: add to $PREFIX/.fass-config.json (comma after the "db" block):
  "llm": {"provider": "openai", "host": "192.168.0.9", "port": 8080, "model": "my-model"}
EOF
