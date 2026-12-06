#!/usr/bin/env bash
# Ship a console image to the container that runs it, and prove the recreate
# came up. Runs on i3, in the deployment directory, after the image is loaded
# there (`docker save … | ssh … 'docker load'` — see deploy/innotel/README.md).
#
#   ./release.sh asterisk-console:2026-12-06-0f5bdfe --commit 0f5bdfe
#
# What it does, in this order:
#
#   1. refuses to pin a tag that is not on this host (a failed load or transfer);
#   2. refuses to pin an image whose commit it cannot name, so the health check
#      below has something to compare against;
#   3. backs up .env, then rewrites only CONSOLE_IMAGE and SOURCE_COMMIT in it
#      (SESSION_SECRET, ADMIN_PASSWORD and PLATFORM_KEY stay untouched);
#   4. `docker compose up -d`, bounded — a wedged daemon must not hang a release;
#   5. polls http://127.0.0.1:<port>/api/health until it reports ok *and* the
#      commit the .env pinned;
#   6. if it does not come up: prints the container states and the last log
#      lines, puts the previous pin back, recreates, and says whether the old
#      build answers. It never leaves .env naming a build that was not seen
#      healthy.
#
# A wedged `up -d` is the one failure that is not retried: a rollback recreate
# would wait on the same daemon, so that path prints the diagnostics once,
# restores the pin (unless --no-rollback) without recreating again, and says the
# console is down until the container is cleared by hand.
#
#   --commit <sha>       the commit the image carries (default: the image's
#                        org.opencontainers.image.revision label); a short sha
#                        is compared by prefix
#   --port <port>        published console port (default 8082, CONSOLE_PORT)
#   --wait <seconds>     how long health may take (default 120)
#   --recreate-wait <s>  how long `compose up -d` may take (default 240)
#   --no-rollback        keep the new pin when health fails or the daemon wedges
#   --dry-run            check the tag, commit and compose file, change nothing
#
# Exit: 0 shipped and seen healthy; 1 the recreate failed (rolled back unless
# --no-rollback); 2 nothing was changed (bad argument, missing file, no image).
set -euo pipefail

DEPLOY=${CONSOLE_DEPLOY:-/root/deploy/asterisk-console}
PORT=${CONSOLE_PORT:-8082}
IMAGE=
COMMIT=
HEALTH_WAIT=120
RECREATE_WAIT=240
ROLLBACK=1
DRY=0

die() { echo "release: $*" >&2; exit 2; }

