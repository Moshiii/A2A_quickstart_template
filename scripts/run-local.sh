#!/usr/bin/env bash

set -euo pipefail

# Simple local runner for all agents + MCP server (no Docker)
# - Prefers .env.local (or --env-file) for local secrets; does NOT auto-load production .env
# - Starts: openai-agent (9999), trending-agent (10020), analyzer-agent (10021), mcp-server (8080)
# - Waits for health, prints status, and cleans up on Ctrl+C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

log() { echo "[run-local] $*"; }
err() { echo "[run-local][ERROR] $*" >&2; }

# Choose python binary
if command -v python3 >/dev/null 2>&1; then
  PYTHON_BIN="python3"
elif command -v python >/dev/null 2>&1; then
  PYTHON_BIN="python"
else
  err "Python is not installed. Please install Python 3.11+"
  exit 1
fi

# Create and use a local virtual environment to ensure dependencies are available
VENV_DIR="${PROJECT_ROOT}/.venv"
if [[ ! -d "${VENV_DIR}" ]]; then
  log "Creating virtual environment at ${VENV_DIR}"
  "${PYTHON_BIN}" -m venv "${VENV_DIR}"
fi

# Use venv python and pip
PYTHON_BIN="${VENV_DIR}/bin/python"
PIP_BIN="${VENV_DIR}/bin/pip"

log "Upgrading pip/setuptools/wheel in virtual environment"
"${PIP_BIN}" install --upgrade --disable-pip-version-check pip setuptools wheel >/dev/null

# Work around known dependency constraint: temporalio==1.17.0 requires protobuf<6
# Some transitive deps may try to upgrade protobuf to 6.x; pin it first.
log "Pinning protobuf<6 to satisfy temporalio constraints"
"${PIP_BIN}" install --disable-pip-version-check 'protobuf<6' >/dev/null

log "Installing agent dependencies (this may take a minute)"
"${PIP_BIN}" install --disable-pip-version-check -r "${PROJECT_ROOT}/openai-agent/requirements.txt" >/dev/null
"${PIP_BIN}" install --disable-pip-version-check -r "${PROJECT_ROOT}/trending-agent/requirements.txt" >/dev/null
"${PIP_BIN}" install --disable-pip-version-check -r "${PROJECT_ROOT}/analyzer-agent/requirements.txt" >/dev/null
"${PIP_BIN}" install --disable-pip-version-check -r "${PROJECT_ROOT}/mcp-server/requirements.txt" >/dev/null

# Ensure protobuf stayed <6 after installs
"${PIP_BIN}" install --disable-pip-version-check --upgrade 'protobuf<6' >/dev/null

# Args: --env-file PATH | --no-env
ENV_FILE_ARG=""
NO_ENV=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --env-file|-e)
      if [[ $# -lt 2 ]]; then
        err "--env-file requires a path argument"
        exit 1
      fi
      ENV_FILE_ARG="$2"
      shift 2
      ;;
    --no-env)
      NO_ENV=1
      shift
      ;;
    *)
      err "Unknown argument: $1"
      echo "Usage: $0 [--env-file PATH] [--no-env]"
      exit 1
      ;;
  esac
done

# Load env: prefer explicit file, then .env.local. Avoid loading production .env.
if [[ "$NO_ENV" -eq 0 ]]; then
  if [[ -n "${ENV_FILE_ARG}" ]]; then
    if [[ -f "${ENV_FILE_ARG}" ]]; then
      log "Loading environment from ${ENV_FILE_ARG}"
      set -a; # export all sourced vars
      # shellcheck disable=SC1090
      . "${ENV_FILE_ARG}"
      set +a
    else
      err "Specified --env-file not found: ${ENV_FILE_ARG}"
      exit 1
    fi
  elif [[ -f "${PROJECT_ROOT}/.env.local" ]]; then
    log "Loading environment from .env.local"
    set -a
    # shellcheck disable=SC1091
    . "${PROJECT_ROOT}/.env.local"
    set +a
  else
    log "No .env.local provided. Skipping auto-loading .env to avoid production settings."
  fi
else
  log "Environment loading disabled via --no-env"
fi

# If OPENAI_API_KEY is still not set, and .env exists, load it as a fallback (explicitly logged)
if [[ "$NO_ENV" -eq 0 ]] && [[ -z "${OPENAI_API_KEY:-}" ]] && [[ -f "${PROJECT_ROOT}/.env" ]]; then
  log "OPENAI_API_KEY not set after .env.local/--env-file. Loading .env as fallback."
  set -a
  # shellcheck disable=SC1091
  . "${PROJECT_ROOT}/.env"
  set +a
fi

