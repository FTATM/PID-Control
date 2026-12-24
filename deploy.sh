#!/usr/bin/env bash
set -euo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ============================================================================
# PID one-command deploy & upgrade (Linux / WSL / Git Bash)
# Needs only: docker-compose.prod.yml, .env.example and deploy.sh in one folder
# Same steps as deploy.ps1: change both files together.
# Usage:
#   ./deploy.sh                     # install, or upgrade to the newest image of APP_VERSION in .env
#   ./deploy.sh --version 1.1.0     # pin a release (git tag v1.1.0 = image 1.1.0)
#   ./deploy.sh --version latest    # follow master again
#   ./deploy.sh --build             # build from source with docker-compose.yml (needs a git checkout)
#   ./deploy.sh --down              # prepare everything, then stop the containers
#   ./deploy.sh --refresh-env       # rewrite .env in the layout of .env.example; all values are kept, the old file is backed up
# ============================================================================

# ----------------------------------------------------------------------------
# 1. SETTINGS (true / false)
# ----------------------------------------------------------------------------
DEPLOY_APP_VERSION=""        # "" = keep APP_VERSION of .env; set it to write that version on every run (same as --version)
AUTO_UP_AFTER_DEPLOY=true    # false (--down) = docker compose down when the deploy is finished
AUTO_GENERATE_SECRETS=true   # Fill an empty DB_PASS with a random value, on a first install only
SYNC_MISSING_ENV_KEYS=true   # Add keys that are new in .env.example to an existing .env (values are never changed)
BUILD_LOCALLY=false          # true (--build) = build the images here instead of pulling them
PRUNE_OLD_IMAGES=true        # Remove replaced (untagged) PID images; images of other projects are left alone
READY_TIMEOUT=180            # Seconds to wait until the website answers
REFRESH_ENV=false

usage() { sed -n '/^# Usage:/,/^# ====/p' "${BASH_SOURCE[0]}" | sed -e '/^# ====/d' -e 's/^# \{0,1\}//'; }
info()  { echo "==> $*"; }
warn()  { echo "WARNING: $*" >&2; }
die()   { echo "ERROR: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build)       BUILD_LOCALLY=true; shift ;;
    --down)        AUTO_UP_AFTER_DEPLOY=false; shift ;;
    --refresh-env) REFRESH_ENV=true; shift ;;
    --version|-v)  [[ -n "${2:-}" ]] || die "--version needs a tag, e.g. --version 1.1.0"
                   DEPLOY_APP_VERSION="$2"; shift 2 ;;
    --help|-h)     usage; exit 0 ;;
    *)             usage; die "unknown option: $1" ;;
  esac
