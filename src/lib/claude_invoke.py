#!/usr/bin/env python3
import os
import sys
import json

# Clear ALL DoorDash/Portkey config BEFORE importing anthropic (SDK reads at import time)
for key in ["ANTHROPIC_CUSTOM_HEADERS", "ANTHROPIC_CUSTOM_HEADERS_B64",
            "ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN"]:
    if key in os.environ:
        del os.environ[key]

import anthropic

def read_file(path):
    """Tool: Read file contents"""
    try:
        with open(path, 'r') as f:
            return f.read()
    except Exception as e:
        return f"Error reading file: {e}"

def write_file(path, content):
    """Tool: Write file contents"""
    try:
        os.makedirs(os.path.dirname(path) if os.path.dirname(path) else '.', exist_ok=True)
        with open(path, 'w') as f:
            f.write(content)
        return f"Successfully wrote to {path}"
    except Exception as e:
        return f"Error writing file: {e}"

def list_files(path="."):
    """Tool: List files in directory"""
    try:
        import subprocess
        result = subprocess.run(['ls', '-la', path], capture_output=True, text=True)
        return result.stdout
    except Exception as e:
        return f"Error listing files: {e}"

def execute_bash(command):
    """Tool: Execute bash command (read-only operations only)"""
    # Whitelist only safe, read-only commands
    safe_commands = ['ls', 'cat', 'grep', 'find', 'pwd', 'git status', 'git diff', 'git log']
    if not any(command.strip().startswith(cmd) for cmd in safe_commands):
        return f"Error: Command '{command}' not in safe whitelist"

    try:
        import subprocess
        result = subprocess.run(command, shell=True, capture_output=True, text=True, timeout=10)
        return result.stdout + result.stderr
    except Exception as e:
        return f"Error executing command: {e}"

# Tool definitions for Claude
TOOLS = [
    {
        "name": "read_file",
        "description": "Read the contents of a file. Use this to examine existing code before making changes.",
        "input_schema": {
            "type": "object",
            "properties": {
                "path": {
                    "type": "string",
                    "description": "The path to the file to read (relative to working directory)"
                }
            },
            "required": ["path"]
        }
    },
    {
        "name": "write_file",
        "description": "Write content to a file. This will create the file if it doesn't exist or overwrite it if it does.",
        "input_schema": {
            "type": "object",
            "properties": {
                "path": {
                    "type": "string",
                    "description": "The path to the file to write"
                },
                "content": {
                    "type": "string",
                    "description": "The content to write to the file"
                }
            },
            "required": ["path", "content"]
        }
    },
    {
        "name": "list_files",
        "description": "List files in a directory to understand the codebase structure.",
        "input_schema": {
            "type": "object",
            "properties": {
                "path": {
                    "type": "string",
                    "description": "The directory path to list (defaults to current directory)",
                    "default": "."
                }
            }
        }
    },
    {
        "name": "execute_bash",
        "description": "Execute safe, read-only bash commands like ls, cat, grep, git status. Write operations are not allowed.",
        "input_schema": {
            "type": "object",
            "properties": {
                "command": {
                    "type": "string",
                    "description": "The bash command to execute"
                }
            },
            "required": ["command"]
        }
    }
]

def process_tool_call(tool_name, tool_input):
    """Execute a tool and return the result"""
    if tool_name == "read_file":
        return read_file(tool_input["path"])
    elif tool_name == "write_file":
        return write_file(tool_input["path"], tool_input["content"])
    elif tool_name == "list_files":
        return list_files(tool_input.get("path", "."))
    elif tool_name == "execute_bash":
        return execute_bash(tool_input["command"])
    else:
        return f"Unknown tool: {tool_name}"

def main():
    if len(sys.argv) < 3:
        print("Usage: claude_invoke.py <system_prompt> <user_prompt> [working_dir]", file=sys.stderr)
        sys.exit(1)

    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        print("ERROR: ANTHROPIC_API_KEY not set", file=sys.stderr)
        sys.exit(1)

    system_prompt = sys.argv[1]
    user_prompt = sys.argv[2]
    working_dir = sys.argv[3] if len(sys.argv) > 3 else None

    # Change to working directory if provided
    if working_dir:
        os.chdir(working_dir)

    client = anthropic.Anthropic(api_key=api_key)

    try:
        messages = [{"role": "user", "content": user_prompt}]

        # Agentic loop: keep calling Claude until no more tool use
        max_iterations = 10
        for iteration in range(max_iterations):
            response = client.messages.create(
                model="claude-sonnet-4-5-20250929",
                max_tokens=8192,
                system=system_prompt,
                messages=messages,
                tools=TOOLS
            )

            # Print any text content
            for block in response.content:
                if block.type == "text":
                    print(block.text)

            # Check for tool use
            tool_uses = [block for block in response.content if block.type == "tool_use"]

            if not tool_uses:
                # No more tool calls, we're done
                break

            # Execute tools and build response
            tool_results = []
            for tool_use in tool_uses:
                print(f"\n[Executing: {tool_use.name}]", file=sys.stderr)
                result = process_tool_call(tool_use.name, tool_use.input)
                tool_results.append({
                    "type": "tool_result",
                    "tool_use_id": tool_use.id,
                    "content": result
                })

            # Add assistant message and tool results to conversation
            messages.append({"role": "assistant", "content": response.content})
            messages.append({"role": "user", "content": tool_results})

        else:
            print("\nWarning: Reached maximum iterations", file=sys.stderr)

    except anthropic.APIError as e:
        print(f"API Error: {e}", file=sys.stderr)
        sys.exit(1)
    except Exception as e:
        print(f"Unexpected error: {e}", file=sys.stderr)
        import traceback
        traceback.print_exc()
        sys.exit(1)

if __name__ == "__main__":
    main()
