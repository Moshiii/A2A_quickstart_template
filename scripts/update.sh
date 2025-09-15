#!/bin/bash

set -e
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Convenience wrapper for updating MCP server and all discovered agents.
# Examples:
#   ./scripts/update.sh                      # Full update (images + config) for all services
#   ./scripts/update.sh --image-only         # Update images only
#   ./scripts/update.sh --service mcp-server # Update only MCP server
#   ./scripts/update.sh --service my-new-agent --config-only

exec "${SCRIPT_DIR}/update-services.sh" "$@"


