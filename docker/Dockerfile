# syntax=docker/dockerfile:1
# The PUBLIC fass image: fully code-stripped, Cython-compiled.
#
# Base = the shipped runtime (FFmpeg git master from
# boris271142/ffmpeg-sm_75_120:latest — vca + bit-exact vca_cuda,
# RIST, CUDA libvmaf — plus tsduck + bento4 + the /opt/venv dependency
# set), pinned to the latest release. This layer adds ONLY the compiled
# wheel (+ the /opt/play2 script refresh); when the ffmpeg base itself
# changes, rebuild the FULL image from the dev repo's docker/Dockerfile
# first and strip on top of that instead — as in the 2026-12-04 base
# move: Dede rebuilt ffmpeg-sm_75_120:latest to the FFmpeg 9.1-line
# snapshot git-2026-12-03-2c28a8c (six extra codec libs: davs2, xevd,
# zvbi, fdk-xhe-aac, svtjpegxs, vvenc), so this stack is stripped on
# that fresh full build (tagged …:v1.618033.8d23d15-full locally,
# NEVER pushed) and the pin below is that release's stripped output.
# This layer adds ONLY the
# compiled wheel and then removes every readable source:
#   * site-packages: the source-bearing `pip install .` of the base is
#     uninstalled, and fass is reinstalled from the wheel (.py=0, .so=41);
#   * /work/fass + build/ + egg-info (the .py/.c tree baked by the dev
#     build) are deleted — the server then imports compiled modules only.
# Nothing else changes: entrypoint, CMD (`fass serve ...` console script,
# which the wheel provides), ports, volumes and the reported version are
# identical to the base release.
#
# Build from the REPO ROOT (the wheel lives in wheel/):
#   docker build -f docker/Dockerfile -t boris271142/fass:stripped .
# Proof of stripping after any rebuild (both counts must be 0):
#   docker run --rm --entrypoint sh <tag> -c \
#     'find / -xdev -path /proc -prune -o -name "*.py" -path "*fass*" -print | wc -l
#      find /work -name "*.c" 2>/dev/null | wc -l'
FROM boris271142/fass:v1.618033.2056a77-full

# NB: keep the wheel's ORIGINAL filename — pip rejects a renamed .whl
# ("not a valid wheel filename"), so it lands in /tmp/ under its own name.
COPY wheel/fass-0.1.0-cp312-cp312-linux_x86_64.whl /tmp/
RUN /opt/venv/bin/pip uninstall -y fass \
    && /opt/venv/bin/pip install --no-cache-dir --no-deps /tmp/fass-0.1.0-cp312-cp312-linux_x86_64.whl \
    && rm -rf /work/fass /work/build /work/fass.egg-info /tmp/fass-0.1.0-*.whl \
    && /opt/venv/bin/python - <<'PYCHECK'
import importlib.util, pathlib
origin = pathlib.Path(importlib.util.find_spec("fass").origin)
assert origin.suffix == ".so" and ".cpython-312" in origin.name, \
    f"image is NOT stripped: fass resolves to {origin}"
print("dockerfile check: fass resolves to", origin)
PYCHECK

# play2: the 2026-12-01 merge's Windows-line hardening (CRLF-safe ffprobe,
# quoted fontfile paths — Linux no-ops) must replace the copies baked into
# the base: fass.api._play2_script() checks /opt/play2/<name> FIRST, so a
# stale copy there would shadow the new package copy. Byte-identical to
# tests/double_view/*.sh in the dev repo (LF endings).
COPY --chmod=0755 docker/play2/sbs_hls_cpu.sh docker/play2/sbs_hls_nvidia.sh /opt/play2/
