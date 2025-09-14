# A2A Agent Ecosystem

A multi-agent system demonstrating the A2A (Agent-to-Agent) protocol with specialized agents for trend analysis.

## Architecture

This project consists of 4 separate applications:

### 1. Trending Topics Agent (`trending-agent/`)
- **Port**: 10020
- **Purpose**: Searches for current trending topics from social media
- **Skills**: Find trending topics with structured JSON output

### 2. Trend Analyzer Agent (`analyzer-agent/`)
- **Port**: 10021  
- **Purpose**: Performs deep analysis of trends with quantitative data
- **Skills**: Analyze trends with metrics, statistics, and insights

### 3. OpenAI Agent (`openai-agent/`)
- **Port**: 9999
- **Purpose**: General-purpose GPT-backed responses
- **Skills**: Answer queries, support other agents

### 4. MCP Server (`mcp-server/`)
- **Port**: 8080
- **Purpose**: Public REST API for agent discovery and invocation
- **Features**: `/v1/health`, `/v1/agents`, `/v1/invoke`

## Quick Start

### Option 1: Docker Compose (Recommended)
```bash
# Copy environment file and set your API key
cp env.example .env
# Edit .env and add your OPENAI_API_KEY

# Start all agents with Docker Compose
docker-compose up -d

# Run MCP server locally (example)
cd mcp-server && python mcp_server.py --host 0.0.0.0 --port 8080
```

### Option 2: Run All Agents (Original Method)
```bash
./run.sh
```

### Option 3: Run Individual Agents

1. **Start Trending Agent**:
   ```bash
   cd trending-agent
   pip install -r requirements.txt
   python trending_agent.py
   ```

2. **Start Analyzer Agent**:
   ```bash
   cd analyzer-agent
   pip install -r requirements.txt
   python analyzer_agent.py
   ```

3. **Start OpenAI Agent**:
   ```bash
   cd openai-agent
   pip install -r requirements.txt
   python openai_agent.py
   ```

4. **Run MCP Server**:
   ```bash
   cd mcp-server
   pip install -r requirements.txt
   python mcp_server.py --host 0.0.0.0 --port 8080
   ```

### Option 4: Test Docker Builds
```bash
# Test all Docker builds
./test-docker-builds.sh
```

## Project Structure

```
A2A_quickstart_template/
├── trending-agent/          # Trending topics discovery
│   ├── trending_agent.py
│   ├── common.py
│   ├── requirements.txt
│   └── README.md
├── analyzer-agent/          # Trend analysis with metrics
│   ├── analyzer_agent.py
│   ├── common.py
│   ├── requirements.txt
│   └── README.md
├── openai-agent/           # OpenAI-backed general agent
│   ├── openai_agent.py
│   ├── common.py
│   ├── requirements.txt
│   └── README.md
├── mcp-server/             # Public REST MCP server
│   ├── mcp_server.py
│   ├── requirements.txt
│   └── README.md
├── run.sh                  # Orchestration script
└── README.md              # This file
```

## Dependencies

Each agent has its own `requirements.txt` file. Common dependencies include:
- `pydantic-ai`: AI agent framework
- `a2a`: Agent-to-Agent protocol
- `python-dotenv`: Environment variable management
- `uvicorn`: ASGI server
- `httpx`: HTTP client

## Environment Setup

Create a `.env` file in each agent directory with your API keys:
```bash
OPENAI_API_KEY=your_openai_api_key_here
```

## Protocol

All agents communicate using the A2A (Agent-to-Agent) protocol, enabling:
- Standardized agent discovery
- Structured message passing
- Task management and status updates
- Streaming responses
- Error handling

## AWS App Runner Deployment

Each agent can be deployed independently to AWS App Runner:

### Prerequisites
1. AWS CLI configured
2. Docker installed
3. OpenAI API key

### Deployment Steps

1. **Build and push Docker images to ECR**:
   ```bash
   # For each agent directory
   cd trending-agent
   docker build -t trending-agent .
   # Tag and push to ECR (replace with your ECR repository)
   docker tag trending-agent:latest 123456789012.dkr.ecr.us-east-1.amazonaws.com/trending-agent:latest
   docker push 123456789012.dkr.ecr.us-east-1.amazonaws.com/trending-agent:latest
   ```

2. **Create App Runner services**:
   - Use the provided `apprunner.yaml` files
   - Update environment variables with your actual URLs
   - Set up proper IAM roles and permissions

3. **Update agent URLs**:
   - After deploying, update the MCP server environment with `AGENT_URLS` or the individual vars `TRENDING_AGENT_URL`, `ANALYZER_AGENT_URL`, `OPENAI_AGENT_URL`.

### Environment Variables

Each agent requires:
- `OPENAI_API_KEY`: Your OpenAI API key
- `PORT`: Port number (automatically set by App Runner)

MCP server uses:
- `AGENT_URLS` or individual: `TRENDING_AGENT_URL`, `ANALYZER_AGENT_URL`, `OPENAI_AGENT_URL`

## Development

Each agent is now a separate project with its own:
- Dependencies (`requirements.txt`)
- Documentation (`README.md`)
- Source code and utilities
- Docker configuration (`Dockerfile`, `.dockerignore`)
- AWS App Runner configuration (`apprunner.yaml`)

This modular structure allows for:
- Independent development and deployment
- Separate versioning and releases
- Individual testing and debugging
- Easy scaling and maintenance
- Containerized deployment to cloud platforms

## Troubleshooting

### Docker build fails pulling Python base image (Docker Hub timeout)
- **Symptom**:
```text
failed to fetch anonymous token: Get "https://auth.docker.io/token?scope=repository%3Alibrary%2Fpython%3Apull&service=registry.docker.io": i/o timeout
```
- **Cause**: Network or rate-limit issues reaching Docker Hub during base image pull.
- **Fix**: Use the AWS ECR Public mirror of official Docker Hub images.

All Dockerfiles are updated to:
```dockerfile
FROM public.ecr.aws/docker/library/python:3.11-slim-bullseye
```

Rebuild with:
```bash
DOCKER_BUILDKIT=1 COMPOSE_DOCKER_CLI_BUILD=1 docker compose build --no-cache
```
