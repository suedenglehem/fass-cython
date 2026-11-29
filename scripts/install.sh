#!/usr/bin/env bash
# fass installer — one front door for BOTH deployments:
#
#   1. docker      the full stack (web UI + API + worker + db + streams)
#                  via setup.sh — the battle-tested installer; needs docker.
#   2. dockerless  the per-user CLI + web UI with NO admin rights and no
#                  docker, via install_cli.sh (Linux x86_64 only).
#
# Two ways to answer its questions:
#
#   ./install.sh                                  # interactive: asks the
#                                                 # mode, then the settings
#   ./install.sh --config install.yaml            # all settings from a
#                                                 # file, zero questions
#   ./install.sh --config install.yaml --dry-run  # print what WOULD run
#
# See install.yaml.example next to this script for every key + comments.
# Extra arguments are passed through to the chosen sub-installer.
#
# mode: docker     -> runs ./setup.sh   <flag mapping below> --yes
#   ui_port->--ui-port  http_port->--http-port  bind->--bind
#   input->--input  output->--output  log->--log  config->--config
#   scores->--scores  gpu_pin->--gpu-pin  upgrade:true->--upgrade
#   no_llm:true->--no-llm  else llm_url->--llm (llm_api_key->--api-key,
#   llm_model->--model, llm_timeout->--timeout)
#   db_host(+db_port/db_user/db_password/db_name): setup.sh has no custom-db
#   flags, so the db section is written into the config folder's
#   config.json afterwards and the stack is restarted to pick it up.
#
# mode: dockerless -> runs scripts/install_cli.sh
#   prefix->--prefix  offline->--offline  add_path:true->--add-path
#   no_ui:true->--no-ui
#   llm_url/llm_model/llm_api_key: merged into <prefix>/.fass-config.json
#   after the install (the config file owns the rest).
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE=""
DRY_RUN=0
MODE_FORCED=""
PASS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --config)   CONFIG_FILE="$2"; shift 2 ;;
        --mode)     MODE_FORCED="$2"; shift 2 ;;
        --dry-run)  DRY_RUN=1; shift ;;
        --help|-h)  sed -n '2,33p' "$0"; exit 0 ;;
        *)          PASS+=("$1"); shift ;;
    esac
done

[ "$(uname -s)" = Linux ] || { echo "error: fass installs on Linux only." >&2; exit 1; }

# ---- yaml reader: flat "key: value" lines (comments with #, quotes ok) ----
# Nested YAML is deliberately NOT accepted: one level, and a typo in a key
# name is a hard error instead of a silently ignored setting.
declare -A V=()
read_yaml() {
    local f="$1" line key val
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%%#*}"
        [[ "$line" =~ ^[[:space:]]*$ ]] && continue
        [[ "$line" =~ ^[[:space:]] ]] && { echo "error: $f: nested/indented line: $line" >&2; exit 1; }
        [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*:[[:space:]]*(.*)$ ]] ||
            { echo "error: $f: not a 'key: value' line: $line" >&2; exit 1; }
        key="${BASH_REMATCH[1]}"; val="${BASH_REMATCH[2]}"
        val="${val%"${val##*[![:space:]]}"}"          # trim trailing ws
        val="${val%\"}"; val="${val#\"}"              # strip one quote pair
        val="${val%\'}"; val="${val#\'}"
        case "$key" in
            mode|ui_port|http_port|bind|input|output|log|config|scores|gpu_pin|\
            upgrade|no_llm|llm_url|llm_api_key|llm_model|llm_timeout|\
            db_host|db_port|db_user|db_password|db_name|\
            prefix|offline|add_path|no_ui) V[$key]="$val" ;;
            *) echo "error: $f: unknown key '$key' (see install.yaml.example)" >&2; exit 1 ;;
        esac
    done < "$f"
}
if [ -n "$CONFIG_FILE" ]; then
    [ -f "$CONFIG_FILE" ] || { echo "error: no such config file: $CONFIG_FILE" >&2; exit 1; }
    read_yaml "$CONFIG_FILE"
fi

g()  { printf '%s' "${V[$1]:-}"; }          # get value
b?(){ local v="${V[$1]:-}"; [ "$v" = true ] || [ "$v" = yes ] || [ "$v" = 1 ]; }

run() {  # print + (unless --dry-run) execute
    echo "  + $*"
    [ $DRY_RUN = 1 ] || "$@"
}

