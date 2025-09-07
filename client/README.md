# A2A Client FastAPI

A FastAPI web service that demonstrates how to interact with the A2A agent ecosystem. The service provides REST endpoints to run tests against all three agents.

## Features

- **FastAPI Web Service**: REST API endpoints for running agent tests
- **Agent Testing**: Tests all three agents in the ecosystem
- **A2A Protocol**: Demonstrates A2A protocol usage
- **Colored Output**: Provides colored output for different agent responses
- **Error Handling**: Handles timeouts and error cases
- **Health Checks**: Built-in health check endpoint

## Installation

### Local Development
```bash
pip install -r requirements.txt
```

### Docker
```bash
docker build -t client .
```

## Usage

### Local Development

#### Run as FastAPI Server
```bash
export FASTAPI_MODE=true
export PORT=8080
python client.py
```

#### Run Direct Client Tests (Original Mode)
```bash
python client.py
```

### Docker
```bash
docker run --rm -p 8080:8080 \
  -e TRENDING_AGENT_URL=http://localhost:10020 \
  -e ANALYZER_AGENT_URL=http://localhost:10021 \
  -e HOST_AGENT_URL=http://localhost:10022 \
  a2a-client-api
```

## API Endpoints

When running in FastAPI mode, the following endpoints are available:

- **GET /** - Root endpoint with API information
- **GET /health** - Health check endpoint
- **GET /run-tests** - Run all agent tests (GET method)
- **POST /run-tests** - Run all agent tests (POST method)

### Example API Calls

```bash
# Health check
curl http://localhost:8080/health

# Run tests
curl http://localhost:8080/run-tests

# Or using POST
curl -X POST http://localhost:8080/run-tests
```

## Prerequisites

Before running the client, make sure all agents are running:

1. **Trending Agent** on port 10020
2. **Analyzer Agent** on port 10021  
3. **Host Agent** on port 10022

## Test Flow

The client performs the following tests:

1. **Trending Agent Test**: Queries "What's trending today?"
2. **Analyzer Agent Test**: Queries "Analyze the trend AI in Social Media"
3. **Host Agent Test**: Queries for comprehensive trend analysis

## Output

The client provides color-coded output:
- **Magenta**: Trending Agent responses
- **Yellow**: Analyzer Agent responses  
- **Green**: Host Agent responses
- **Blue**: Response content

## Configuration

- Default timeout: 240 seconds
- Connection timeout: 10 seconds
- Read timeout: 240 seconds
- Write timeout: 10 seconds
- Pool timeout: 5 seconds
