import asyncio
import json
import uuid
from typing import Any

import httpx
from a2a.client import A2AClient
from a2a.types import AgentCard, MessageSendParams, SendMessageRequest

from common import log_a2a_function_call, log_a2a_protocol, log_error, Colors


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
                agent_card_response = await httpx_client.get(agent_card_url)
                log_a2a_function_call(
                    "agent_card_response",
                    f"status_code: {agent_card_response.status_code}, content_length: {len(agent_card_response.content)}",
                )

                agent_card_data = self._agent_info_cache[agent_url] = agent_card_response.json()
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
            response = await client.send_message(request)
            log_a2a_protocol(
                f"Received response from {agent_card.name} - response_type: {type(response).__name__}",
                "←",
                f"Agent_{agent_card.name}",
                "A2A_Client",
            )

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
    import os
    log_a2a_function_call("run_client_tests()", "Starting client tests for all three agents")
    a2a_client = A2ASimpleClient()
    log_a2a_function_call("A2ASimpleClient()", f"default_timeout: {a2a_client.default_timeout}s")

    # Get agent URLs from environment variables or use defaults
    trending_url = os.getenv("TRENDING_AGENT_URL", "http://localhost:10020")
    analyzer_url = os.getenv("ANALYZER_AGENT_URL", "http://localhost:10021")
    host_url = os.getenv("HOST_AGENT_URL", "http://localhost:10022")

    log_a2a_protocol("=== TRENDING AGENT TEST ===", "", "Test_Orchestrator", "Trending_Agent")
    trending_query = "What's trending today?"
    log_a2a_function_call(
        "a2a_client.create_task()", f"agent_url: {trending_url}, query: '{trending_query}'"
    )
    trending_topics = await a2a_client.create_task(trending_url, trending_query)
    print(
        f"{Colors.BOLD}{Colors.LIGHT_MAGENTA}Trending Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{trending_topics}{Colors.ENDC}"
    )

    log_a2a_protocol("=== ANALYZER AGENT TEST ===", "", "Test_Orchestrator", "Analyzer_Agent")
    analyzer_query = "Analyze the trend AI in Social Media"
    log_a2a_function_call(
        "a2a_client.create_task()", f"agent_url: {analyzer_url}, query: '{analyzer_query}'"
    )
    analysis = await a2a_client.create_task(analyzer_url, analyzer_query)
    print(f"{Colors.BOLD}{Colors.LIGHT_YELLOW}Analyzer Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{analysis}{Colors.ENDC}")

    log_a2a_protocol("=== HOST AGENT TEST ===", "", "Test_Orchestrator", "Host_Agent")
    host_query = "Find the most relevant trends in the web today, choose randomly one of the top trends, and give me a complete analysis of it with quantitative data"
    log_a2a_function_call(
        "a2a_client.create_task()", f"agent_url: {host_url}, query: '{host_query[:50]}...'")
    host_analysis = await a2a_client.create_task(host_url, host_query)
    print(f"{Colors.BOLD}{Colors.LIGHT_GREEN}Host Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{host_analysis}{Colors.ENDC}")

    log_a2a_function_call("run_client_tests() complete", "All three agent tests completed")


if __name__ == "__main__":
    asyncio.run(run_client_tests())
