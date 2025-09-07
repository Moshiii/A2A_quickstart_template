import asyncio
import json
import uuid
import time
from typing import Any, Optional

import httpx
from fastapi import FastAPI, HTTPException, Query
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, validator
from a2a.client import A2AClient
from a2a.types import AgentCard, MessageSendParams, SendMessageRequest

from common import log_a2a_function_call, log_a2a_protocol, log_error, Colors


# Custom exception classes
class A2AClientError(Exception):
    """Base exception for A2A client errors."""
    pass


class AgentConnectionError(A2AClientError):
    """Raised when unable to connect to an agent."""
    pass


class AgentTimeoutError(A2AClientError):
    """Raised when agent request times out."""
    pass


class AgentResponseError(A2AClientError):
    """Raised when agent returns an error response."""
    pass


class ValidationError(A2AClientError):
    """Raised when input validation fails."""
    pass


# Pydantic models for input validation
class TestRequest(BaseModel):
    """Request model for running agent tests."""
    query: Optional[str] = Field(None, description="Custom query to test agents with")
    timeout: Optional[float] = Field(240.0, ge=10.0, le=600.0, description="Request timeout in seconds")
    
    @validator('query')
    def validate_query(cls, v):
        if v is not None:
            if len(v.strip()) == 0:
                raise ValueError('Query cannot be empty')
            if len(v) > 1000:
                raise ValueError('Query too long (max 1000 characters)')
            # Check for potentially malicious content
            dangerous_patterns = ['<script', 'javascript:', 'data:', 'vbscript:']
            if any(pattern in v.lower() for pattern in dangerous_patterns):
                raise ValueError('Query contains potentially dangerous content')
        return v.strip() if v else v


class TestResponse(BaseModel):
    """Response model for test results."""
    message: str
    results: dict[str, Any]
    timestamp: float
    success: bool


class HealthResponse(BaseModel):
    """Response model for health checks."""
    status: str
    service: str
    timestamp: float
    version: str = "1.0.0"