if [[ -z "${OPENAI_API_KEY:-}" ]]; then
  log "OPENAI_API_KEY is not set. Agents may start but some requests will fail."
fi

PIDS=()

CLEANED_UP=0

cleanup() {
  # Prevent recursive trap execution
  if [[ "${CLEANED_UP}" -eq 1 ]]; then
    return
  fi
  CLEANED_UP=1

  log "Shutting down all services..."
  # Disable traps inside cleanup to avoid recursion
  trap - EXIT INT TERM

  set +e
  # Try graceful shutdown of process trees
  for pid in "${PIDS[@]:-}"; do
    if [[ -n "$pid" ]] && kill -0 "$pid" >/dev/null 2>&1; then
      if command -v pgrep >/dev/null 2>&1; then
        for c in $(pgrep -P "$pid" 2>/dev/null || true); do
          kill -TERM "$c" 2>/dev/null || true
        done
      fi
      kill -TERM "$pid" 2>/dev/null || true
    fi
  done

  # Give processes a brief moment to exit
  sleep 1

  # Force kill anything that remains (including descendants)
  for pid in "${PIDS[@]:-}"; do
    if [[ -n "$pid" ]] && kill -0 "$pid" >/dev/null 2>&1; then
      if command -v pgrep >/dev/null 2>&1; then
        for c in $(pgrep -P "$pid" 2>/dev/null || true); do
          kill -KILL "$c" 2>/dev/null || true
        done
      fi
      kill -KILL "$pid" 2>/dev/null || true
    fi
  done

  # Extra safety: kill any listeners left on our known ports
  for port in 9999 10020 10021 8080; do
    if command -v lsof >/dev/null 2>&1; then
      for lp in $(lsof -ti tcp:$port -sTCP:LISTEN 2>/dev/null || true); do
        kill -KILL "$lp" 2>/dev/null || true
      done
    fi
  done
}

# On Ctrl+C or TERM, cleanup and exit immediately; on normal EXIT, run cleanup without forcing exit
trap 'cleanup; exit 0' INT TERM
trap 'cleanup' EXIT

wait_for_url() {
  local url="$1"
  local name="$2"
  local timeout="${3:-120}"
  local start_ts now
  start_ts="$(date +%s)"
  while true; do
    if curl -fsS "$url" >/dev/null 2>&1; then
      log "Healthy: $name ($url)"
      return 0
    fi
    now="$(date +%s)"
    if [[ $((now - start_ts)) -ge "$timeout" ]]; then
      err "Timed out waiting for $name at $url"
      return 1
    fi
    sleep 2
  done
}

log "Starting OpenAI Agent on :9999"
(cd / && "${PYTHON_BIN}" "${PROJECT_ROOT}/openai-agent/openai_agent.py") &
PIDS+=("$!")

log "Starting Trending Agent on :10020"
(cd / && "${PYTHON_BIN}" "${PROJECT_ROOT}/trending-agent/trending_agent.py") &
PIDS+=("$!")

log "Starting Analyzer Agent on :10021"
(cd / && "${PYTHON_BIN}" "${PROJECT_ROOT}/analyzer-agent/analyzer_agent.py") &
PIDS+=("$!")

set +e
fail=0
wait_for_url "http://127.0.0.1:9999/.well-known/agent-card.json" "openai-agent" 120 || fail=1
wait_for_url "http://127.0.0.1:10020/.well-known/agent-card.json" "trending-agent" 120 || fail=1
wait_for_url "http://127.0.0.1:10021/.well-known/agent-card.json" "analyzer-agent" 120 || fail=1
set -e

if [[ "$fail" -ne 0 ]]; then
  err "One or more services failed health checks. See output above."
  exit 2
fi

export AGENT_URLS="http://127.0.0.1:9999,http://127.0.0.1:10020,http://127.0.0.1:10021"

log "Starting MCP Server on :8080"
(cd / && "${PYTHON_BIN}" "${PROJECT_ROOT}/mcp-server/mcp_server.py" --host 127.0.0.1 --port 8080 --mode rest) &
PIDS+=("$!")

set +e
wait_for_url "http://127.0.0.1:8080/v1/health" "mcp-server" 120 || fail=1
set -e

log "All services are up."
echo
echo "OpenAI Agent:     http://127.0.0.1:9999/.well-known/agent-card.json"
echo "Trending Agent:   http://127.0.0.1:10020/.well-known/agent-card.json"
echo "Analyzer Agent:   http://127.0.0.1:10021/.well-known/agent-card.json"
echo "MCP Server:       http://127.0.0.1:8080/v1/health"
echo
echo "Press Ctrl+C to stop all services."

# Wait indefinitely while jobs run
wait


