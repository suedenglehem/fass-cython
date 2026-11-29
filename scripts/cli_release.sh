#!/usr/bin/env bash
# Build + publish the dockerless CLI release (the payload install_cli.sh
# fetches). Run from the fass-cython root:
#
#   GITHUB_TOKEN=ghp_... ./scripts/cli_release.sh [--tag cli-vN] [--no-publish]
#
# What it does:
#   [1] assembles the bundle: fass wheel + ALL its deps (every dep as a
#       manylinux/cp312 wheel via pip download --only-binary, so the user's
#       `pip install --no-index` is fully offline),
#   [2] tar.gz's it (must stay under GitHub's 100 MB asset limit),
#   [3] stamps the sha256 into scripts/install_cli.sh's BUNDLE_SHA pin
#       (commit that afterwards — the installer pins what it downloads),
#   [4] creates GitHub release <tag> on the PUBLIC ffmpeg-fork repo and
#       uploads BOTH the bundle tar.gz and the (stamped) installer
#       (users curl install_cli.sh from /releases/latest/download/ there),
#   [5] reminds you to sync the installer into the other repos (thorn/parent)
#       with docs.
#
# The tag is NOT auto-bumped: pass it explicitly so the installer's
# BUNDLE_URL can be updated deliberately (re-run with the new --tag).
set -euo pipefail

cd "$(dirname "$0")/.."
CYTHON_ROOT="$PWD"
WHEEL="wheel/fass-0.1.0-cp312-cp312-linux_x86_64.whl"
INSTALLER="scripts/install_cli.sh"
REPO_FULL="suedenglehem/jrottenberg-ffmpeg-sm_75_120"   # PUBLIC (the static release host)
REPO_API="https://api.github.com/repos/$REPO_FULL"
# NOT suedenglehem/fass: that repo is PRIVATE — anonymous installer
# downloads 404 there (verified 2026-11-29). The fork repo already
# serves the static ffmpeg zip the same installer fetches.
DL_VENV="${DL_VENV:-/dd2/andrei/fassthon/.venv}"            # must be CPython 3.12 (wheel tag)

TAG=""
PUBLISH=1
while [ $# -gt 0 ]; do
    case "$1" in
        --tag)       TAG="$2"; shift 2 ;;
        --no-publish) PUBLISH=0; shift ;;
        *) echo "unknown arg: $1" >&2; exit 1 ;;
    esac
done

[ -f "$WHEEL" ] || { echo "FATAL: $WHEEL missing — build it with scripts/thon_build.sh first" >&2; exit 1; }
[ -x "$DL_VENV/bin/python" ] && "$DL_VENV/bin/python" -c 'import sys; assert sys.version_info[:2]==(3,12), sys.version' \
    || { echo "FATAL: DL_VENV ($DL_VENV) must be CPython 3.12 (cp312 wheel + deps)" >&2; exit 1; }
if [ $PUBLISH = 1 ] && [ -z "${GITHUB_TOKEN:-}" ]; then
    echo "FATAL: GITHUB_TOKEN not set (fine-grained PAT, contents:write on $REPO_FULL)" >&2; exit 1
fi
[ -n "$TAG" ] || { echo "FATAL: --tag cli-vN required (installer BUNDLE_URL is pinned to it)" >&2; exit 1; }

BUILD="$CYTHON_ROOT/build-cli"
rm -rf "$BUILD" && mkdir -p "$BUILD/bundle/deps" "$BUILD/bundle/wheels"

echo "== [1/5] bundle: wheel + offline deps"
cp "$WHEEL" "$BUILD/bundle/wheels/"
cp "$INSTALLER" "$BUILD/bundle/install_cli.sh"
# resolve every requirement of the wheel + [api] extra as a binary wheel for
# THIS platform (linux x86_64 / cp312) — the installer pip-installs with
# --no-index --find-links deps, so the target machine never needs PyPI:
"$DL_VENV/bin/python" -m pip download --quiet --only-binary=:all: \
    --dest "$BUILD/bundle/deps" "$WHEEL[api]"
