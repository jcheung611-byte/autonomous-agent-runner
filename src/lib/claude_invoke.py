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

def ripgrep(query, path=".", case_insensitive=False, file_type=None):
    """Tool: Search for pattern in files using ripgrep"""
    try:
        import subprocess
        cmd = ["rg", query, path]
        if case_insensitive:
            cmd.insert(1, "-i")
        if file_type:
            cmd.extend(["-t", file_type])
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        return result.stdout if result.stdout else "No matches found"
    except Exception as e:
        return f"Error running ripgrep: {e}"

def glob_files(pattern):
    """Tool: Find files matching glob pattern"""
    try:
        import glob
        matches = glob.glob(pattern, recursive=True)
        if not matches:
            return "No files found matching pattern"
        return "\n".join(sorted(matches))
    except Exception as e:
        return f"Error running glob: {e}"

def edit_file(path, find, replace, count=1):
    """Tool: Safely replace text in file with bounds checking"""
    try:
        with open(path, 'r') as f:
            content = f.read()

        # Safety: check that find string exists
        if find not in content:
            return f"Error: Find string not found in {path}"

        # Safety: check occurrence count
        occurrences = content.count(find)
        if occurrences > count:
            return f"Error: Found {occurrences} occurrences, expected {count}. Use count parameter to allow multiple replacements."

        new_content = content.replace(find, replace, count)

        with open(path, 'w') as f:
            f.write(new_content)

        return f"Successfully edited {path}"
    except Exception as e:
        return f"Error editing file: {e}"

def apply_patch(path, patch):
    """Tool: Apply unified diff patch to file"""
    try:
        import subprocess
        import tempfile
        with tempfile.NamedTemporaryFile(mode='w', delete=False, suffix='.patch') as f:
            f.write(patch)
            patch_file = f.name

        result = subprocess.run(['patch', path, patch_file],
                              capture_output=True, text=True, timeout=10)
        os.unlink(patch_file)

        if result.returncode == 0:
            return f"Successfully applied patch to {path}"
        else:
            return f"Patch failed: {result.stderr}"
    except Exception as e:
        return f"Error applying patch: {e}"

def execute_bash(command):
    """Tool: Execute bash command (read-only and safe dev commands)"""
    import subprocess

    # Whitelist: read-only commands
    safe_readonly = ['ls', 'cat', 'grep', 'find', 'pwd',
                    'git status', 'git diff', 'git log', 'git branch']

    # Whitelist: dev/build commands (NEW)
    safe_dev = ['npm run build', 'npm run test', 'npm run lint', 'npm test',
                'npm run typecheck', 'yarn build', 'pnpm build',
                'pytest', 'pytest -v', 'pytest -q',
                'npx tsc', 'npx eslint']

    # Blocklist: dangerous commands
    dangerous = ['rm -rf', 'sudo', 'curl', 'wget', 'npm install',
                'git push', 'git reset --hard']

    # Check dangerous first
    if any(danger in command for danger in dangerous):
        return f"Error: Dangerous command blocked: {command}"

    # Check against whitelists
    allowed = (any(command.strip().startswith(safe) for safe in safe_readonly) or
              any(command.strip().startswith(safe) for safe in safe_dev))

    if not allowed:
        return f"Error: Command '{command}' not in whitelist"

    # Execute with timeout (120s for builds)
    try:
        result = subprocess.run(command, shell=True, capture_output=True,
                              text=True, timeout=120)
        return result.stdout + result.stderr
    except subprocess.TimeoutExpired:
        return f"Error: Command timed out after 120 seconds"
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
        "description": "Execute safe bash commands including read-only operations (ls, cat, grep, git status) and build/test commands (npm run build, npm test, pytest). Dangerous commands are blocked.",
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
    },
    {
        "name": "ripgrep",
        "description": "Search for text patterns in files using ripgrep. More powerful than grep. Use for finding code patterns, variable usage, imports, function definitions, etc.",
        "input_schema": {
            "type": "object",
            "properties": {
                "query": {
                    "type": "string",
                    "description": "Search pattern (regex supported)"
                },
                "path": {
                    "type": "string",
                    "description": "Directory to search (defaults to current directory)",
                    "default": "."
                },
                "case_insensitive": {
                    "type": "boolean",
                    "description": "Case insensitive search",
                    "default": False
                },
                "file_type": {
                    "type": "string",
                    "description": "File type filter (ts, js, py, jsx, tsx, etc.)"
                }
            },
            "required": ["query"]
        }
    },
    {
        "name": "glob",
        "description": "Find files matching a glob pattern like '**/*.tsx', 'components/**/*.ts', or 'src/**/test_*.py'. Use for discovering files by pattern.",
        "input_schema": {
            "type": "object",
            "properties": {
                "pattern": {
                    "type": "string",
                    "description": "Glob pattern with wildcards (**, *, ?)"
                }
            },
            "required": ["pattern"]
        }
    },
    {
        "name": "edit_file",
        "description": "Safely replace text in a file. More precise than write_file. Includes safety checks to prevent unintended changes. Use this for targeted edits to existing files.",
        "input_schema": {
            "type": "object",
            "properties": {
                "path": {
                    "type": "string",
                    "description": "Path to the file to edit"
                },
                "find": {
                    "type": "string",
                    "description": "Exact text to find (must match exactly)"
                },
                "replace": {
                    "type": "string",
                    "description": "Text to replace with"
                },
                "count": {
                    "type": "integer",
                    "description": "Expected number of occurrences to replace (default 1)",
                    "default": 1
                }
            },
            "required": ["path", "find", "replace"]
        }
    },
    {
        "name": "apply_patch",
        "description": "Apply a unified diff patch to a file. Use for complex multi-line edits. Patch must be in unified diff format.",
        "input_schema": {
            "type": "object",
            "properties": {
                "path": {
                    "type": "string",
                    "description": "Path to the file to patch"
                },
                "patch": {
                    "type": "string",
                    "description": "Unified diff format patch"
                }
            },
            "required": ["path", "patch"]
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
    elif tool_name == "ripgrep":
        return ripgrep(
            tool_input["query"],
            tool_input.get("path", "."),
            tool_input.get("case_insensitive", False),
            tool_input.get("file_type")
        )
    elif tool_name == "glob":
        return glob_files(tool_input["pattern"])
    elif tool_name == "edit_file":
        return edit_file(
            tool_input["path"],
            tool_input["find"],
            tool_input["replace"],
            tool_input.get("count", 1)
        )
    elif tool_name == "apply_patch":
        return apply_patch(tool_input["path"], tool_input["patch"])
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
