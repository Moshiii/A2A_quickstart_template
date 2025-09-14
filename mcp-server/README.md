MCP Server (Standalone)

This is a standalone FastAPI-based MCP server exposing REST endpoints for agent discoverability and invocation. It is deployable on AWS App Runner and discovers agents via their `/.well-known/agent-card.json` endpoints.

Endpoints
- GET /v1/health
- GET /v1/ready
- GET /v1/agents
- GET /v1/agents/{name}
- POST /v1/invoke

Configuration
- AGENT_URLS: Comma-separated list of agent base URLs (highest priority)
- OPENAI_AGENT_URL, TRENDING_AGENT_URL, ANALYZER_AGENT_URL: Individual URLs (fallback)
- PORT: Default 8080
- REQUEST_TIMEOUT: Default 30.0 seconds
- LOG_LEVEL: Default info
- RELOAD: true/false

Local Run
1) pip install -r requirements.txt
2) python mcp_server.py --host 0.0.0.0 --port 8080

Docker
1) docker build -t mcp-server .
2) docker run -p 8080:8080 -e AGENT_URLS="http://host.docker.internal:10020,http://host.docker.internal:10021" mcp-server

App Runner
- Use apprunner.yaml. Set envs (e.g., AGENT_URLS) and VPC connector as needed.