class A2ASimpleClient:
    """A2A Simple client to call A2A servers."""

    def __init__(self, default_timeout: float = 240.0):
        self._agent_info_cache: dict[str, dict[str, Any] | None] = {}
        self.default_timeout = default_timeout

    async def create_task(self, agent_url: str, message: str) -> str:
        log_a2a_function_call(
            "A2ASimpleClient.create_task()",
            f"agent_url: {agent_url}, message_length: {len(message)}, message_preview: '{message[:50]}{'...' if len(message) > 50 else ''}'",
        )

        timeout_config = httpx.Timeout(
            timeout=self.default_timeout,
            connect=10.0,
            read=self.default_timeout,
            write=10.0,
            pool=5.0,
        )
        log_a2a_function_call(
            "httpx.Timeout()",
            f"timeout: {self.default_timeout}s, connect: 10.0s, read: {self.default_timeout}s, write: 10.0s, pool: 5.0s",
        )

        async with httpx.AsyncClient(timeout=timeout_config) as httpx_client:
            log_a2a_function_call("httpx.AsyncClient()", f"timeout_config: {timeout_config}")

            # Fetch agent card
            if agent_url in self._agent_info_cache and self._agent_info_cache[agent_url] is not None:
                log_a2a_function_call(
                    "Using cached agent card", f"agent_url: {agent_url}, cache_size: {len(self._agent_info_cache)}"
                )
                agent_card_data = self._agent_info_cache[agent_url]
            else:
                agent_card_url = f"{agent_url}/.well-known/agent.json"
                log_a2a_function_call("httpx_client.get()", f"URL: {agent_card_url}")
                try:
                    agent_card_response = await httpx_client.get(agent_card_url)
                    log_a2a_function_call(
                        "agent_card_response",
                        f"status_code: {agent_card_response.status_code}, content_length: {len(agent_card_response.content)}",
                    )
                    
                    if agent_card_response.status_code != 200:
                        raise AgentConnectionError(f"Failed to fetch agent card: HTTP {agent_card_response.status_code}")
                    
                    agent_card_data = self._agent_info_cache[agent_url] = agent_card_response.json()
                except httpx.TimeoutException as e:
                    raise AgentTimeoutError(f"Timeout connecting to agent at {agent_url}: {e}")
                except httpx.ConnectError as e:
                    raise AgentConnectionError(f"Unable to connect to agent at {agent_url}: {e}")
                except httpx.HTTPStatusError as e:
                    raise AgentConnectionError(f"HTTP error connecting to agent at {agent_url}: {e}")
                except Exception as e:
                    raise AgentConnectionError(f"Unexpected error connecting to agent at {agent_url}: {e}")
                log_a2a_protocol(
                    f"Received agent card from {agent_url} - name: {agent_card_data.get('name', 'unknown')}, version: {agent_card_data.get('version', 'unknown')}",
                    "←",
                    f"Agent_{agent_card_data.get('name', 'unknown')}",
                    "A2A_Client",
                )

            agent_card = AgentCard(**agent_card_data)
            log_a2a_function_call(
                "AgentCard()",
                f"name: {agent_card.name}, url: {agent_card.url}, version: {agent_card.version}, capabilities: {agent_card.capabilities}",
            )

            client = A2AClient(httpx_client=httpx_client, agent_card=agent_card)
            log_a2a_function_call(
                "A2AClient()", f"agent: {agent_card.name}, httpx_client: {type(httpx_client).__name__}"
            )

            # Create message payload
            message_id = uuid.uuid4().hex
            send_message_payload = {
                "message": {
                    "role": "user",
                    "parts": [{"kind": "text", "text": message}],
                    "messageId": message_id,
                }
            }
            log_a2a_function_call(
                "send_message_payload creation",
                f"message_id: {message_id}, role: user, parts_count: 1, text_length: {len(message)}",
            )

            request_id = str(uuid.uuid4())
            request = SendMessageRequest(id=request_id, params=MessageSendParams(**send_message_payload))
            log_a2a_function_call(
                "SendMessageRequest()",
                f"id: {request_id}, message_id: {message_id}, params_type: {type(request.params).__name__}",
            )

            log_a2a_function_call("client.send_message()", f"request_id: {request_id}, agent: {agent_card.name}")
            try:
                response = await client.send_message(request)
                log_a2a_protocol(
                    f"Received response from {agent_card.name} - response_type: {type(response).__name__}",
                    "←",
                    f"Agent_{agent_card.name}",
                    "A2A_Client",
                )
            except httpx.TimeoutException as e:
                raise AgentTimeoutError(f"Timeout waiting for response from {agent_card.name}: {e}")
            except httpx.HTTPStatusError as e:
                raise AgentResponseError(f"HTTP error from {agent_card.name}: {e}")
            except Exception as e:
                raise AgentResponseError(f"Unexpected error from {agent_card.name}: {e}")

            try:
                response_dict = response.model_dump(mode="json", exclude_none=True)
                log_a2a_function_call(
                    "response.model_dump()",
                    f"response_type: {type(response).__name__}, dict_keys: {list(response_dict.keys())}",
                )

                if "result" in response_dict and "artifacts" in response_dict["result"]:
                    artifacts = response_dict["result"]["artifacts"]
                    log_a2a_function_call(
                        "Processing artifacts",
                        f"count: {len(artifacts)}, result_keys: {list(response_dict['result'].keys())}",
                    )
                    for i, artifact in enumerate(artifacts):
                        log_a2a_function_call(
                            f"Processing artifact {i}",
                            f"artifact_keys: {list(artifact.keys()) if isinstance(artifact, dict) else 'not_dict'}",
                        )
                        if "parts" in artifact:
                            parts = artifact["parts"]
                            log_a2a_function_call(f"Processing artifact {i} parts", f"parts_count: {len(parts)}")
                            for j, part in enumerate(parts):
                                log_a2a_function_call(
                                    f"Processing part {j}",
                                    f"part_keys: {list(part.keys()) if isinstance(part, dict) else 'not_dict'}",
                                )
                                if "text" in part:
                                    text_content = part["text"]
                                    log_a2a_function_call(
                                        "Extracted text from artifact",
                                        f"artifact_index: {i}, part_index: {j}, text_length: {len(text_content)}",
                                    )
                                    return text_content

                log_a2a_function_call(
                    "No artifacts found", f"returning full response, response_size: {len(str(response_dict))}"
                )
                return json.dumps(response_dict, indent=2)
            except Exception as e:
                log_error(
                    f"A2ASimpleClient.create_task() error: {e} - agent_url: {agent_url}, request_id: {request_id}"
                )
                return str(response)


async def run_client_tests():
    """Run client tests with default settings."""
    a2a_client = A2ASimpleClient()
    return await run_client_tests_with_client(a2a_client, None)


