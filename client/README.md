# A2A Client

A test client that demonstrates how to interact with the A2A agent ecosystem.

## Features

- Tests all three agents in the ecosystem
- Demonstrates A2A protocol usage
- Provides colored output for different agent responses
- Handles timeouts and error cases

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
```bash
python client.py
```

### Docker
```bash
docker run --rm \
  -e TRENDING_AGENT_URL=http://localhost:10020 \
  -e ANALYZER_AGENT_URL=http://localhost:10021 \
  -e HOST_AGENT_URL=http://localhost:10022 \
  client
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