# ---- pick the mode --------------------------------------------------------
MODE="${MODE_FORCED:-$(g mode)}"
if [ -z "$MODE" ]; then
    if [ -n "$CONFIG_FILE" ]; then
        echo "error: $CONFIG_FILE has no 'mode:' key (docker | dockerless)." >&2; exit 1
    fi
    echo "How will fass be installed?"
    echo "  1) docker      — the full stack: web UI + API + worker + database"
    echo "                   (needs docker; the recommended deployment)"
    echo "  2) dockerless  — per-user CLI + web UI: no admin rights, no docker,"
    echo "                   everything inside one folder (Linux x86_64)"
    REPLY=""
    while [ -z "$REPLY" ]; do
        printf 'Choose [1/2] (default 1): '; read -r REPLY || REPLY=1
        case "$REPLY" in 1|docker) MODE=docker ;; 2|dockerless) MODE=dockerless ;;
            *) echo "answer 1 or 2." ;; esac
    done
fi
[ "$MODE" = docker ] || [ "$MODE" = dockerless ] ||
    { echo "error: mode must be docker or dockerless (got '$MODE')." >&2; exit 1; }

# ---- ask a question (default shown, empty answer = default) --------------
ask() { # ask VAR "prompt" "default" [hidden]
    local name="$1" prompt="$2" def="$3" hidden="${4:-}" cur ans
    cur="${V[$name]:-}"
    while :; do
        if [ -n "$hidden" ]; then printf '%s' "$prompt"
        else printf '%s' "$prompt [${cur:-$def}]: "; fi
        if [ -n "$hidden" ]; then
            IFS= read -rs ans || ans=""
            printf '\n'
            [ -n "$ans" ] || ans="$cur"
        else
            read -r ans || ans=""
            [ -n "$ans" ] || ans="${cur:-$def}"
        fi
        V[$name]="$ans"; return 0
    done
}
askyn() { # askyn VAR "prompt" true|false  -> value true/false
    local name="$1" prompt="$2" def="$3" a dflt
    if [ "$def" = true ]; then dflt="Y/n"; else dflt="y/N"; fi
    printf '%s [%s]: ' "$prompt" "$dflt"
    read -r a || a=""
    case "$a" in [yY]*) V[$name]=true ;; "" ) V[$name]=$def ;; *) V[$name]=false ;; esac
}