ls "$BUILD/bundle/deps"/*.whl | wc -l | xargs echo "  dep wheels:"

echo "== [2/5] tar.gz"
BUNDLE_NAME="fass-cli-bundle-${TAG#cli-}.tar.gz"
tar czf "$BUILD/$BUNDLE_NAME" -C "$BUILD/bundle" .
SIZE=$(stat -c%s "$BUILD/$BUNDLE_NAME")
echo "  $BUNDLE_NAME: $((SIZE/1048576)) MB"
[ "$SIZE" -lt 100000000 ] || { echo "FATAL: bundle >= GitHub 100MB asset limit" >&2; exit 1; }
BUNDLE_SHA=$(sha256sum "$BUILD/$BUNDLE_NAME" | cut -d" " -f1)
echo "  sha256: $BUNDLE_SHA"

echo "== [3/5] stamp install_cli.sh (BUNDLE_SHA + URL tag)"
sed -ri "s|^BUNDLE_SHA=.*|BUNDLE_SHA=\"$BUNDLE_SHA\"|" "$INSTALLER"
grep -q "BUNDLE_SHA=\"$BUNDLE_SHA\"" "$INSTALLER"
sed -ri "s|^BUNDLE_URL=.*|BUNDLE_URL=\"https://github.com/suedenglehem/jrottenberg-ffmpeg-sm_75_120/releases/download/$TAG/$BUNDLE_NAME\"|" "$INSTALLER"
sed -ri "s|^BUNDLE_NAME=.*|BUNDLE_NAME=\"$BUNDLE_NAME\"|" "$INSTALLER"
grep -E "^BUNDLE_" "$INSTALLER"

if [ $PUBLISH = 0 ]; then
    echo "== [4/5] --no-publish: bundle kept at $BUILD/$BUNDLE_NAME (stamped installer committed separately)"
    exit 0
fi

echo "== [4/5] GitHub release $TAG on $REPO_FULL"
RESP=$(curl -sS -f -X POST \
    -H "Authorization: Bearer $GITHUB_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    -d "$(python3 -c 'import json,sys; print(json.dumps({
        "tag_name": sys.argv[1],
        "name": "fass dockerless CLI installer " + sys.argv[1],
        "body": "Per-user, no-admin CLI install: run scripts/install_cli.sh from this repo "
                "(or download it here). Fetches pinned: python-build-standalone 3.12, the "
                "static ffmpeg/ffprobe/ffplay release (static-v*), and this bundle "
                "(fass wheel + offline dep wheels). Pin: sha256 " + sys.argv[2],
        "draft": False, "prerelease": False}))' "$TAG" "$BUNDLE_SHA")" \
    "$REPO_API/releases")
UP_URL=$(printf '%s' "$RESP" | python3 -c 'import json,sys; print(json.load(sys.stdin)["upload_url"].split("{")[0])')
ASSET_URL=""
for TRY in 1 2 3; do
    ASSET_URL=$(curl -sS --fail -X POST \
        -H "Authorization: Bearer $GITHUB_TOKEN" \
        -H "Content-Type: application/gzip" \
        --data-binary "@$BUILD/$BUNDLE_NAME" \
        "$UP_URL?name=$BUNDLE_NAME" \
        | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("browser_download_url",""))' || true)
    [ -n "$ASSET_URL" ] && break
    echo "  upload attempt $TRY failed, retrying..."
done
[ -n "$ASSET_URL" ] || { echo "FATAL: bundle asset upload failed" >&2; exit 1; }
curl -sS -f -X POST \
    -H "Authorization: Bearer $GITHUB_TOKEN" \
    -H "Content-Type: text/x-shellscript" \
    --data-binary "@$INSTALLER" \
    "$UP_URL?name=install_cli.sh" >/dev/null
echo "  bundle:  $ASSET_URL"
echo "  script:  https://github.com/suedenglehem/jrottenberg-ffmpeg-sm_75_120/releases/download/$TAG/install_cli.sh"

echo "== [5/5] done"
echo "NEXT: commit the stamped $INSTALLER, then sync it + docs into thorn AND parent."
echo "      Users get the script from THIS release (/releases/latest/download/install_cli.sh);"
echo "      the in-repo copies are the maintainer source (the fass repo is private)."
