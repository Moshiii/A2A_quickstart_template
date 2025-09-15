import os
import json
import time
import math
import re
from collections import Counter
from uuid import uuid4
from datetime import datetime
from typing import Dict, List, Optional, Any

import httpx
import jsonschema
from fastapi import FastAPI, HTTPException, Request, Depends
from fastapi.middleware.cors import CORSMiddleware
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from pydantic import BaseModel, Field, ValidationError
import uvicorn

from a2a.client import A2AClient
from a2a.types import (
    AgentCard,
    Message,
    MessageSendParams,
    Part,
    Role,
    SendMessageRequest,
    TextPart,
)

import dotenv
dotenv.load_dotenv()


def _parse_agent_urls_from_env() -> List[str]:
    # Priority 1: AGENT_URLS (comma-separated)
    urls_env = os.getenv("AGENT_URLS", "").strip()
    if urls_env:
        return [u.strip() for u in urls_env.split(",") if u.strip()]

    # Priority 2: individual vars
    candidates = [
        os.getenv("OPENAI_AGENT_URL"),
        os.getenv("TRENDING_AGENT_URL"),
        os.getenv("ANALYZER_AGENT_URL"),
    ]
    urls = [u for u in candidates if u]
    if urls:
        return urls

    # Priority 3: sensible local defaults
    return [
        "http://localhost:9999",   # OpenAI agent (optional)
        "http://localhost:10020",  # Trending agent
        "http://localhost:10021",  # Analyzer agent
    ]


AGENT_URLS: List[str] = _parse_agent_urls_from_env()
AGENT_CARD_WELL_KNOWN_PATH = "/.well-known/agent-card.json"
REQUEST_TIMEOUT = float(os.getenv("REQUEST_TIMEOUT", "30.0"))

# API Gateway authentication
API_GATEWAY_API_KEY = os.getenv("API_GATEWAY_API_KEY", "")
security = HTTPBearer(auto_error=False)


