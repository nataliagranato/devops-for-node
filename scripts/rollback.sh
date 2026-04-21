#!/usr/bin/env bash
# rollback.sh — Manually roll back an ECS service to a previous task definition
#
# Usage:
#   ./scripts/rollback.sh <environment> [previous_task_def_arn]
#
# Examples:
#   ./scripts/rollback.sh production
#   ./scripts/rollback.sh staging arn:aws:ecs:us-east-1:123:task-definition/devops-for-node-staging:42

set -euo pipefail

ENVIRONMENT="${1:?Usage: $0 <environment> [task_def_arn]}"
PREVIOUS_TASK_DEF="${2:-}"
APP_NAME="devops-for-node"
AWS_REGION="${AWS_REGION:-us-east-1}"
CLUSTER="${APP_NAME}-${ENVIRONMENT}"
SERVICE="${APP_NAME}-${ENVIRONMENT}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { echo -e "${GREEN}[$(date -u +%H:%M:%SZ)] $*${NC}"; }
warn() { echo -e "${YELLOW}[$(date -u +%H:%M:%SZ)] WARN: $*${NC}"; }
err()  { echo -e "${RED}[$(date -u +%H:%M:%SZ)] ERROR: $*${NC}" >&2; exit 1; }

# ── Resolve target task definition ───────────────────────────────────────────
if [[ -z "$PREVIOUS_TASK_DEF" ]]; then
  log "No task definition specified — looking up previous revision..."

  CURRENT_REVISION=$(aws ecs describe-services \
    --cluster "$CLUSTER" \
    --services "$SERVICE" \
    --region "$AWS_REGION" \
    --query 'services[0].taskDefinition' \
    --output text)

  FAMILY=$(echo "$CURRENT_REVISION" | cut -d'/' -f2 | cut -d':' -f1)
  CURRENT_REV=$(echo "$CURRENT_REVISION" | cut -d':' -f2)

  if [[ "$CURRENT_REV" -le 1 ]]; then
    err "Already at revision 1 — cannot roll back further"
  fi

  PREV_REV=$((CURRENT_REV - 1))
  PREVIOUS_TASK_DEF="arn:aws:ecs:${AWS_REGION}:$(aws sts get-caller-identity --query Account --output text):task-definition/${FAMILY}:${PREV_REV}"

  log "Current:  $CURRENT_REVISION"
  log "Rolling back to: $PREVIOUS_TASK_DEF"
fi

# ── Confirm ───────────────────────────────────────────────────────────────────
warn "You are about to roll back $SERVICE in cluster $CLUSTER"
warn "Target task definition: $PREVIOUS_TASK_DEF"
read -rp "Confirm rollback? [yes/NO] " CONFIRM
[[ "$CONFIRM" == "yes" ]] || err "Rollback aborted"

# ── Execute rollback ──────────────────────────────────────────────────────────
log "Updating ECS service to previous task definition..."
aws ecs update-service \
  --cluster "$CLUSTER" \
  --service "$SERVICE" \
  --task-definition "$PREVIOUS_TASK_DEF" \
  --force-new-deployment \
  --region "$AWS_REGION" \
  --output text --query 'service.serviceName' > /dev/null

log "Waiting for service to stabilize..."
aws ecs wait services-stable \
  --cluster "$CLUSTER" \
  --services "$SERVICE" \
  --region "$AWS_REGION"

log "Rollback complete! Verifying health..."

# ── Health check ─────────────────────────────────────────────────────────────
BASE_URL="${BASE_URL:-}"
if [[ -n "$BASE_URL" ]]; then
  for i in 1 2 3; do
    HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" "${BASE_URL}/health" || echo "000")
    if [[ "$HTTP_STATUS" == "200" ]]; then
      log "Health check passed (HTTP $HTTP_STATUS) after rollback"
      break
    fi
    warn "Health check attempt $i failed (HTTP $HTTP_STATUS) — retrying in 10s..."
    sleep 10
  done
  [[ "$HTTP_STATUS" == "200" ]] || err "Health check failed after rollback"
else
  warn "BASE_URL not set — skipping HTTP health check"
fi

log "Rollback to $PREVIOUS_TASK_DEF successful"
