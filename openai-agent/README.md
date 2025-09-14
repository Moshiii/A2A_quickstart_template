OpenAI Agent (Standalone)

Simple GPT-4 powered agent exposing an A2A-compatible server. Deployable on AWS App Runner.

Run locally
1) pip install -r requirements.txt
2) export OPENAI_API_KEY=...
3) python openai_agent.py

Docker
1) docker build -t openai-agent .
2) docker run -p 9999:9999 -e OPENAI_API_KEY=... openai-agent

App Runner
- Use apprunner.yaml. Provide OPENAI_API_KEY and optional PORT.

