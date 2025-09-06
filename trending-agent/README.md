# Trending Topics Agent

A specialized AI agent that searches the web for current trending topics from social media platforms.

## Features

- Searches for real-time trending topics
- Returns structured JSON data with topic descriptions and trending reasons
- Runs on port 10020
- Uses Pydantic AI with GPT-4 model

## Installation

### Local Development
```bash
pip install -r requirements.txt
```

### Docker
```bash
docker build -t trending-agent .
```

## Usage

### Local Development
```bash
python trending_agent.py
```

### Docker
```bash
docker run -p 10020:10020 -e OPENAI_API_KEY=your_key_here trending-agent
```

The agent will start a server on `http://localhost:10020` and can be accessed via the A2A protocol.

## AWS App Runner Deployment

1. Build and push to ECR:
   ```bash
   docker build -t trending-agent .
   docker tag trending-agent:latest your-ecr-repo/trending-agent:latest
   docker push your-ecr-repo/trending-agent:latest
   ```

2. Create App Runner service using the provided `apprunner.yaml`

3. Set environment variables:
   - `OPENAI_API_KEY`: Your OpenAI API key
   - `PORT`: 10020 (automatically set by App Runner)

## API

The agent provides the following skill:
- **Find Trending Topics**: Searches for current trending topics on social media

Example queries:
- "What's trending today?"
- "Show me current Twitter trends"
- "What are people talking about on social media?"

## Response Format

The agent returns trending topics in the following JSON format:

```json
{
    "trends": [
        {
            "topic": "Topic name",
            "description": "Brief description (1-2 sentences)",
            "reason": "Why it's trending"
        }
    ]
}
```
