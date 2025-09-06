# Trend Analyzer Agent

A specialized AI agent that performs deep analysis of trends with quantitative data and insights.

## Features

- Analyzes trends with quantitative metrics
- Searches for statistics, engagement data, and growth rates
- Provides concrete numbers and data points
- Runs on port 10021
- Uses Pydantic AI with GPT-4 model

## Installation

### Local Development
```bash
pip install -r requirements.txt
```

### Docker
```bash
docker build -t analyzer-agent .
```

## Usage

### Local Development
```bash
python analyzer_agent.py
```

### Docker
```bash
docker run -p 10021:10021 -e OPENAI_API_KEY=your_key_here analyzer-agent
```

The agent will start a server on `http://localhost:10021` and can be accessed via the A2A protocol.

## AWS App Runner Deployment

1. Build and push to ECR:
   ```bash
   docker build -t analyzer-agent .
   docker tag analyzer-agent:latest your-ecr-repo/analyzer-agent:latest
   docker push your-ecr-repo/analyzer-agent:latest
   ```

2. Create App Runner service using the provided `apprunner.yaml`

3. Set environment variables:
   - `OPENAI_API_KEY`: Your OpenAI API key
   - `PORT`: 10021 (automatically set by App Runner)

## API

The agent provides the following skill:
- **Analyze Trend**: Provides quantitative analysis of a specific trend

Example queries:
- "Analyze the #ClimateChange trend"
- "Get metrics for the Taylor Swift trend"
- "Provide data analysis for AI adoption trend"

## Analysis Focus

The agent specializes in finding:
- Engagement metrics (views, shares, mentions)
- Growth rates and timeline data
- Geographic distribution
- Related hashtags or keywords
- Concrete numbers and data points
