#!/usr/bin/env python3
"""
Example usage of the enhanced A2ASimpleClient with OpenAI LLM integration.
This script demonstrates how the LLM can intelligently decide which agent to call.
"""

import asyncio
import os
from client import A2ASimpleClient
from common import Colors


async def main():
    # Get OpenAI API key from environment variable
    openai_api_key = os.getenv("OPENAI_API_KEY")
    
    if not openai_api_key:
        print(f"{Colors.FAIL}Error: OPENAI_API_KEY environment variable is not set.{Colors.ENDC}")
        print(f"{Colors.LIGHT_BLUE}Please set your OpenAI API key: export OPENAI_API_KEY='your-api-key-here'{Colors.ENDC}")
        return
    
    # Initialize the enhanced client
    client = A2ASimpleClient(openai_api_key=openai_api_key)
    
    print(f"{Colors.BOLD}{Colors.HEADER}A2A Simple Client with OpenAI LLM Integration{Colors.ENDC}")
    print(f"{Colors.LIGHT_BLUE}The LLM will intelligently decide which agent to call based on your query.{Colors.ENDC}\n")
    
    # Example queries that will trigger different agents
    queries = [
        "What's trending today?",
        "Analyze the trend of AI in Social Media",
        "Find the most relevant trends in the web today, choose randomly one of the top trends, and give me a complete analysis of it with quantitative data",
        "What are the latest developments in technology?",
        "Give me a detailed analysis of cryptocurrency trends"
    ]
    
    for i, query in enumerate(queries, 1):
        print(f"{Colors.BOLD}{Colors.HEADER}=== Example {i} ==={Colors.ENDC}")
        print(f"{Colors.BOLD}User Query:{Colors.ENDC} {Colors.LIGHT_BLUE}{query}{Colors.ENDC}")
        
        try:
            # Use the smart query method that lets the LLM decide
            result = await client.smart_query(query)
            print(f"{Colors.BOLD}{Colors.OKGREEN}Agent Response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{result}{Colors.ENDC}")
        except Exception as e:
            print(f"{Colors.BOLD}{Colors.FAIL}Error:{Colors.ENDC} {Colors.LIGHT_RED}{str(e)}{Colors.ENDC}")
        
        print(f"{Colors.DARK_GRAY}{'='*60}{Colors.ENDC}\n")
    
    # Interactive mode
    print(f"{Colors.BOLD}{Colors.HEADER}Interactive Mode{Colors.ENDC}")
    print(f"{Colors.LIGHT_BLUE}Type your queries and the LLM will decide which agent to call.{Colors.ENDC}")
    print(f"{Colors.LIGHT_BLUE}Type 'quit' to exit.{Colors.ENDC}\n")
    
    while True:
        try:
            user_input = input(f"{Colors.BOLD}{Colors.OKCYAN}Enter your query: {Colors.ENDC}")
            
            if user_input.lower() in ['quit', 'exit', 'q']:
                break
            
            if user_input.strip():
                print(f"{Colors.LIGHT_BLUE}Processing...{Colors.ENDC}")
                result = await client.smart_query(user_input)
                print(f"{Colors.BOLD}{Colors.OKGREEN}Response:{Colors.ENDC}\n{Colors.LIGHT_BLUE}{result}{Colors.ENDC}\n")
        
        except KeyboardInterrupt:
            print(f"\n{Colors.LIGHT_BLUE}Goodbye!{Colors.ENDC}")
            break
        except Exception as e:
            print(f"{Colors.BOLD}{Colors.FAIL}Error:{Colors.ENDC} {Colors.LIGHT_RED}{str(e)}{Colors.ENDC}\n")


if __name__ == "__main__":
    asyncio.run(main()) 