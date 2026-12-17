#!/usr/bin/env bash
set -euo pipefail

# Switch Nginx upstream traffic to the requested color (blue or green)
# after verifying its /health endpoint responds 200 healthy.
# Usage: ./scripts/switch.sh <blue|green> [version]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
UPSTREAMS_DIR="${ROOT_DIR}/nginx/upstreams"
ACTIVE_FILE="${UPSTREAMS_DIR}/active.conf"

TARGET="${1:-}"
VERSION="${2:-unknown}"

if [[ "${TARGET}" != "blue" && "${TARGET}" != "green" ]]; then
  echo "Usage: $0 <blue|green> [version]" >&2
  exit 1
fi

TARGET_CONF="${UPSTREAMS_DIR}/${TARGET}.conf"
if [[ ! -f "${TARGET_CONF}" ]]; then
  echo "Missing upstream config: ${TARGET_CONF}" >&2
  exit 1
fi

cd "${ROOT_DIR}"

# Gate the switch on a live health check from inside the Nginx container over
# the shared Docker Compose network.
if ! HEALTH_JSON="$(docker compose exec -T nginx wget -qO- "http://${TARGET}:5000/health" 2>/dev/null)"; then
  "${SCRIPT_DIR}/log_event.sh" "${TARGET}" "${VERSION}" "FAIL" "SWITCH" "ABORTED" "Target /health unreachable or returned non-200"
  echo "Error: ${TARGET} failed health check; refusing to switch Nginx." >&2
  exit 1
fi

if ! echo "${HEALTH_JSON}" | grep -Eq '"status":[[:space:]]*"healthy"'; then
  "${SCRIPT_DIR}/log_event.sh" "${TARGET}" "${VERSION}" "FAIL" "SWITCH" "ABORTED" "Target reported unhealthy"
  echo "Error: ${TARGET} reported unhealthy; refusing to switch Nginx." >&2
  exit 1
fi

# Extract the actual version reported by /health if caller did not pass one.
if [[ "${VERSION}" == "unknown" ]]; then
  EXTRACTED_VERSION="$(echo "${HEALTH_JSON}" | sed -n 's/.*"version":[[:space:]]*"\([^"]*\)".*/\1/p')"
  if [[ -n "${EXTRACTED_VERSION}" ]]; then
    VERSION="${EXTRACTED_VERSION}"
  fi
fi

# Back up current active.conf so a failed `nginx -t` can be reverted cleanly.
cp "${ACTIVE_FILE}" "${ACTIVE_FILE}.bak"
cp "${TARGET_CONF}" "${ACTIVE_FILE}"

# Validate syntax and upstream DNS resolution before signaling Nginx workers.
if ! docker compose exec -T nginx nginx -t >/dev/null 2>&1; then
  cp "${ACTIVE_FILE}.bak" "${ACTIVE_FILE}"
  rm -f "${ACTIVE_FILE}.bak"
  "${SCRIPT_DIR}/log_event.sh" "${TARGET}" "${VERSION}" "PASS" "SWITCH" "FAILED" "nginx -t failed; restored previous upstream"
  echo "Error: nginx -t failed; reverted upstream config." >&2
  exit 1
fi

# Graceful reload: Nginx spawns new workers with the updated upstream and lets
# existing workers finish active requests instead of dropping connections.
docker compose exec -T nginx nginx -s reload >/dev/null
rm -f "${ACTIVE_FILE}.bak"

"${SCRIPT_DIR}/log_event.sh" "${TARGET}" "${VERSION}" "PASS" "SWITCH" "ACTIVE_${TARGET^^}" "Nginx reloaded without restart"
echo "Traffic switched to ${TARGET} (${VERSION})."
