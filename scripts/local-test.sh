#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

log() { echo "[local-test] $*"; }
err() { echo "[local-test][ERROR] $*" >&2; }

# Resolve docker compose command (v2 preferred, fallback to v1)
if docker compose version >/dev/null 2>&1; then
  COMPOSE='docker compose'
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE='docker-compose'
else
  err "docker compose is not installed. Install Docker Desktop or docker-compose."
  exit 1
fi

cleanup() {
  log "Cleaning up docker compose stack..."
  (cd "$PROJECT_ROOT" && $COMPOSE down -v --remove-orphans || true)
}

diagnostics() {
  log "Collecting diagnostics..."
  (cd "$PROJECT_ROOT" && $COMPOSE ps || true)
  (cd "$PROJECT_ROOT" && $COMPOSE logs --no-color --tail=100 mcp-server openai-agent trending-agent analyzer-agent || true)
}

trap cleanup EXIT

cd "$PROJECT_ROOT"

if [[ -f .env ]]; then
  log "Using .env in project root for environment variables."
else
  log "No .env found. OPENAI_API_KEY is optional for health checks, but required for real API calls."
fi

log "Building and starting services with Docker Compose..."
DOCKER_BUILDKIT=1 COMPOSE_DOCKER_CLI_BUILD=1 $COMPOSE up -d --build

wait_for_url() {
  local url="$1"
  local name="$2"
  local timeout="${3:-120}"
  local start_ts
  start_ts="$(date +%s)"
  while true; do
    if curl -fsS "$url" >/dev/null 2>&1; then
      log "Healthy: $name ($url)"
      return 0
    fi
    local now
    now="$(date +%s)"
    if [[ $((now - start_ts)) -ge "$timeout" ]]; then
      err "Timed out waiting for $name at $url"
      return 1
    fi
    sleep 2
  done
}

set +e
fail=0

wait_for_url "http://localhost:9999/.well-known/agent-card.json" "openai-agent" 120 || fail=1
wait_for_url "http://localhost:10020/.well-known/agent-card.json" "trending-agent" 120 || fail=1
wait_for_url "http://localhost:10021/.well-known/agent-card.json" "analyzer-agent" 120 || fail=1
wait_for_url "http://localhost:8080/v1/health" "mcp-server health" 120 || fail=1

set -e

log "Querying MCP server /v1/agents for verification..."
if ! curl -fsS http://localhost:8080/v1/agents; then
  err "Failed to query /v1/agents"
  fail=1
else
  echo
fi

if [[ "$fail" -ne 0 ]]; then
  diagnostics || true
  err "One or more services failed health checks."
  exit 2
fi

log "All health checks passed. Test completed successfully."
exit 0