done
# Images are tagged without the v of the git tag (v1.1.0 -> 1.1.0)
if [[ "$DEPLOY_APP_VERSION" =~ ^v[0-9] ]]; then DEPLOY_APP_VERSION="${DEPLOY_APP_VERSION#v}"; fi
[[ -z "$DEPLOY_APP_VERSION" || "$DEPLOY_APP_VERSION" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || die "invalid tag: $DEPLOY_APP_VERSION"

# Pulled images: docker-compose.prod.yml / built from source: docker-compose.yml
if [[ "$BUILD_LOCALLY" == "true" ]]; then COMPOSE_FILE_NAME=docker-compose.yml; else COMPOSE_FILE_NAME=docker-compose.prod.yml; fi
dc() { docker compose -f "$COMPOSE_FILE_NAME" "$@"; }

# ----------------------------------------------------------------------------
# Helpers
# ----------------------------------------------------------------------------
gen_secret() {
  if command -v openssl >/dev/null 2>&1; then openssl rand -hex 24
  else od -An -N24 -tx1 /dev/urandom | tr -d ' \n'; fi
}

# clean_value RAW: removes quotes, or a comment after the value (KEY=value   # note) as docker compose does
clean_value() {
  local val="${1%$'\r'}"
  if [[ "$val" == \"*\" || "$val" == \'*\' ]]; then printf '%s' "${val:1:${#val}-2}"; return; fi
  val="$(sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//' <<< "$val")"
  printf '%s' "$val"
}

# get_env KEY [FILE]: value of the last active KEY= line
get_env() {
  local line
  line="$(grep -E "^$1=" "${2:-.env}" 2>/dev/null | tail -n 1 || true)"
  clean_value "${line#*=}"
}

append_env() {
  [[ -z "$(tail -c 1 .env)" ]] || echo >> .env   # last line may lack a newline
  printf '%s\n' "$1" >> .env
}

# set_env KEY VALUE: replaces the active line in place, else the commented one (#KEY=), else appends it
set_env() {
  local find="" tmp
  if grep -qE "^$1=" .env; then find="$1="; elif grep -qE "^#$1=" .env; then find="#$1="; fi
  if [[ -z "$find" ]]; then append_env "$1=$2"; return; fi
  tmp="$(FIND="$find" LINE="$1=$2" awk 'index($0, ENVIRON["FIND"]) == 1 { print ENVIRON["LINE"]; next } { print }' .env)"
  printf '%s\n' "$tmp" > .env
}

# Keys that got a new name (OLD:NEW); without this an old .env would fall back to the default version
rename_old_keys() {
  local pair old new
  for pair in IMAGE_TAG:APP_VERSION; do
    old="${pair%%:*}"; new="${pair##*:}"
    if grep -q "^$old=" .env && ! grep -q "^$new=" .env; then
      info "Renaming $old to $new in .env"
      sed -i "s/^$old=/$new=/" .env
    fi
  done
}

# ----------------------------------------------------------------------------
# 2. Checks
# ----------------------------------------------------------------------------
command -v docker >/dev/null 2>&1 || die "Docker is not installed."
docker compose version >/dev/null 2>&1 || die "Docker Compose v2 is not installed (docker compose version)."
docker info >/dev/null 2>&1 || die "Docker is not running, or this user may not use it."
[[ -f "$COMPOSE_FILE_NAME" ]] || die "$COMPOSE_FILE_NAME not found in $(pwd)."
if [[ "$BUILD_LOCALLY" == "true" && ! -f Dockerfile ]]; then
  die "--build needs the source code: git clone https://github.com/FTATM/PID-Control.git first."
fi

# ----------------------------------------------------------------------------
# 3. .env (existing values are never overwritten)
# ----------------------------------------------------------------------------
if [[ "$REFRESH_ENV" == "true" && -f .env ]]; then
  [[ -f .env.example ]] || die ".env.example not found in $(pwd)."
  BACKUP=".env.bak-$(date +%Y%m%d-%H%M%S)"
  cp -p .env "$BACKUP"
  rename_old_keys
  old="$(cat .env)"
  tr -d '\r' < .env.example > .env
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || continue
    set_env "${line%%=*}" "$(clean_value "${line#*=}")"
  done <<< "$old"
  info "Rewrote .env in the layout of .env.example. The old file is $BACKUP"
fi

if [[ ! -f .env ]]; then
  [[ -f .env.example ]] || die "Neither .env nor .env.example found in $(pwd)."
  info "Creating .env from .env.example"
  tr -d '\r' < .env.example > .env
  chmod 600 .env 2>/dev/null || true
else
  info "Using the existing .env"
  rename_old_keys
  if [[ "$SYNC_MISSING_ENV_KEYS" == "true" && -f .env.example ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      [[ "$line" =~ ^[A-Z_][A-Z0-9_]*= ]] || continue
      key="${line%%=*}"
      if ! grep -qE "^${key}=" .env; then
        info "Adding new key to .env: $key"
        append_env "$line"
      fi
    done < .env.example
  fi
fi

if [[ -n "$DEPLOY_APP_VERSION" ]]; then
  info "Setting APP_VERSION=$DEPLOY_APP_VERSION in .env"
  set_env APP_VERSION "$DEPLOY_APP_VERSION"
fi

# The password lives inside the database volume, so it must not change once it exists.
# The volume is <project>_pgdata; the project name is the folder name unless COMPOSE_PROJECT_NAME is set.
PROJECT="$(dc config 2>/dev/null | sed -n 's/^name: //p' | head -n 1 || true)"
PROJECT="${PROJECT:-${COMPOSE_PROJECT_NAME:-$(basename "$(pwd)" | tr '[:upper:]' '[:lower:]')}}"
DB_VOLUME="${PROJECT}_pgdata"
DB_EXISTS=false
if docker volume inspect "$DB_VOLUME" >/dev/null 2>&1; then DB_EXISTS=true; fi

if [[ -z "$(get_env DB_PASS)" ]]; then
  if [[ "$DB_EXISTS" == "true" ]]; then
    warn "DB_PASS is empty in .env, so Docker uses the default password postgres. If the database ($DB_VOLUME) was created with another password, put it back in .env and run this again."
  elif [[ "$AUTO_GENERATE_SECRETS" == "true" ]]; then
    info "Generating a random DB_PASS"
    set_env DB_PASS "$(gen_secret)"
  else
    die "Set DB_PASS in .env first."
  fi
fi

TAG="$(get_env APP_VERSION)"; TAG="${TAG:-latest}"
PORT="$(get_env WEB_PORT)"; PORT="${PORT:-8080}"

# ----------------------------------------------------------------------------
# 4. Get the images and start
# ----------------------------------------------------------------------------
if [[ "$BUILD_LOCALLY" == "true" ]]; then
  info "Building the images from source ($COMPOSE_FILE_NAME)"
  dc build || die "The build failed. See the messages above."
else
  info "Pulling the images (APP_VERSION=$TAG)"
  dc pull || die "Could not pull the images. Check that APP_VERSION=$TAG exists and, for a private package, that you are logged in: docker login ghcr.io"
fi

info "Starting the containers"
dc up -d --no-build --remove-orphans || die "Could not start. If a port is already in use, change WEB_PORT, DB_EXPOSE_PORT, MQTT_PORT or MQTT_WS_PORT in .env and run this again."

# ----------------------------------------------------------------------------
# 5. Wait for the website (the web container migrates the database before it answers)
# ----------------------------------------------------------------------------
info "Waiting for the website"
waited=0
until dc exec -T web php -r "exit(@file_get_contents('http://localhost/PID/pages/home.php')===false?1:0);" >/dev/null 2>&1; do
  waited=$((waited + 2))
  if (( waited >= READY_TIMEOUT )); then
    dc ps
    dc logs --tail 30 web
    die "The website did not answer within ${READY_TIMEOUT}s. See the log above."
  fi
  sleep 2
done

MIGRATE_LOG="$(dc logs --no-log-prefix web 2>/dev/null | grep -E '^(Running|Done): |^All migrations complete' | tail -n 5 || true)"
[[ -z "$MIGRATE_LOG" ]] || echo "$MIGRATE_LOG"

# ----------------------------------------------------------------------------
# 6. Clean up and finish
# ----------------------------------------------------------------------------
if [[ "$PRUNE_OLD_IMAGES" == "true" ]]; then
  docker image prune -f --filter "label=org.opencontainers.image.title=PID-Control" >/dev/null 2>&1 || true
fi

if [[ "$AUTO_UP_AFTER_DEPLOY" == "false" ]]; then
  info "Stopping the containers (--down). The data is kept."
  dc down
  info "Ready. Start it with: docker compose -f $COMPOSE_FILE_NAME up -d --no-build"
  exit 0
fi

dc ps
if [[ "$BUILD_LOCALLY" == "true" ]]; then
  info "Done: http://localhost:${PORT}/PID/  (built from source)"
else
  info "Done: http://localhost:${PORT}/PID/  (APP_VERSION=$TAG)"
fi
if [[ -z "$(get_env DEVICES_PASSWORD)" ]]; then
  warn "DEVICES_PASSWORD is empty in .env, so the Devices page is read-only. Set it, then run this again."
fi
if [[ -z "$(get_env MQTT_USER)" ]]; then
  warn "MQTT accepts connections without a password. Set MQTT_USER / MQTT_PASS in .env (and in the ESP32 firmware), then run this again."
fi