# Every .env read is relative to DEPLOY, so it has to be absolute before the
# script cd's into it — CONSOLE_DEPLOY=./deploy otherwise reads ./deploy twice.
case "$DEPLOY" in
  /*) ;;
  *) DEPLOY="$PWD/${DEPLOY#./}" ;;
esac

envval() { sed -nE "s/^$1=(.*)$/\1/p" "$DEPLOY/.env" | tail -1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --commit|--port|--wait|--recreate-wait)
      [ $# -ge 2 ] || die "$1 needs a value"
      case "$1" in
        --commit) COMMIT=$2 ;;
        --port) PORT=$2 ;;
        --wait) HEALTH_WAIT=$2 ;;
        --recreate-wait) RECREATE_WAIT=$2 ;;
      esac
      shift 2 ;;
    --no-rollback) ROLLBACK=0; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; exit 0 ;;
    -*) die "unknown argument $1" ;;
    *) [ -z "$IMAGE" ] || die "one image tag at a time (already have $IMAGE)"; IMAGE=$1; shift ;;
  esac
done

[ -n "$IMAGE" ] || die "no image tag given: ./release.sh asterisk-console:<date>-<sha> --commit <sha>"
cd "$DEPLOY" 2>/dev/null || die "no $DEPLOY (CONSOLE_DEPLOY overrides the path)"
[ -f docker-compose.yml ] || die "$DEPLOY/docker-compose.yml is missing; copy deploy/innotel/docker-compose.yml here"
[ -f .env ] || die "$DEPLOY/.env is missing; the pin and the image tag live there"

# A pin is a promise the image exists on this host. Verifying it here is what
# turns a half-finished transfer into a refusal instead of a stopped console.
docker image inspect "$IMAGE" >/dev/null 2>&1 ||
  die "$IMAGE is not on this host; docker load it before releasing it"

if [ -z "$COMMIT" ]; then
  COMMIT=$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$IMAGE" 2>/dev/null || true)
fi
[ -n "$COMMIT" ] ||
  die "$IMAGE carries no revision label and no --commit was given, so /api/health could not be
       checked against it. Build with --build-arg SOURCE_COMMIT=\$(git rev-parse HEAD), or pass
       --commit <sha>."

OLD_IMAGE=$(envval CONSOLE_IMAGE)
OLD_COMMIT=$(envval SOURCE_COMMIT)
WANT=$(printf '%s' "$COMMIT" | cut -c1-7)

echo "release: $IMAGE as $WANT (was ${OLD_IMAGE:-none} ${OLD_COMMIT:+as ${OLD_COMMIT:0:7}})"

# Only these two lines, in whichever file is given. A `printf >` would drop
# SESSION_SECRET, ADMIN_PASSWORD and PLATFORM_KEY, which keep logins and the
# platform mirror working.
pin_into() {
  local file=$1 tag=$2 sha=$3
  sed -i -e "s|^CONSOLE_IMAGE=.*|CONSOLE_IMAGE=$tag|" -e "s|^SOURCE_COMMIT=.*|SOURCE_COMMIT=$sha|" "$file"
  grep -qx "CONSOLE_IMAGE=$tag" "$file" || printf 'CONSOLE_IMAGE=%s\n' "$tag" >> "$file"
  grep -qx "SOURCE_COMMIT=$sha" "$file" || printf 'SOURCE_COMMIT=%s\n' "$sha" >> "$file"
}

# The compose file has to read the pin, not ignore it and fall back to its own
# default tag. Resolved against a copy of .env, so a dry run can answer it too
# and a refusal changes nothing.
resolved_image() {
  docker compose --env-file "${1:-.env}" config 2>/dev/null |
    sed -nE 's/^ *image: *(.*)$/\1/p' | head -1
}

check_compose() {
  local tmp have
  tmp=$(mktemp)
  cp -p .env "$tmp"
  pin_into "$tmp" "$IMAGE" "$COMMIT"
  have=$(resolved_image "$tmp")
  rm -f "$tmp"
  [ -z "$have" ] || [ "$have" = "$IMAGE" ] ||
    die "compose resolves image '$have', not '$IMAGE'; the file is not reading CONSOLE_IMAGE. Nothing was changed."
  printf '%s' "$have"
}

HAVE_IMAGE=$(check_compose)

if [ "$DRY" = 1 ]; then
  echo "release: CONSOLE_IMAGE=$IMAGE"
  echo "release: SOURCE_COMMIT=$COMMIT"
  echo "release: compose resolves '${HAVE_IMAGE:-unknown}'"
  echo "release: would run: docker compose up -d; then http://127.0.0.1:$PORT/api/health within ${HEALTH_WAIT}s"
  echo "release: dry run, nothing changed."
  exit 0
fi

BAK=".env.bak-release-$(date -u +%Y%m%dT%H%M%SZ)"
cp -p .env "$BAK"
pin_into .env "$IMAGE" "$COMMIT"

# The recreate. Bounded on purpose: on 2026-12-06 compose renamed the running
# container out of the way and dockerd took minutes to remove it, so `up -d`
# sat there while the console answered nothing.
recreate() {
  local rc=0
  timeout "$RECREATE_WAIT" docker compose up -d || rc=$?
  if [ "$rc" = 124 ]; then
    echo "release: docker compose up -d was still running after ${RECREATE_WAIT}s — the daemon is wedged, not building." >&2
  elif [ "$rc" != 0 ]; then
    echo "release: docker compose up -d failed (exit $rc)" >&2
  fi
  return "$rc"
}

# ok:true *and* the pinned commit. A container that answers with the older build
# is exactly the half-recreated state this script exists to catch.
probe() {
  local want=$1 deadline=$((SECONDS + HEALTH_WAIT)) body got last=no-answer
  while :; do
    body=$(curl -fsS --max-time 5 "http://127.0.0.1:$PORT/api/health" 2>/dev/null || true)
    if printf '%s' "$body" | grep -q '"ok":true'; then
      got=$(printf '%s' "$body" | sed -nE 's/.*"commit" *: *"([^"]*)".*/\1/p')
      if [ "${got:0:${#want}}" = "$want" ]; then
        printf '%s\n' "$body"
        return 0
      fi
      last="health answered commit '${got:-none}', expected $want"
    else
      last=${body:-no answer on 127.0.0.1:$PORT}
    fi
    [ "$SECONDS" -lt "$deadline" ] || { echo "release: not healthy within ${HEALTH_WAIT}s: $last" >&2; return 1; }
    sleep 2
  done
}

