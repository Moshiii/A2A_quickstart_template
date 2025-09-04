import asyncio
import json
import uuid
from typing import Any

import httpx
from a2a.client import A2AClient
from a2a.types import AgentCard, MessageSendParams, SendMessageRequest

from common import log_error, Colors


class A2ASimpleClient:
    """A2A Simple client to call A2A servers."""

    def __init__(self, default_timeout: float = 240.0):
        self._agent_info_cache: dict[str, dict[str, Any] | None] = {}
        self.default_timeout = default_timeout

    async def create_task(self, agent_url: str, message: str) -> str:

        timeout_config = httpx.Timeout(
            timeout=self.default_timeout,
            connect=10.0,
            read=self.default_timeout,
            write=10.0,
            pool=5.0,
        )

        async with httpx.AsyncClient(timeout=timeout_config) as httpx_client:

            # Fetch agent card
            if agent_url in self._agent_info_cache and self._agent_info_cache[agent_url] is not None:
                agent_card_data = self._agent_info_cache[agent_url]
            else:
                agent_card_url = f"{agent_url}/.well-known/agent.json"
                agent_card_response = await httpx_client.get(agent_card_url)

                agent_card_data = self._agent_info_cache[agent_url] = agent_card_response.json()

            agent_card = AgentCard(**agent_card_data)

            client = A2AClient(httpx_client=httpx_client, agent_card=agent_card)

            # Create message payload
            message_id = uuid.uuid4().hex
            send_message_payload = {
                "message": {
                    "role": "user",
                    "parts": [{"kind": "text", "text": message}],
                    "messageId": message_id,
                }
            }

            request_id = str(uuid.uuid4())
            request = SendMessageRequest(id=request_id, params=MessageSendParams(**send_message_payload))

            response = await client.send_message(request)

            try:
                response_dict = response.model_dump(mode="json", exclude_none=True)

                if "result" in response_dict and "artifacts" in response_dict["result"]:
                    artifacts = response_dict["result"]["artifacts"]
                    for i, artifact in enumerate(artifacts):
                        if "parts" in artifact:
                            parts = artifact["parts"]
                            for j, part in enumerate(parts):
                                if "text" in part:
                                    text_content = part["text"]
                                    return text_content

                return json.dumps(response_dict, indent=2)
            except Exception as e:
                log_error(
                    f"A2ASimpleClient.create_task() error: {e} - agent_url: {agent_url}, request_id: {request_id}"
                )
                return str(response)


async def run_client_tests():
    a2a_client = A2ASimpleClient()

    trending_query = "What's trending today?"
    trending_topics = await a2a_client.create_task("http://localhost:10020", trending_query)
    print(
        f"{Colors.BOLD}{Colors.LIGHT_MAGENTA}Trending Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{trending_topics}{Colors.ENDC}"
    )

    analyzer_query = "Analyze the trend AI in Social Media"
    analysis = await a2a_client.create_task("http://localhost:10021", analyzer_query)
    print(f"{Colors.BOLD}{Colors.LIGHT_YELLOW}Analyzer Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{analysis}{Colors.ENDC}")

    host_query = "Find the most relevant trends in the web today, choose randomly one of the top trends, and give me a complete analysis of it with quantitative data"
    host_analysis = await a2a_client.create_task("http://localhost:10022", host_query)
    print(f"{Colors.BOLD}{Colors.LIGHT_GREEN}Host Agent response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{host_analysis}{Colors.ENDC}")


if __name__ == "__main__":
    asyncio.run(run_client_tests())
