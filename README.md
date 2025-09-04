# A2A Simple Client with OpenAI LLM Integration

This enhanced version of the A2A Simple Client includes OpenAI LLM integration that can intelligently decide which A2A agent to call based on user queries.

## Features

- **Intelligent Agent Selection**: The OpenAI LLM analyzes user queries and automatically selects the most appropriate A2A agent
- **Function Calling**: Uses OpenAI's function calling feature to execute `create_task` as a tool
- **Multiple Agent Support**: Supports multiple A2A agents (trending, analyzer, host)
- **Async Operations**: Fully asynchronous implementation for better performance
- **Error Handling**: Comprehensive error handling and logging

## Available Agents

- **trending** (`http://localhost:10020`): For finding trending topics and current events
- **analyzer** (`http://localhost:10021`): For analyzing specific topics or trends  
- **host** (`http://localhost:10022`): For comprehensive analysis with quantitative data

## Installation

1. Install the required dependencies:
```bash
pip install -r requirements.txt
```

2. Set your OpenAI API key:
```bash
export OPENAI_API_KEY="your-openai-api-key-here"
```

## Usage

### Basic Usage

```python
import asyncio
from client import A2ASimpleClient

async def main():
    # Initialize the client with your OpenAI API key
    client = A2ASimpleClient(openai_api_key="your-api-key")
    
    # The LLM will decide which agent to call
    result = await client.smart_query("What's trending today?")
    print(result)

asyncio.run(main())
```

### Advanced Usage

```python
import asyncio
from client import A2ASimpleClient

async def main():
    client = A2ASimpleClient(openai_api_key="your-api-key")
    
    # You can still call specific agents directly
    result = await client.create_task("http://localhost:10020", "What's trending?")
    print(result)
    
    # Or let the LLM decide
    result = await client.process_with_llm("Analyze the trend of AI in Social Media")
    print(result)

asyncio.run(main())
```

### Interactive Example

Run the interactive example script:

```bash
python example_usage.py
```

This will:
1. Run through predefined example queries
2. Show how the LLM decides which agent to call
3. Provide an interactive mode for custom queries

## How It Works

1. **Query Analysis**: When you call `smart_query()`, the LLM analyzes your query
2. **Agent Selection**: The LLM decides which agent is most appropriate based on the query content
3. **Function Calling**: The LLM uses the `create_task` function to call the selected agent
4. **Response**: The selected agent processes the query and returns the result

## Example Queries and Agent Selection

| Query | Likely Agent | Reason |
|-------|-------------|---------|
| "What's trending today?" | trending | Query asks for trending topics |
| "Analyze AI trends" | analyzer | Query asks for analysis |
| "Give me comprehensive data" | host | Query asks for detailed analysis |

## Configuration

You can customize the client behavior:

```python
client = A2ASimpleClient(
    default_timeout=300.0,  # Increase timeout for longer operations
    openai_api_key="your-key"
)
```

## Error Handling

The client includes comprehensive error handling:

- Invalid API keys
- Network timeouts
- Agent unavailability
- LLM processing errors

All errors are logged with colored output for easy debugging.

## Dependencies

- `a2a`: A2A protocol implementation
- `httpx`: HTTP client for async requests
- `openai`: OpenAI API client
- `uvicorn`: ASGI server (for running agents)
- `asyncio`: Async programming support

## Running the Agents

Make sure your A2A agents are running on the expected ports:

- Trending agent: `http://localhost:10020`
- Analyzer agent: `http://localhost:10021`
- Host agent: `http://localhost:10022`

You can start them using the provided scripts in your A2A quickstart template. 