# =========================== docker mode ==================================
if [ "$MODE" = docker ]; then
    if [ -z "$CONFIG_FILE" ]; then
        # No file: setup.sh's own interview is the docker interview — it
        # knows every question (ports, bind, folders, LLM, database) and
        # their on-disk defaults. Hand over.
        echo ">> docker install — handing over to setup.sh (its own interview)"
        exec "$DIR/../setup.sh" ${PASS[@]+"${PASS[@]}"}
    fi
    [ ${#PASS[@]} -gt 0 ] && echo "note: pass-through args ${PASS[*]} go to setup.sh"
    echo ">> docker install (from $CONFIG_FILE)"
    args=(--yes)
    [ -n "$(g ui_port)" ]   && args+=(--ui-port   "$(g ui_port)")
    [ -n "$(g http_port)" ] && args+=(--http-port "$(g http_port)")
    [ -n "$(g bind)" ]      && args+=(--bind      "$(g bind)")
    [ -n "$(g input)" ]     && args+=(--input     "$(g input)")
    [ -n "$(g output)" ]    && args+=(--output    "$(g output)")
    [ -n "$(g log)" ]       && args+=(--log       "$(g log)")
    [ -n "$(g config)" ]    && args+=(--config    "$(g config)")
    [ -n "$(g scores)" ]    && args+=(--scores    "$(g scores)")
    [ -n "$(g gpu_pin)" ]   && args+=(--gpu-pin   "$(g gpu_pin)")
    b? upgrade              && args+=(--upgrade)
    if b? no_llm; then
        args+=(--no-llm)
    else
        [ -n "$(g llm_url)" ] && args+=(--llm "$(g llm_url)")
        [ -n "$(g llm_api_key)" ] && args+=(--api-key "$(g llm_api_key)")
        [ -n "$(g llm_model)" ]   && args+=(--model   "$(g llm_model)")
        [ -n "$(g llm_timeout)" ] && args+=(--timeout "$(g llm_timeout)")
    fi
    run "$DIR/../setup.sh" "${args[@]}" ${PASS[@]+"${PASS[@]}"}

    # custom database: setup.sh flags cover everything except a non-default
    # db — merge the db block into the config folder and restart the stack
    if [ -n "$(g db_host)" ]; then
        CFGDIR="$(g config)"; CFGDIR="${CFGDIR:-$DIR/docker-data/config}"
        echo ">> writing the custom db section into $CFGDIR/config.json"
        if [ $DRY_RUN = 0 ]; then
            export DB_HOST="$(g db_host)" DB_PORT="$(g db_port)" DB_USER="$(g db_user)" \
                   DB_PASS="$(g db_password)" DB_NAME="$(g db_name)"
            CFGDIR="$CFGDIR" python3 - <<'PYEOF'
import json, os
p = os.path.join(os.environ["CFGDIR"], "config.json")
cfg = json.load(open(p)) if os.path.exists(p) else {}
db = cfg.setdefault("db", {})
db["engine"] = "postgres"
db.update({"host": os.environ["DB_HOST"]})
for k_env, k_db in (("DB_PORT","port"),("DB_USER","user_name"),
                    ("DB_PASS","password"),("DB_NAME","database")):
    v = os.environ.get(k_env, "")
    if v: db[k_db] = v
if "port" in db: db["port"] = int(db["port"])
json.dump(cfg, open(p, "w"), indent=2)
print("  db section written")
PYEOF
            docker restart fass fass-worker >/dev/null && echo "  stack restarted"
        fi
    fi
    exit 0
fi

# ========================= dockerless mode ================================
if [ "$MODE" = dockerless ]; then
    if [ -z "$CONFIG_FILE" ]; then
        echo ">> dockerless install — answering the questions now"
        ask prefix "install folder" "$HOME/.local/share/fass"
        ask offline "offline download folder (empty = fetch from GitHub)" ""
        askyn no_ui "install the CLI only (skip web UI dependencies)?" false
        askyn add_path "add the fass command to PATH (~/.bashrc)?" false
        askyn has_llm "configure an LLM validator now?" true
        if [ "${V[has_llm]}" = true ]; then
            ask llm_url "LLM base URL (OpenAI-compatible, empty = none)" ""
            ask llm_model "model name" ""
            ask llm_api_key "API key (empty = none)" "" hidden
        fi
    fi
    args=()
    [ -n "$(g prefix)" ]   && args+=(--prefix  "$(g prefix)")
    [ -n "$(g offline)" ]  && args+=(--offline "$(g offline)")
    b? add_path            && args+=(--add-path)
    b? no_ui               && args+=(--no-ui)
    run "$DIR/install_cli.sh" "${args[@]}" ${PASS[@]+"${PASS[@]}"}

    PREFIX="$(g prefix)"; PREFIX="${PREFIX/#\~/$HOME}"; PREFIX="${PREFIX:-$HOME/.local/share/fass}"
    if [ -n "$(g llm_url)" ]; then
        echo ">> writing the llm section into $PREFIX/.fass-config.json"
        # the config schema is strict (extra="forbid"): the llm block is
        # provider/host/scheme/port — a "url" key would fail validation,
        # so the URL from the yaml/answer is parsed into those fields
        [ $DRY_RUN = 1 ] || "$PREFIX/python/bin/python3.12" - \
            "$PREFIX/.fass-config.json" "$(g llm_url)" "$(g llm_model)" \
            "$(g llm_api_key)" "$(g llm_timeout)" <<'PYEOF'
import json, sys
from urllib.parse import urlsplit
p, url, model, key, timeout = sys.argv[1:6]
u = urlsplit(url if "://" in url else "http://" + url)
cfg = json.load(open(p))
llm = {"provider": "openai", "scheme": u.scheme or "http",
       "host": u.hostname or url}
if u.port:
    llm["port"] = u.port
elif u.scheme == "https":
    llm["port"] = 443
if model:    llm["model"]    = model
if key:      llm["api_key"]  = key
if timeout:  llm["timeout"]  = int(timeout)
cfg["llm"] = llm
json.dump(cfg, open(p, "w"), indent=2)
print("  llm section written: %s://%s%s" % (
    llm["scheme"], llm["host"], (":" + str(llm["port"])) if "port" in llm else ""))
PYEOF
    fi
    exit 0
fi
