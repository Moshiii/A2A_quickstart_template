
import asyncio
import os
import uvicorn
from typing import Any

from a2a.server.apps import A2AStarletteApplication
from a2a.server.request_handlers import DefaultRequestHandler
from a2a.server.tasks import InMemoryTaskStore
from a2a.types import AgentCard

# Color codes for colorful logging
class Colors:
    HEADER = '\033[95m'
    OKBLUE = '\033[94m'
    OKCYAN = '\033[96m'
    OKGREEN = '\033[92m'
    WARNING = '\033[93m'
    FAIL = '\033[91m'
    ENDC = '\033[0m'
    BOLD = '\033[1m'
    UNDERLINE = '\033[4m'
    PURPLE = '\033[35m'
    ORANGE = '\033[33m'
    PINK = '\033[95m'
    # Additional colors for more variety
    LIGHT_BLUE = '\033[94m'
    LIGHT_GREEN = '\033[92m'
    LIGHT_RED = '\033[91m'
    LIGHT_YELLOW = '\033[93m'
    LIGHT_MAGENTA = '\033[95m'
    DARK_GRAY = '\033[90m'
    LIGHT_GRAY = '\033[37m'

def log_a2a_protocol(message: str, direction: str = "→", sender: str = "", receiver: str = ""):
    """Log A2A protocol messages with special formatting."""
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.OKCYAN}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    
    if direction == "→":
        if sender and receiver:
            print(f"{Colors.LIGHT_MAGENTA}[A2A OUT]{Colors.ENDC} {caller_info} | from {Colors.LIGHT_GREEN}{sender}{Colors.ENDC} to {Colors.LIGHT_GREEN}{receiver}{Colors.ENDC} : {Colors.LIGHT_BLUE}{message}{Colors.ENDC}")
        else:
            print(f"{Colors.LIGHT_MAGENTA}[A2A OUT]{Colors.ENDC} {caller_info} | {Colors.LIGHT_BLUE}{message}{Colors.ENDC}")
    elif direction == "←":
        if sender and receiver:
            print(f"{Colors.LIGHT_YELLOW}[A2A IN]{Colors.ENDC} {caller_info} | from {Colors.LIGHT_GREEN}{sender}{Colors.ENDC} to {Colors.LIGHT_GREEN}{receiver}{Colors.ENDC} : {Colors.LIGHT_BLUE}{message}{Colors.ENDC}")
        else:
            print(f"{Colors.LIGHT_YELLOW}[A2A IN]{Colors.ENDC} {caller_info} | {Colors.LIGHT_BLUE}{message}{Colors.ENDC}")
    else:
        if sender and receiver:
            print(f"{Colors.LIGHT_MAGENTA}[A2A]{Colors.ENDC} {caller_info} | from {Colors.LIGHT_GREEN}{sender}{Colors.ENDC} to {Colors.LIGHT_GREEN}{receiver}{Colors.ENDC} : {Colors.LIGHT_BLUE}{message}{Colors.ENDC}")
        else:
            print(f"{Colors.LIGHT_MAGENTA}[A2A]{Colors.ENDC} {caller_info} | {Colors.LIGHT_BLUE}{message}{Colors.ENDC}")

def log_a2a_api_call(api_name: str, details: str = ""):
    """Log A2A API calls specifically."""
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.OKCYAN}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    # print(f"{Colors.OKCYAN}[A2A API]{Colors.ENDC} {caller_info} | {Colors.HEADER}{api_name}{Colors.ENDC} | {Colors.OKBLUE}{details}{Colors.ENDC}")

def log_a2a_function_call(function_name: str, details: str = ""):
    """Log A2A function calls specifically."""
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.OKCYAN}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    # print(f"{Colors.HEADER}[A2A FUNC]{Colors.ENDC} {caller_info} | {Colors.HEADER}{function_name}{Colors.ENDC} | {Colors.OKBLUE}{details}{Colors.ENDC}")

def log_error(message: str):
    """Log error message with red color."""
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.LIGHT_GRAY}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    print(f"{Colors.LIGHT_RED}[ERROR]{Colors.ENDC} {caller_info} | {Colors.LIGHT_RED}{message}{Colors.ENDC}")


# Define tools for the agents
def google_search(query: str) -> str:
    """Search the web for current information using Google Custom Search API."""
    import httpx
    import os
    import json
    
    # Get API credentials from environment
    api_key = os.getenv("GOOGLE_SEARCH_API_KEY")
    search_engine_id = os.getenv("GOOGLE_SEARCH_ENGINE_ID")
    
    # Fallback to mock if API not configured
    if not api_key or not search_engine_id:
        return f"Search API not configured. Query: {query}\n\nMock results:\n- Trending topic: {query}\n- Engagement: High\n- Source: Social Media\n- Time: Last 24 hours"
    
    try:
        # Google Custom Search API endpoint
        url = "https://www.googleapis.com/customsearch/v1"
        params = {
            "key": api_key,
            "cx": search_engine_id,
            "q": query,
            "num": 5,  # Number of results
            "dateRestrict": "d1"  # Last 24 hours
        }
        
        # Make API request
        with httpx.Client(timeout=10.0) as client:
            response = client.get(url, params=params)
            response.raise_for_status()
            data = response.json()
        
        # Parse results
        if "items" in data and data["items"]:
            results = []
            for item in data["items"][:3]:  # Top 3 results
                title = item.get("title", "No title")
                snippet = item.get("snippet", "No description")
                link = item.get("link", "")
                results.append(f"• {title}\n  {snippet}\n  Source: {link}")
            
            return f"Search results for '{query}':\n\n" + "\n\n".join(results)
        else:
            return f"No recent results found for '{query}'. This might be a very new trend or the search API needs adjustment."
            
    except httpx.HTTPError as e:
        return f"Search API error: {str(e)}\n\nFallback mock results for '{query}':\n- Trending topic: {query}\n- Engagement: High\n- Source: Social Media"
    except Exception as e:
        return f"Search error: {str(e)}\n\nFallback mock results for '{query}':\n- Trending topic: {query}\n- Engagement: High\n- Source: Social Media"

def create_agent_a2a_server(agent_executor, agent_card: AgentCard) -> A2AStarletteApplication:
    log_a2a_function_call("DefaultRequestHandler()", f"agent: {agent_card.name}, executor_type: {type(agent_executor).__name__}")
    request_handler = DefaultRequestHandler(agent_executor=agent_executor, task_store=InMemoryTaskStore())
    
    log_a2a_function_call("A2AStarletteApplication()", f"agent: {agent_card.name}, url: {agent_card.url}, handler_type: {type(request_handler).__name__}")
    app = A2AStarletteApplication(agent_card=agent_card, http_handler=request_handler)
    return app


async def run_server(create_agent_function, port: int, name: str):
    try:
        log_a2a_function_call("create_agent_function()", f"name: {name}, port: {port}")
        app = create_agent_function()
        log_a2a_function_call("app.build()", f"server: {name}, app_type: {type(app).__name__}")
        
        config = uvicorn.Config(app.build(), host="127.0.0.1", port=port, log_level="error", loop="asyncio")
        log_a2a_function_call("uvicorn.Config()", f"host: 127.0.0.1, port: {port}, log_level: error, loop: asyncio")
        
        server = uvicorn.Server(config)
        log_a2a_function_call("uvicorn.Server()", f"config: {type(config).__name__}")
        
        log_a2a_api_call("server.serve()", f"server: {name}, port: {port}, host: 127.0.0.1")
        await server.serve()
    except Exception as e:
        log_error(f"run_server() error: {e} - name: {name}, port: {port}")