async def run_client_tests_with_client(a2a_client: A2ASimpleClient, custom_query: Optional[str] = None):
    """Run client tests with custom client and optional custom query."""
    import os
    log_a2a_function_call("run_client_tests_with_client()", "Starting client tests for all three agents")
    log_a2a_function_call("A2ASimpleClient()", f"default_timeout: {a2a_client.default_timeout}s")

    # Get agent URLs from environment variables or use defaults
    trending_url = os.getenv("TRENDING_AGENT_URL", "http://localhost:10020")
    analyzer_url = os.getenv("ANALYZER_AGENT_URL", "http://localhost:10021")
    host_url = os.getenv("HOST_AGENT_URL", "http://localhost:10022")

    results = {}

    try:
        # Use custom query if provided, otherwise use default queries
        if custom_query:
            trending_query = custom_query
            analyzer_query = custom_query
            host_query = custom_query
        else:
            trending_query = "What's trending today?"
            analyzer_query = "Analyze the trend AI in Social Media"
            host_query = "Find the most relevant trends in the web today, choose randomly one of the top trends, and give me a complete analysis of it with quantitative data"

        log_a2a_protocol("=== TRENDING AGENT TEST ===", "", "Test_Orchestrator", "Trending_Agent")
        log_a2a_function_call(
            "a2a_client.create_task()", f"agent_url: {trending_url}, query: '{trending_query}'"
        )
        trending_topics = await a2a_client.create_task(trending_url, trending_query)
        results["trending_agent"] = {
            "query": trending_query,
            "response": trending_topics,
            "status": "success"
        }
        print(
            f"{Colors.BOLD}{Colors.LIGHT_MAGENTA}Trending Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{trending_topics}{Colors.ENDC}"
        )

        log_a2a_protocol("=== ANALYZER AGENT TEST ===", "", "Test_Orchestrator", "Analyzer_Agent")
        log_a2a_function_call(
            "a2a_client.create_task()", f"agent_url: {analyzer_url}, query: '{analyzer_query}'"
        )
        analysis = await a2a_client.create_task(analyzer_url, analyzer_query)
        results["analyzer_agent"] = {
            "query": analyzer_query,
            "response": analysis,
            "status": "success"
        }
        print(f"{Colors.BOLD}{Colors.LIGHT_YELLOW}Analyzer Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{analysis}{Colors.ENDC}")

        log_a2a_protocol("=== HOST AGENT TEST ===", "", "Test_Orchestrator", "Host_Agent")
        log_a2a_function_call(
            "a2a_client.create_task()", f"agent_url: {host_url}, query: '{host_query[:50]}...'")
        host_analysis = await a2a_client.create_task(host_url, host_query)
        results["host_agent"] = {
            "query": host_query,
            "response": host_analysis,
            "status": "success"
        }
        print(f"{Colors.BOLD}{Colors.LIGHT_GREEN}Host Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{host_analysis}{Colors.ENDC}")

        log_a2a_function_call("run_client_tests() complete", "All three agent tests completed")
        return results

    except Exception as e:
        log_error(f"Error in run_client_tests(): {e}")
        results["error"] = str(e)
        return results


# FastAPI Application
app = FastAPI(
    title="A2A Client API",
    description="FastAPI wrapper for A2A client that runs agent tests",
    version="1.0.0"
)

@app.get("/")
async def root():
    """Root endpoint with basic information."""
    return {
        "message": "A2A Client API",
        "description": "FastAPI wrapper for A2A client that runs agent tests",
        "endpoints": {
            "/": "This endpoint",
            "/run-tests": "Run all agent tests",
            "/health": "Health check endpoint"
        }
    }

@app.get("/health", response_model=HealthResponse)
async def health_check():
    """Health check endpoint."""
    return HealthResponse(
        status="healthy",
        service="A2A Client API",
        timestamp=time.time()
    )

@app.post("/run-tests", response_model=TestResponse)
async def run_tests(request: TestRequest = None):
    """Run the main client tests against all three agents."""
    try:
        log_a2a_function_call("FastAPI /run-tests endpoint", "Starting agent tests via API")
        
        # Use custom timeout if provided
        if request and request.timeout:
            a2a_client = A2ASimpleClient(default_timeout=request.timeout)
        else:
            a2a_client = A2ASimpleClient()
            
        results = await run_client_tests_with_client(a2a_client, request.query if request else None)
        
        if "error" in results:
            raise HTTPException(status_code=500, detail=results["error"])
        
        return TestResponse(
            message="All agent tests completed successfully",
            results=results,
            timestamp=time.time(),
            success=True
        )
    except HTTPException:
        raise
    except AgentConnectionError as e:
        log_error(f"Agent connection error: {e}")
        raise HTTPException(status_code=502, detail=f"Agent connection failed: {str(e)}")
    except AgentTimeoutError as e:
        log_error(f"Agent timeout error: {e}")
        raise HTTPException(status_code=504, detail=f"Agent request timeout: {str(e)}")
    except AgentResponseError as e:
        log_error(f"Agent response error: {e}")
        raise HTTPException(status_code=502, detail=f"Agent response error: {str(e)}")
    except ValidationError as e:
        log_error(f"Validation error: {e}")
        raise HTTPException(status_code=400, detail=f"Validation error: {str(e)}")
    except Exception as e:
        log_error(f"FastAPI /run-tests error: {e}")
        raise HTTPException(status_code=500, detail=f"Internal server error: {str(e)}")

@app.get("/run-tests", response_model=TestResponse)
async def run_tests_get(
    query: Optional[str] = Query(None, description="Custom query to test agents with"),
    timeout: Optional[float] = Query(240.0, ge=10.0, le=600.0, description="Request timeout in seconds")
):
    """Run the main client tests against all three agents (GET version)."""
    request = TestRequest(query=query, timeout=timeout)
    return await run_tests(request)

if __name__ == "__main__":
    import uvicorn
    import os
    
    # Check if we should run as FastAPI server or direct client
    if os.getenv("FASTAPI_MODE", "false").lower() == "true":
        port = int(os.getenv("PORT", "8080"))
        log_a2a_function_call("Starting FastAPI server", f"port: {port}")
        uvicorn.run(app, host="0.0.0.0", port=port)
    else:
        # Run the original client tests directly
        asyncio.run(run_client_tests())
