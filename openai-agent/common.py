
import asyncio
import os
import uvicorn
from typing import Any

from a2a.server.apps import A2AStarletteApplication
from a2a.server.request_handlers import DefaultRequestHandler
from a2a.server.tasks import InMemoryTaskStore
from a2a.types import AgentCard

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
    LIGHT_BLUE = '\033[94m'
    LIGHT_GREEN = '\033[92m'
    LIGHT_RED = '\033[91m'
    LIGHT_YELLOW = '\033[93m'
    LIGHT_MAGENTA = '\033[95m'
    DARK_GRAY = '\033[90m'
    LIGHT_GRAY = '\033[37m'

def log_error(message: str):
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.LIGHT_GRAY}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    print(f"{Colors.LIGHT_RED}[ERROR]{Colors.ENDC} {caller_info} | {Colors.LIGHT_RED}{message}{Colors.ENDC}")

def log_agent_start(agent_name: str, port: int = None):
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.OKCYAN}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    port_info = f" on port {port}" if port else ""
    print(f"{Colors.OKGREEN}[AGENT START]{Colors.ENDC} {caller_info} | {Colors.BOLD}{agent_name}{Colors.ENDC}{port_info}")

def log_agent_activity(agent_name: str, activity: str):
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.OKCYAN}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    print(f"{Colors.PURPLE}[AGENT]{Colors.ENDC} {caller_info} | {Colors.BOLD}{agent_name}{Colors.ENDC}: {Colors.OKBLUE}{activity}{Colors.ENDC}")

def log_agent_request(agent_name: str, query: str, context_id: str = None):
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.OKCYAN}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    context_info = f" [ctx:{context_id}]" if context_id else ""
    query_preview = query[:50] + "..." if len(query) > 50 else query
    print(f"{Colors.LIGHT_BLUE}[AGENT REQ]{Colors.ENDC} {caller_info} | {Colors.BOLD}{agent_name}{Colors.ENDC}{context_info}: {Colors.LIGHT_GRAY}{query_preview}{Colors.ENDC}")

def log_agent_response(agent_name: str, status: str, context_id: str = None):
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.OKCYAN}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    context_info = f" [ctx:{context_id}]" if context_id else ""
    print(f"{Colors.LIGHT_GREEN}[AGENT RESP]{Colors.ENDC} {caller_info} | {Colors.BOLD}{agent_name}{Colors.ENDC}{context_info}: {Colors.WARNING}{status}{Colors.ENDC}")

def log_system_event(event: str, details: str = ""):
    import traceback
    caller = traceback.extract_stack()[-2]
    caller_info = f"{Colors.OKCYAN}{caller.filename.split('/')[-1]}:{caller.lineno}{Colors.ENDC}"
    details_info = f" | {details}" if details else ""
    print(f"{Colors.HEADER}[SYSTEM]{Colors.ENDC} {caller_info} | {Colors.BOLD}{event}{Colors.ENDC}{details_info}")

def create_agent_a2a_server(agent_executor, agent_card: AgentCard) -> A2AStarletteApplication:
    request_handler = DefaultRequestHandler(agent_executor=agent_executor, task_store=InMemoryTaskStore())
    app = A2AStarletteApplication(agent_card=agent_card, http_handler=request_handler)
    return app

async def run_server(create_agent_function, port: int, name: str):
    try:
        app = create_agent_function()
        config = uvicorn.Config(app.build(), host="0.0.0.0", port=port, log_level="error", loop="asyncio")
        server = uvicorn.Server(config)
        await server.serve()
    except Exception as e:
        log_error(f"run_server() error: {e} - name: {name}, port: {port}")


