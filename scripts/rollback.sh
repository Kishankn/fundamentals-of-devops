#!/usr/bin/env bash
set -euo pipefail

# Roll back Nginx traffic to the previous (other) environment without
# rebuilding containers, since the previous environment stays running.
# Usage: ./scripts/rollback.sh [reason]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ACTIVE_FILE="${ROOT_DIR}/nginx/upstreams/active.conf"

REASON="${1:-Manual rollback requested}"

cd "${ROOT_DIR}"

if grep -q "server green:5000;" "${ACTIVE_FILE}"; then
  CURRENT_COLOR="green"
  PREVIOUS_COLOR="blue"
else
  CURRENT_COLOR="blue"
  PREVIOUS_COLOR="green"
fi

echo "Current active environment: ${CURRENT_COLOR}. Rolling back to: ${PREVIOUS_COLOR}..."

# Verify the standby/previous container is still healthy before routing back.
if ! HEALTH_JSON="$(docker compose exec -T nginx wget -qO- "http://${PREVIOUS_COLOR}:5000/health" 2>/dev/null)"; then
  "${SCRIPT_DIR}/log_event.sh" "${PREVIOUS_COLOR}" "unknown" "FAIL" "ROLLBACK" "FAILED" "Previous container ${PREVIOUS_COLOR} is not healthy"
  echo "Error: cannot roll back because ${PREVIOUS_COLOR} is not healthy." >&2
  exit 1
fi

PREV_VERSION="$(echo "${HEALTH_JSON}" | sed -n 's/.*"version":[[:space:]]*"\([^"]*\)".*/\1/p')"
PREV_VERSION="${PREV_VERSION:-unknown}"

cp "${ROOT_DIR}/nginx/upstreams/${PREVIOUS_COLOR}.conf" "${ACTIVE_FILE}"

if ! docker compose exec -T nginx nginx -t >/dev/null 2>&1; then
  cp "${ROOT_DIR}/nginx/upstreams/${CURRENT_COLOR}.conf" "${ACTIVE_FILE}"
  "${SCRIPT_DIR}/log_event.sh" "${PREVIOUS_COLOR}" "${PREV_VERSION}" "PASS" "ROLLBACK" "FAILED" "nginx -t failed during rollback"
  echo "Error: nginx -t failed during rollback." >&2
  exit 1
fi

docker compose exec -T nginx nginx -s reload >/dev/null

"${SCRIPT_DIR}/log_event.sh" "${PREVIOUS_COLOR}" "${PREV_VERSION}" "PASS" "ROLLBACK" "RESTORED_${PREVIOUS_COLOR^^}" "${REASON}"
echo "Rollback complete. Nginx is now serving ${PREVIOUS_COLOR} (${PREV_VERSION})."
