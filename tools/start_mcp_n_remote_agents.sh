#!/usr/bin/env bash
# Quick reference script: one-line commands to launch each component locally

# OpenAI agent (port 9999)
python openai-agent/openai_agent.py &

# Trending agent (port 10020)
python trending-agent/trending_agent.py &

# Analyzer agent (port 10021)
python analyzer-agent/analyzer_agent.py &

# MCP server (REST mode on :8080)
python mcp-server/mcp_server.py --host 127.0.0.1 --port 8080 --mode rest &

echo "Launched local agents and MCP server. PIDs:"
jobs -p


