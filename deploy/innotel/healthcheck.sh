#!/usr/bin/env bash
# healthcheck.sh — flag the console when it stops answering, or answers as a
# build other than the one its .env pins.
#
# Runs unattended on i3 from console-health.timer (every two minutes, one file
# over in this directory) and by hand:
#
#   ./healthcheck.sh              check, log, and alert on change
#   ./healthcheck.sh --status     one line, exit 1 when unhealthy, no side effects
#   ./healthcheck.sh --no-notify  check and log, never alert
#
# Two things count as unhealthy:
#
#   1. http://127.0.0.1:<port>/api/health does not answer, or answers without
#      "ok":true. That is the 2026-12-06 shape: compose renamed the running
#      container, dockerd killed it, and it sat Dead still owning the name and
#      the port, so the console answered nothing while everything looked up.
#   2. it answers, but its "commit" is not the SOURCE_COMMIT in .env. The
#      container then runs a build nobody pinned — a plain `docker compose up -d`
#      against a stale .env, or a recreate that started a different image than
#      the one that was tested. The release only checks this once, at release
#      time; this is the check that keeps checking.
#
# Alerting is on change with a reminder, the shape telno-health.sh uses: notify()
# comes from /usr/local/lib/telno/notify.sh (estate ntfy first, then
# ALERT_WEBHOOK / ALERT_NTFY_TOPIC from /root/coolify-health.env). A host with no
# channel still runs: the line goes to the journal and /var/log/console-health.log
# and the exit status is 1.
#
# Exit: 0 healthy; 1 unhealthy; 2 could not run (no .env, no curl, no docker).
set -uo pipefail

DEPLOY=${CONSOLE_DEPLOY:-/root/deploy/asterisk-console}
PORT=${CONSOLE_PORT:-8082}
CONTAINER=${CONSOLE_CONTAINER:-asterisk-console}
PROBE_TIMEOUT=${CONSOLE_PROBE_TIMEOUT:-10}
STATE_DIR=${CONSOLE_HEALTH_STATE:-/var/lib/console-health}
LOG=${CONSOLE_HEALTH_LOG:-/var/log/console-health.log}
REMIND_SECONDS=${REMIND_SECONDS:-21600}
NOTIFY=1
STATUS_ONLY=0

while [ $# -gt 0 ]; do
    case "$1" in
        --status) STATUS_ONLY=1 ;;
        --no-notify) NOTIFY=0 ;;
        -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "healthcheck: unknown argument $1" >&2; exit 2 ;;
    esac
    shift
done

log() {
    local line
    line="$(date -Is) $*"
    printf '%s\n' "$line"
    [ "$STATUS_ONLY" = 1 ] && return 0
    printf '%s\n' "$line" >>"$LOG" 2>/dev/null || true
}

if [ -r /root/coolify-health.env ]; then
    set -a
    # shellcheck disable=SC1091
    . /root/coolify-health.env
    set +a
fi
if [ "$NOTIFY" = 1 ] && [ "$STATUS_ONLY" = 0 ] && [ -r /usr/local/lib/telno/notify.sh ]; then
    # shellcheck disable=SC1091
    . /usr/local/lib/telno/notify.sh
else
    notify() { log "NOTIFY [$1] $2"; }
fi

command -v curl >/dev/null 2>&1 || { echo "CANNOT RUN: curl is missing" >&2; exit 2; }
[ -r "$DEPLOY/.env" ] || { echo "CANNOT RUN: $DEPLOY/.env is not readable" >&2; exit 2; }

pin() { sed -nE "s/^$1=(.*)$/\1/p" "$DEPLOY/.env" | tail -1; }
IMAGE=$(pin CONSOLE_IMAGE)
WANT=$(pin SOURCE_COMMIT)
[ -n "$WANT" ] || { echo "CANNOT RUN: $DEPLOY/.env has no SOURCE_COMMIT to compare against" >&2; exit 2; }

# The commit the console says it is running, or the reason it could not say.
body=$(curl -fsS --max-time "$PROBE_TIMEOUT" "http://127.0.0.1:$PORT/api/health" 2>/dev/null)
curl_rc=$?
got=$(printf '%s' "$body" | sed -nE 's/.*"commit" *: *"([^"]*)".*/\1/p')

# A container that owns the name and still has no port to answer on is the wedge;
# naming it here saves the reader a second round trip.
container_state() {
    command -v docker >/dev/null 2>&1 || { printf 'docker not on PATH'; return; }
    local row
    row=$(docker ps -a --filter "name=^${CONTAINER}$" --format '{{.Status}}' 2>/dev/null | head -1)
    printf '%s' "${row:-no container named $CONTAINER}"
}

problem=""
if [ "$curl_rc" != 0 ] || [ -z "$body" ]; then
    problem="the console is down: nothing answered http://127.0.0.1:$PORT/api/health within ${PROBE_TIMEOUT}s"
elif ! printf '%s' "$body" | grep -q '"ok":true'; then
    problem="the console answered but is not healthy: $body"
elif [ -z "$got" ]; then
    problem="the console answered without naming a commit: $body"
elif [ "${got:0:${#WANT}}" != "$WANT" ] && [ "${WANT:0:${#got}}" != "$got" ]; then
    problem="the console answers as commit $got but $DEPLOY/.env pins $WANT (${IMAGE:-no image pinned})"
fi

if [ -z "$problem" ]; then
    if [ "$STATUS_ONLY" = 1 ]; then
        printf 'console-health: ok — :%s answers %s\n' "$PORT" "${got:0:7}"
    else
        log "console-health: ok — :$PORT answers ${got:0:7} ($CONTAINER: $(container_state))"
    fi
    # Recovery is a change like any other: say it once, then go quiet.
    if [ "$STATUS_ONLY" = 0 ] && [ -s "$STATE_DIR/failing" ]; then
        notify "console is answering again" "192.168.1.53:$PORT answers ${got:0:7}, as $DEPLOY/.env pins."
        : >"$STATE_DIR/failing"
    fi
    exit 0
fi

detail="$problem; $CONTAINER: $(container_state)"

if [ "$STATUS_ONLY" = 1 ]; then
    printf 'console-health: %s\n' "$detail"
    exit 1
fi

log "console-health: $detail"

if [ "$NOTIFY" = 1 ]; then
    mkdir -p "$STATE_DIR" 2>/dev/null || true
    previous=$(cat "$STATE_DIR/failing" 2>/dev/null || true)
    now=$(date +%s)
    last=$(cat "$STATE_DIR/last-notify" 2>/dev/null || echo 0)
    if [ "$detail" != "$previous" ] || [ $((now - last)) -ge "$REMIND_SECONDS" ]; then
        if [ "$detail" = "$previous" ]; then
            notify "console still unhealthy" "$detail (reminder)"
        else
            notify "console unhealthy" "$detail"
        fi
        printf '%s\n' "$detail" >"$STATE_DIR/failing"
        printf '%s\n' "$now" >"$STATE_DIR/last-notify"
    fi
fi

exit 1