diagnose() {
  {
    echo "release: --- compose ps ---"
    docker compose ps -a
    echo "release: --- containers that own the name ---"
    docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}' | grep 'asterisk-console' || true
    echo "release: --- last log lines ---"
    docker logs --tail 30 asterisk-console 2>&1 || true
  } >&2 || true

  # The shape of the 2026-12-06 failure: compose renamed the old container to
  # <id>_asterisk-console, dockerd killed it, and it stayed Dead — still owning
  # the name and the port — while the console answered nothing.
  local leftover
  leftover=$(docker ps -a --format '{{.Names}}' | grep -E '(^|_)asterisk-console$' | grep -vx 'asterisk-console' || true)
  if [ -n "$leftover" ]; then
    {
      echo "release: a container the recreate renamed is still on the host:"
      printf 'release:   %s\n' $leftover
      echo "release: it keeps the name and port until dockerd finishes removing it. If it does not go:"
      echo "release:   docker ps -a --filter name=asterisk-console    # wait for the Dead row to disappear"
      echo "release:   pgrep -af 'docker compose up'                  # stop a compose that is still waiting"
      echo "release:   cd $DEPLOY && docker compose up -d             # then recreate by hand"
    } >&2
  fi
}

echo "release: recreate"
rec_rc=0
recreate || rec_rc=$?

# A daemon that cannot finish `up -d` will not finish a second one either, and the
# rollback recreate below would hang exactly the same way — which is how the
# 2026-12-06 outage got longer. Report the wedge once, put the pin back, and say
# plainly that the console is down rather than waiting on docker again.
if [ "$rec_rc" = 124 ]; then
  diagnose
  if [ "$ROLLBACK" = 0 ]; then
    echo "release: --no-rollback, so .env keeps $IMAGE although no container was recreated; its pin stays unverified." >&2
  else
    cp -p "$BAK" .env
    echo "release: .env is back on ${OLD_IMAGE:-what it held before}; no rollback recreate was attempted." >&2
  fi
  echo "release: the console is DOWN until the container above is cleared by hand." >&2
  exit 1
fi

if [ "$rec_rc" != 0 ] || ! probe "$WANT"; then
  diagnose
  if [ "$ROLLBACK" = 0 ]; then
    echo "release: --no-rollback, so .env keeps $IMAGE and its pin stays unverified." >&2
    exit 1
  fi
  if [ -z "$OLD_IMAGE" ] || [ -z "$OLD_COMMIT" ]; then
    echo "release: the previous pin is incomplete (image '${OLD_IMAGE:-none}', commit '${OLD_COMMIT:-none}'), so a rollback could not be checked; the console is down until the recreate above is fixed by hand." >&2
    exit 1
  fi
  echo "release: rolling the pin back to $OLD_IMAGE" >&2
  cp -p "$BAK" .env
  if recreate && probe "$(printf '%s' "$OLD_COMMIT" | cut -c1-7)"; then
    echo "release: console answers :$PORT as the previous build; .env is back on $OLD_IMAGE." >&2
  else
    echo "release: the console is NOT answering, even on the previous image. It is down until it is fixed by hand:" >&2
    echo "release:   cd $DEPLOY && docker compose ps -a && docker logs --tail 50 asterisk-console" >&2
  fi
  exit 1
fi

echo "release: healthy — $IMAGE is what :$PORT answers"
docker ps --filter name=^asterisk-console$ --format 'release: {{.Names}}\t{{.Image}}\t{{.Status}}' || true
echo "release: .env backup: $DEPLOY/$BAK"
