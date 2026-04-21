#!/usr/bin/env bash
# healthcheck.sh — Verify application health before/after a deploy
#
# Usage:
#   ./scripts/healthcheck.sh <base_url> [max_retries] [sleep_seconds]
#
# Example:
#   ./scripts/healthcheck.sh https://staging.devops-for-node.example.com 5 10

set -euo pipefail

BASE_URL="${1:?Usage: $0 <base_url> [max_retries] [sleep_secs]}"
MAX_RETRIES="${2:-5}"
SLEEP_SECS="${3:-10}"

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { echo -e "${GREEN}[$(date -u +%H:%M:%SZ)] $*${NC}"; }
warn() { echo -e "${YELLOW}[$(date -u +%H:%M:%SZ)] $*${NC}"; }
err()  { echo -e "${RED}[$(date -u +%H:%M:%SZ)] $*${NC}" >&2; exit 1; }

check_endpoint() {
  local endpoint="$1"
  local expected_status="$2"
  local attempt=0

  while [[ $attempt -lt $MAX_RETRIES ]]; do
    attempt=$((attempt + 1))
    HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "${endpoint}" || echo "000")

    if [[ "$HTTP_STATUS" == "$expected_status" ]]; then
      log "OK: ${endpoint} → HTTP $HTTP_STATUS (attempt $attempt/$MAX_RETRIES)"
      return 0
    fi

    warn "Attempt $attempt/$MAX_RETRIES: ${endpoint} → HTTP $HTTP_STATUS (expected $expected_status)"
    [[ $attempt -lt $MAX_RETRIES ]] && sleep "$SLEEP_SECS"
  done

  err "FAILED: ${endpoint} did not return $expected_status after $MAX_RETRIES attempts"
}

log "Running health checks against: $BASE_URL"

check_endpoint "${BASE_URL}/health"  "200"
check_endpoint "${BASE_URL}/status"  "200"
check_endpoint "${BASE_URL}/unknown" "404"

RESPONSE=$(curl -s "${BASE_URL}/status")
STATUS=$(echo "$RESPONSE" | grep -o '"status":"ok"' || true)

if [[ -z "$STATUS" ]]; then
  err "/status response does not contain status:ok — got: $RESPONSE"
fi

log "All health checks passed"