app = FastAPI(
    title="ISEK MCP Server",
    description="Model Context Protocol Server with Agent-to-Agent capabilities",
    version="1.0.0",
    docs_url="/docs",
    openapi_url="/openapi.json",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


class ErrorResponse(BaseModel):
    error: Dict[str, Any] = Field(..., description="Error details")
    trace_id: str = Field(..., description="Request trace identifier")


class HealthResponse(BaseModel):
    status: str = Field(..., description="Health status")
    timestamp: datetime = Field(default_factory=datetime.utcnow, description="Response timestamp")


class AgentMetadata(BaseModel):
    name: str = Field(..., description="Unique agent identifier")
    description: str = Field(..., description="Agent description")
    version: str = Field(default="1.0", description="Agent version")
    tags: List[str] = Field(default_factory=list, description="Agent tags")
    capabilities: Dict[str, Any] = Field(default_factory=dict, description="Agent capabilities")
    url: str = Field(..., description="Agent base URL")
    input_schema: Dict[str, Any] = Field(..., description="JSON Schema for agent inputs")
    output_schema: Optional[Dict[str, Any]] = Field(None, description="JSON Schema for outputs")


class InvokeRequest(BaseModel):
    agent_name: str = Field(..., description="Name of the agent to invoke")
    agent_inputs: Dict[str, Any] = Field(..., description="Inputs for the agent")


class InvokeResponse(BaseModel):
    result: Any = Field(..., description="Agent execution result")
    trace_id: str = Field(..., description="Request trace identifier")


def generate_trace_id() -> str:
    return str(uuid4())


async def verify_api_gateway_auth(credentials: Optional[HTTPAuthorizationCredentials] = Depends(security)) -> bool:
    """Verify API Gateway authentication. If no API key is configured, allow all requests."""
    if not API_GATEWAY_API_KEY:
        # No API key configured, allow all requests (backward compatibility)
        return True
    
    if not credentials:
        raise HTTPException(
            status_code=401,
            detail="Missing authorization header",
            headers={"WWW-Authenticate": "Bearer"},
        )
    
    if credentials.credentials != API_GATEWAY_API_KEY:
        raise HTTPException(
            status_code=401,
            detail="Invalid API key",
            headers={"WWW-Authenticate": "Bearer"},
        )
    
    return True


def validate_json_schema(data: Dict[str, Any], schema: Dict[str, Any]) -> bool:
    try:
        jsonschema.validate(instance=data, schema=schema)
        return True
    except jsonschema.ValidationError:
        return False


def create_error_response(code: str, message: str, trace_id: str, details: Optional[Dict] = None) -> ErrorResponse:
    error: Dict[str, Any] = {"code": code, "message": message}
    if details:
        error["details"] = details
    return ErrorResponse(error=error, trace_id=trace_id)


@app.middleware("http")
async def add_request_correlation(request: Request, call_next):
    start_time = time.time()
    trace_id = request.headers.get("x-request-id") or request.headers.get("traceparent") or generate_trace_id()
    request.state.trace_id = trace_id
    response = await call_next(request)
    response.headers["x-request-id"] = trace_id
    response.headers["x-trace-id"] = trace_id
    response.headers["x-process-time"] = str(time.time() - start_time)
    return response


def bm25_tokenize(text: str) -> List[str]:
    return re.findall(r"\w+", text.lower())


def compute_bm25_scores(agent_cards: List[Dict[str, Any]], query: str, k1: float = 1.5, b: float = 0.75) -> List[float]:
    documents: List[str] = []
    for card in agent_cards:
        doc_parts = [card.get("name", ""), card.get("description", "")]
        for skill in card.get("skills", []) or []:
            doc_parts.append(skill.get("description", ""))
        documents.append(" ".join(doc_parts))

    tokenized_docs = [bm25_tokenize(doc) for doc in documents]
    doc_lens = [len(doc) for doc in tokenized_docs]
    avgdl = sum(doc_lens) / len(doc_lens) if doc_lens else 1

    df: Counter[str] = Counter()
    for doc in tokenized_docs:
        for term in set(doc):
            df[term] += 1

    N = len(tokenized_docs)
    query_terms = bm25_tokenize(query)
    scores: List[float] = []
    for doc in tokenized_docs:
        score = 0.0
        doc_counter = Counter(doc)
        dl = len(doc)
        for term in query_terms:
            if df[term] == 0:
                continue
            idf = math.log(1 + (N - df[term] + 0.5) / (df[term] + 0.5))
            tf = doc_counter[term]
            denom = tf + k1 * (1 - b + b * dl / avgdl)
            score += idf * (tf * (k1 + 1)) / (denom + 1e-8)
        scores.append(score)
    return scores


def transform_agent_card_to_metadata(card_data: Dict[str, Any]) -> AgentMetadata:
    tags: List[str] = []
    for skill in card_data.get("skills", []) or []:
        tags.extend(skill.get("tags", []) or [])

    capabilities = {
        "streaming": card_data.get("capabilities", {}).get("streaming", False),
        "tools": card_data.get("capabilities", {}).get("tools", False),
        "task_execution": True,
    }

    input_schema = card_data.get("input_schema", {})
    if not input_schema:
        # derive a simple default schema
        input_schema = {
            "type": "object",
            "properties": {
                "query": {"type": "string", "description": f"Query for {card_data.get('name', 'agent')}"}
            },
            "required": ["query"],
        }

    return AgentMetadata(
        name=card_data.get("name", "unknown"),
        description=card_data.get("description", ""),
        version=card_data.get("version", "1.0"),
        tags=tags,
        capabilities=capabilities,
        url=card_data.get("url", ""),
        input_schema=input_schema,
        output_schema=card_data.get("output_schema"),
    )


async def get_agents() -> List[Dict[str, Any]]:
    timeout_config = httpx.Timeout(REQUEST_TIMEOUT)
    fetched_cards: List[Dict[str, Any]] = []
    async with httpx.AsyncClient(timeout=timeout_config) as httpx_client:
        for agent_url in AGENT_URLS:
            try:
                resp = await httpx_client.get(f"{agent_url}{AGENT_CARD_WELL_KNOWN_PATH}")
                resp.raise_for_status()
                card = resp.json()
                # Always override card url with the source URL we used to fetch it
                # to avoid relying on hardcoded/local URLs inside agent containers.
                if isinstance(card, dict):
                    card["url"] = str(agent_url).rstrip("/")
                fetched_cards.append(card)
            except Exception:
                continue
    return fetched_cards


@app.get("/v1/health", response_model=HealthResponse)
async def health_check():
    return HealthResponse(status="ok")


@app.get("/v1/ready", response_model=HealthResponse)
async def readiness_check(_: bool = Depends(verify_api_gateway_auth)):
    try:
        cards = await get_agents()
        if not cards:
            raise HTTPException(status_code=503, detail="No agents available")
        return HealthResponse(status="ok")
    except Exception:
        raise HTTPException(status_code=503, detail="Service not ready")


@app.get("/v1/agents", response_model=List[AgentMetadata])
async def list_agents(request: Request, _: bool = Depends(verify_api_gateway_auth)):
    try:
        _ = getattr(request.state, "trace_id", generate_trace_id())
        agent_cards = await get_agents()
        if not agent_cards:
            raise HTTPException(status_code=503, detail="No agents available")
        return [transform_agent_card_to_metadata(card) for card in agent_cards]
    except HTTPException:
        raise
    except Exception as e:
        trace_id = getattr(request.state, "trace_id", generate_trace_id())
        err = create_error_response("EXECUTION_ERROR", "Failed to list agents", trace_id, {"error": str(e)})
        raise HTTPException(status_code=500, detail=err.model_dump())


@app.get("/v1/agents/{name}", response_model=AgentMetadata)
async def get_agent(name: str, request: Request, _: bool = Depends(verify_api_gateway_auth)):
    try:
        _ = getattr(request.state, "trace_id", generate_trace_id())
        agent_cards = await get_agents()
        for card in agent_cards:
            if card.get("name") == name:
                return transform_agent_card_to_metadata(card)
        err = create_error_response("AGENT_NOT_FOUND", f"Agent '{name}' not found", getattr(request.state, "trace_id", generate_trace_id()))
        raise HTTPException(status_code=404, detail=err.model_dump())
    except HTTPException:
        raise
    except Exception as e:
        trace_id = getattr(request.state, "trace_id", generate_trace_id())
        err = create_error_response("EXECUTION_ERROR", f"Failed to get agent {name}", trace_id, {"error": str(e)})
        raise HTTPException(status_code=500, detail=err.model_dump())


@app.post("/v1/invoke", response_model=InvokeResponse)
async def invoke_agent(request_data: InvokeRequest, request: Request, _: bool = Depends(verify_api_gateway_auth)):
    trace_id = getattr(request.state, "trace_id", generate_trace_id())
    try:
        agent_cards = await get_agents()
        agent_card_data: Optional[Dict[str, Any]] = None
        for card in agent_cards:
            if card.get("name") == request_data.agent_name:
                agent_card_data = card
                break

        if not agent_card_data:
            err = create_error_response("AGENT_NOT_FOUND", f"Agent '{request_data.agent_name}' not found", trace_id)
            raise HTTPException(status_code=404, detail=err.model_dump())

        agent_metadata = transform_agent_card_to_metadata(agent_card_data)

        if not validate_json_schema(request_data.agent_inputs, agent_metadata.input_schema):
            err = create_error_response(
                "VALIDATION_FAILED",
                "Input validation failed",
                trace_id,
                {"schema": agent_metadata.input_schema},
            )
            raise HTTPException(status_code=400, detail=err.model_dump())

        timeout_config = httpx.Timeout(REQUEST_TIMEOUT)
        async with httpx.AsyncClient(timeout=timeout_config) as httpx_client:
            agent_card = AgentCard(**agent_card_data)
            client = A2AClient(httpx_client, agent_card=agent_card)

            query_text = (
                json.dumps(request_data.agent_inputs)
                if isinstance(request_data.agent_inputs, dict)
                else str(request_data.agent_inputs)
            )

            msg_params = MessageSendParams(
                message=Message(
                    role=Role.user,
                    parts=[Part(TextPart(text=query_text))],
                    message_id=uuid4().hex,
                )
            )

            response = await client.send_message(
                SendMessageRequest(id=str(uuid4().hex), params=msg_params)
            )

            result = response.root.result.status.message
            return InvokeResponse(result=result, trace_id=trace_id)

    except HTTPException:
        raise
    except ValidationError as e:
        err = create_error_response(
            "VALIDATION_FAILED",
            "Request validation failed",
            trace_id,
            {"errors": e.errors()},
        )
        raise HTTPException(status_code=400, detail=err.model_dump())
    except Exception as e:
        err = create_error_response(
            "EXECUTION_ERROR",
            f"Failed to invoke agent {request_data.agent_name}",
            trace_id,
            {"error": str(e)},
        )
        raise HTTPException(status_code=500, detail=err.model_dump())


def main() -> None:
    import argparse

    parser = argparse.ArgumentParser(description="Run the ISEK MCP server with REST API")
    parser.add_argument("--host", default=os.getenv("HOST", "0.0.0.0"))
    parser.add_argument("--port", type=int, default=int(os.getenv("PORT", "8080")))
    parser.add_argument("--mode", default="rest", choices=["rest"], help="Server mode")

    args = parser.parse_args()
    uvicorn.run(
        "mcp_server:app",
        host=args.host,
        port=args.port,
        log_level=os.getenv("LOG_LEVEL", "info"),
        reload=os.getenv("RELOAD", "false").lower() == "true",
    )


if __name__ == "__main__":
    main()


