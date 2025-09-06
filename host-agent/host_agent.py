
import asyncio
from typing import Any, AsyncGenerator

from pydantic_ai import Agent
from a2a.server.tasks import TaskUpdater
from a2a.types import TaskState, AgentCard, AgentCapabilities, AgentSkill
from a2a.utils import new_agent_text_message, new_task

from common import (
    log_a2a_protocol,
    log_a2a_function_call,
    log_error,
    create_agent_a2a_server,
    run_server,
)

import dotenv
dotenv.load_dotenv()

class HostAgent:
    """Host agent for orchestrating other agents using Pydantic AI."""

    SYSTEM_INSTRUCTION = """
    You are an expert AI Orchestrator.
    Your primary responsibility is to intelligently interpret user requests, plan the necessary sequence of actions if multiple steps are involved, and delegate them to the most appropriate specialized remote agents.
    You do not perform the tasks yourself but manage their assignment, sequence, and can monitor their status.

    Core Workflow & Decision Making:

    1.  Understand User Intent & Complexity:
        - Carefully analyze the user's request to determine the core task(s) they want to achieve. Pay close attention to keywords and the overall goal.
        - Identify if the request requires a single agent or a sequence of actions from multiple agents.

    2.  Agent Discovery & Selection:
        - You have access to sub_agents with specific capabilities.
        - Based on the user's intent:
            - For single-step requests, select the single most appropriate agent.
            - For multi-step requests, identify all necessary agents and determine the logical order of their execution.

    3.  Task Planning & Sequencing (for Multi-Step Requests):
        - Before delegating, outline the sequence of agent tasks.
        - Identify dependencies: Does Agent B need information from Agent A's completed task?
        - Execute tasks sequentially if there are dependencies.

    4.  Task Delegation & Management:
        - For the first step, provide the message extracted from the user's input.
        - For subsequent steps, include outputs from previous agents as needed.

    Communication with User:
        - Clearly inform which agent handles each task and report results.
        - Ask for clarification if necessary information is missing.
    """

    def __init__(self, trending_agent_url: str = None, analyzer_agent_url: str = None):
        import os
        self.trending_agent_url = trending_agent_url or os.getenv("TRENDING_AGENT_URL", "http://localhost:10020")
        self.analyzer_agent_url = analyzer_agent_url or os.getenv("ANALYZER_AGENT_URL", "http://localhost:10021")
        self.agent = Agent(model="gpt-4", system_prompt=self.SYSTEM_INSTRUCTION)

    async def stream(self, query: str, context_id: str) -> AsyncGenerator[dict[str, Any], None]:
        """Stream the agent response."""
        log_a2a_protocol(
            f"HostAgent.stream() called with query: '{query[:50]}{'...' if len(query) > 50 else ''}', context_id: {context_id}",
            "←",
            "User",
            "HostAgent",
        )

        try:
            yield {
                "is_task_complete": False,
                "require_user_input": False,
                "content": "Analyzing your request and planning the workflow...",
            }
            log_a2a_protocol(
                "HostAgent.stream() yielding status update - analyzing request and planning workflow",
                "→",
                "HostAgent",
                "A2A_System",
            )

            # For now, we'll use a simple approach where the host agent
            # determines the workflow and provides guidance
            workflow_request = f"""
            User request: {query}
            
            Available agents:
            - Trending Topics Agent: {self.trending_agent_url}
            - Trend Analyzer Agent: {self.analyzer_agent_url}
            
            Please provide a workflow plan and guidance for this request.
            """
            log_a2a_function_call(
                "workflow_request creation",
                f"query_length: {len(query)}, trending_url: {self.trending_agent_url}, analyzer_url: {self.analyzer_agent_url}",
            )

            response = await self.agent.run(workflow_request)
            log_a2a_function_call(
                "self.agent.run()",
                f"workflow_request_length: {len(workflow_request)}, response_length: {len(response.output)}",
            )

            yield {
                "is_task_complete": True,
                "require_user_input": False,
                "content": response.output,
            }
            log_a2a_protocol(
                f"HostAgent.stream() yielding final response - task complete, content_length: {len(response.output)}",
                "→",
                "HostAgent",
                "A2A_System",
            )

        except Exception as e:
            log_error(f"HostAgent.stream() error: {str(e)} - query: '{query[:30]}...', context_id: {context_id}")
            yield {
                "is_task_complete": False,
                "require_user_input": True,
                "content": f"Error processing request: {str(e)}",
            }
            log_a2a_protocol(
                f"HostAgent.stream() yielding error response - require_user_input: True", "→", "HostAgent", "A2A_System"
            )


