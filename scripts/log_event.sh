#!/usr/bin/env bash
set -euo pipefail

# Append a structured deployment event to logs/deployments.log.
# Usage: ./scripts/log_event.sh <target_color> <version> <health_result> <action> <outcome> [note]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_DIR="${ROOT_DIR}/logs"
LOG_FILE="${LOG_DIR}/deployments.log"

TARGET_COLOR="${1:-unknown}"
VERSION="${2:-unknown}"
HEALTH_RESULT="${3:-N/A}"
ACTION="${4:-EVENT}"
OUTCOME="${5:-UNKNOWN}"
NOTE="${6:-}"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
ENTRY="[${TIMESTAMP}] target=${TARGET_COLOR} version=\"${VERSION}\" health=${HEALTH_RESULT} action=${ACTION} outcome=${OUTCOME}"
if [[ -n "${NOTE}" ]]; then
  ENTRY="${ENTRY} note=\"${NOTE}\""
fi

echo "${ENTRY}" >> "${LOG_FILE}"
echo "${ENTRY}"
