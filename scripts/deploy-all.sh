#!/usr/bin/env bash
# ============================================================
# deploy-all.sh — Deploy all 19 microservices in dependency order
# Author: Shivam Kumar Pandey (shivam74826)
# Usage: ./scripts/deploy-all.sh [--dry-run]
# ============================================================

set -euo pipefail

DRY_RUN="${1:-}"
KUBECTL="kubectl"
[ "$DRY_RUN" = "--dry-run" ] && KUBECTL="kubectl --dry-run=client"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log()  { echo -e "${GREEN}[$(date +%H:%M:%S)] $1${NC}"; }
warn() { echo -e "${YELLOW}[$(date +%H:%M:%S)] $1${NC}"; }
fail() { echo -e "${RED}[$(date +%H:%M:%S)] FAILED: $1${NC}"; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

log "=== Deploying 19-Microservice Platform to Kubernetes ==="
echo ""

# Step 1: Namespaces
log "[1/6] Creating namespaces..."
$KUBECTL apply -f "$ROOT_DIR/namespaces/"

# Step 2: Data Layer (must be ready before services)
log "[2/6] Deploying data layer (Postgres, Redis, Elasticsearch)..."
$KUBECTL apply -f "$ROOT_DIR/data-layer/"

if [ "$DRY_RUN" != "--dry-run" ]; then
  log "  Waiting for PostgreSQL to be ready..."
  kubectl rollout status statefulset/postgres -n platform --timeout=120s || fail "Postgres not ready"
  log "  Waiting for Redis to be ready..."
  kubectl rollout status deployment/redis -n platform --timeout=60s || fail "Redis not ready"
fi

# Step 3: Foundation services (auth, config must start before others)
log "[3/6] Deploying foundation services (auth, config)..."
FOUNDATION_SERVICES=(
  "config-service"
  "auth-service"
)
for svc in "${FOUNDATION_SERVICES[@]}"; do
  log "  Deploying $svc..."
  $KUBECTL apply -f "$ROOT_DIR/services/$svc/"
  if [ "$DRY_RUN" != "--dry-run" ]; then
    kubectl rollout status deployment/$svc -n platform --timeout=120s || fail "$svc failed to deploy"
  fi
done

# Step 4: Core business services
log "[4/6] Deploying core services (14 services)..."
CORE_SERVICES=(
  "user-service"
  "product-service"
  "inventory-service"
  "cart-service"
  "payment-service"
  "shipping-service"
  "review-service"
  "notification-service"
  "email-service"
  "sms-service"
  "order-service"
)
for svc in "${CORE_SERVICES[@]}"; do
  log "  Deploying $svc..."
  $KUBECTL apply -f "$ROOT_DIR/services/$svc/"
done

# Wait for all core services
if [ "$DRY_RUN" != "--dry-run" ]; then
  for svc in "${CORE_SERVICES[@]}"; do
    kubectl rollout status deployment/$svc -n platform --timeout=120s || warn "$svc not yet ready — check logs"
  done
fi

# Step 5: Support services
log "[5/6] Deploying support services (search, media, analytics, report, admin)..."
SUPPORT_SERVICES=(
  "search-service"
  "media-service"
  "analytics-service"
  "report-service"
  "admin-service"
)
for svc in "${SUPPORT_SERVICES[@]}"; do
  log "  Deploying $svc..."
  $KUBECTL apply -f "$ROOT_DIR/services/$svc/"
done

if [ "$DRY_RUN" != "--dry-run" ]; then
  for svc in "${SUPPORT_SERVICES[@]}"; do
    kubectl rollout status deployment/$svc -n platform-support --timeout=120s || warn "$svc not yet ready"
  done
fi

# Step 6: API Gateway (last — all dependencies must be running)
log "[6/6] Deploying API Gateway..."
$KUBECTL apply -f "$ROOT_DIR/services/api-gateway/"
if [ "$DRY_RUN" != "--dry-run" ]; then
  kubectl rollout status deployment/api-gateway -n platform --timeout=120s || fail "api-gateway failed"
fi

# Apply Ingress
$KUBECTL apply -f "$ROOT_DIR/ingress/"

echo ""
log "=== Deployment Complete ==="
echo ""

if [ "$DRY_RUN" != "--dry-run" ]; then
  echo "📊 Pod status:"
  kubectl get pods -n platform -o wide
  echo ""
  kubectl get pods -n platform-support -o wide
  echo ""
  echo "🌐 Ingress:"
  kubectl get ingress -A
fi
