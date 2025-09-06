# Trend Analysis Host Agent

An orchestrator agent that manages and coordinates other specialized agents for comprehensive trend analysis.

## Features

- Orchestrates multiple specialized agents
- Plans workflow sequences for complex requests
- Manages task delegation and sequencing
- Runs on port 10022
- Uses Pydantic AI with GPT-4 model

## Installation

### Local Development
```bash
pip install -r requirements.txt
```

### Docker
```bash
docker build -t host-agent .
```

## Usage

### Local Development
```bash
python host_agent.py
```

### Docker
```bash
docker run -p 10022:10022 \
  -e OPENAI_API_KEY=your_key_here \
  -e TRENDING_AGENT_URL=http://localhost:10020 \
  -e ANALYZER_AGENT_URL=http://localhost:10021 \
  host-agent
```

The agent will start a server on `http://localhost:10022` and can be accessed via the A2A protocol.

## AWS App Runner Deployment

1. Build and push to ECR:
   ```bash
   docker build -t host-agent .
   docker tag host-agent:latest your-ecr-repo/host-agent:latest
   docker push your-ecr-repo/host-agent:latest
   ```

2. Create App Runner service using the provided `apprunner.yaml`

3. Set environment variables:
   - `OPENAI_API_KEY`: Your OpenAI API key
   - `PORT`: 10022 (automatically set by App Runner)
   - `TRENDING_AGENT_URL`: URL of your deployed trending agent
   - `ANALYZER_AGENT_URL`: URL of your deployed analyzer agent

## API

The agent provides the following skill:
- **Comprehensive Trend Analysis**: Finds trending topics and provides deep analysis of the most relevant one

Example queries:
- "Analyze current trends"
- "What's trending and why is it important?"
- "Give me a comprehensive trend report"

## Orchestration

The host agent coordinates with:
- **Trending Topics Agent** (port 10020): For finding current trends
- **Trend Analyzer Agent** (port 10021): For deep analysis of specific trends

## Workflow

1. Analyzes user requests to determine complexity
2. Plans the sequence of agent tasks
3. Delegates tasks to appropriate specialized agents
4. Manages dependencies between tasks
5. Provides comprehensive results