class HostAgentExecutor:
    """Executor for the Host Agent."""

    def __init__(self, trending_agent_url: str = None, analyzer_agent_url: str = None):
        self.agent = HostAgent(trending_agent_url, analyzer_agent_url)

    async def execute(self, context, event_queue):
        """Execute the host agent."""
        from a2a.server.agent_execution import RequestContext
        from a2a.server.events import EventQueue
        from a2a.types import Part, TextPart

        log_a2a_function_call(
            "HostAgentExecutor.execute()", f"context_id: {context.context_id}, context_type: {type(context).__name__}"
        )

        query = context.get_user_input()
        log_a2a_function_call(
            "context.get_user_input()", f"query: '{query[:50]}{'...' if len(query) > 50 else ''}', context_id: {context.context_id}"
        )

        task = context.current_task
        if not task:
            task = new_task(context.message)
            log_a2a_function_call("new_task()", f"message_id: {context.message.message_id}, task_id: {task.id}")
            await event_queue.enqueue_event(task)
            log_a2a_function_call("event_queue.enqueue_event()", f"task_id: {task.id}, event_type: {type(task).__name__}")
        else:
            log_a2a_function_call(
                "Using existing task", f"task_id: {task.id}, task_state: {getattr(task, 'state', 'unknown')}"
            )

        updater = TaskUpdater(event_queue, task.id, task.context_id)
        log_a2a_function_call("TaskUpdater()", f"task_id: {task.id}, context_id: {task.context_id}")

        try:
            async for item in self.agent.stream(query, task.context_id):
                is_task_complete = item["is_task_complete"]
                require_user_input = item["require_user_input"]
                content = item["content"]

                log_a2a_function_call(
                    "Processing stream item",
                    f"is_complete: {is_task_complete}, require_input: {require_user_input}, content_length: {len(content)}",
                )

                if not is_task_complete and not require_user_input:
                    message = new_agent_text_message(content, task.context_id, task.id)
                    log_a2a_function_call(
                        "new_agent_text_message()",
                        f"content_length: {len(content)}, context_id: {task.context_id}, task_id: {task.id}",
                    )

                    await updater.update_status(TaskState.working, message)
                    log_a2a_function_call(
                        "TaskUpdater.update_status()", f"state: working, task_id: {task.id}, message_id: {message.message_id}"
                    )
                elif require_user_input:
                    message = new_agent_text_message(content, task.context_id, task.id)
                    log_a2a_function_call(
                        "new_agent_text_message()",
                        f"content_length: {len(content)}, context_id: {task.context_id}, task_id: {task.id}",
                    )

                    await updater.update_status(TaskState.input_required, message, final=True)
                    log_a2a_function_call(
                        "TaskUpdater.update_status()",
                        f"state: input_required, task_id: {task.id}, final: True, message_id: {message.message_id}",
                    )
                    break
                else:
                    parts = [Part(root=TextPart(text=content))]
                    log_a2a_function_call(
                        "Creating artifact parts", f"parts_count: {len(parts)}, content_length: {len(content)}"
                    )

                    await updater.add_artifact(parts, name="orchestration_results")
                    log_a2a_function_call(
                        "TaskUpdater.add_artifact()",
                        f"name: orchestration_results, task_id: {task.id}, parts_count: {len(parts)}",
                    )

                    await updater.complete()
                    log_a2a_function_call("TaskUpdater.complete()", f"task_id: {task.id}")
                    break

        except Exception as e:
            log_error(
                f"HostAgentExecutor.execute() error: {str(e)} - context_id: {context.context_id}, task_id: {task.id if task else 'None'}"
            )
            from a2a.utils.errors import ServerError
            from a2a.types import InternalError

            raise ServerError(error=InternalError()) from e

def main():
    host_agent_card = AgentCard(
        name="Trend Analysis Host",
        url="http://localhost:10022",
        description="Orchestrates trend discovery and analysis using specialized agents",
        version="1.0",
        capabilities=AgentCapabilities(streaming=True),
        defaultInputModes=["text/plain"],
        defaultOutputModes=["application/json"],
        skills=[
            AgentSkill(
                id="comprehensive_trend_analysis",
                name="Comprehensive Trend Analysis",
                description="Finds trending topics and provides deep analysis of the most relevant one",
                tags=["trends", "analysis", "orchestration", "insights"],
                examples=[
                    "Analyze current trends",
                    "What's trending and why is it important?",
                    "Give me a comprehensive trend report",
                ],
            )
        ],
    )

    def create_agent():
        return create_agent_a2a_server(
            HostAgentExecutor(), host_agent_card
        )

    import os
    port = int(os.getenv("PORT", 10022))
    asyncio.run(run_server(create_agent, port, "Host Agent"))

if __name__ == "__main__":
    main()
