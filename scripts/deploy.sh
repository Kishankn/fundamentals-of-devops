#!/usr/bin/env bash
set -euo pipefail

# Blue-Green deployment script:
# 1. Detect the currently active color from nginx/upstreams/active.conf.
# 2. Build and start ONLY the inactive color with the new version.
# 3. Poll /health on the new container (health-check gating).
# 4. Switch Nginx traffic only if health checks pass; otherwise keep/roll back
#    to the previous healthy color and record the event.
#
# Usage:
#   ./scripts/deploy.sh "Version 2"
#   ./scripts/deploy.sh "Version 2" --healthy=false   # Simulate broken deploy

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ACTIVE_FILE="${ROOT_DIR}/nginx/upstreams/active.conf"

VERSION="Version 2"
HEALTHY="true"

for arg in "$@"; do
  case "${arg}" in
    --healthy=true)
      HEALTHY="true"
      ;;
    --healthy=false)
      HEALTHY="false"
      ;;
    *)
      VERSION="${arg}"
      ;;
  esac
done

cd "${ROOT_DIR}"

# Ensure the baseline Blue-Green + Nginx stack is running first.
if ! docker compose ps --status running --services 2>/dev/null | grep -qx "nginx"; then
  echo "Baseline stack not running. Starting blue, green, and nginx..."
  docker compose up -d --build
fi

if grep -q "server green:5000;" "${ACTIVE_FILE}"; then
  ACTIVE_COLOR="green"
  TARGET_COLOR="blue"
else
  ACTIVE_COLOR="blue"
  TARGET_COLOR="green"
fi

# Sanitize version string into a valid Docker image tag (e.g., "Version 2" -> "version-2").
IMAGE_TAG="$(echo "${VERSION}" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+|-+$//g')"
IMAGE_TAG="${IMAGE_TAG:-latest}"

echo "Active color: ${ACTIVE_COLOR}"
echo "Deploying '${VERSION}' (healthy=${HEALTHY}) to inactive color: ${TARGET_COLOR}..."

# Pass target-specific environment variables and rebuild/recreate ONLY the
# inactive container (--no-deps keeps the active container and Nginx untouched).
if [[ "${TARGET_COLOR}" == "green" ]]; then
  export GREEN_VERSION="${VERSION}"
  export GREEN_HEALTHY="${HEALTHY}"
  export GREEN_TAG="${IMAGE_TAG}"
else
  export BLUE_VERSION="${VERSION}"
  export BLUE_HEALTHY="${HEALTHY}"
  export BLUE_TAG="${IMAGE_TAG}"
fi

docker compose build "${TARGET_COLOR}"
docker compose up -d --no-deps --force-recreate "${TARGET_COLOR}"

# Health-check gating: wait up to 16s (8 attempts * 2s) for the new container
# to answer 200 OK with status="healthy" over the Docker network.
HEALTH_PASSED="false"
for attempt in $(seq 1 8); do
  if RESPONSE="$(docker compose exec -T nginx wget -qO- "http://${TARGET_COLOR}:5000/health" 2>/dev/null)"; then
    if echo "${RESPONSE}" | grep -Eq '"status":[[:space:]]*"healthy"' && echo "${RESPONSE}" | grep -Fq "\"${VERSION}\""; then
      HEALTH_PASSED="true"
      echo "Health check passed on attempt ${attempt}: ${RESPONSE}"
      break
    fi
  fi
  echo "Waiting for ${TARGET_COLOR} /health (attempt ${attempt}/8)..."
  sleep 2
done

if [[ "${HEALTH_PASSED}" != "true" ]]; then
  # Ensure active.conf still points to the previous healthy color and reload
  # Nginx as a defensive rollback safeguard.
  cp "${ROOT_DIR}/nginx/upstreams/${ACTIVE_COLOR}.conf" "${ACTIVE_FILE}"
  docker compose exec -T nginx nginx -s reload >/dev/null || true

  "${SCRIPT_DIR}/log_event.sh" "${TARGET_COLOR}" "${VERSION}" "FAIL" "ROLLBACK" "KEPT_${ACTIVE_COLOR^^}" "Health check failed; traffic kept on ${ACTIVE_COLOR}"
  echo "Deployment aborted! ${TARGET_COLOR} failed health checks; traffic remains on ${ACTIVE_COLOR}." >&2
  exit 1
fi

# Switch Nginx traffic to the verified inactive container.
"${SCRIPT_DIR}/switch.sh" "${TARGET_COLOR}" "${VERSION}"

# Final end-to-end verification through the single Nginx entry point.
if command -v curl >/dev/null 2>&1; then
  LIVE_HEALTH="$(curl -sf http://localhost:8080/health)"
else
  LIVE_HEALTH="$(docker compose exec -T nginx wget -qO- http://127.0.0.1/health)"
fi
echo "Live response via Nginx: ${LIVE_HEALTH}"
