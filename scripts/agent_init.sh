#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/agent_lib.sh"

REPO_PATH="${1:-.}"
REPO_PATH=$(cd "$REPO_PATH" && pwd)

is_git_repo "$REPO_PATH" || die "Not a git repo: $REPO_PATH"

AGENT_DIR="$REPO_PATH/.agent"
mkdir -p "$AGENT_DIR"

# Create tasks.md template
TASKS_FILE="$AGENT_DIR/tasks.md"
if [[ ! -f "$TASKS_FILE" ]]; then
    cat > "$TASKS_FILE" <<'EOF'
# Agent Tasks

Add tasks below in this format:

- [ ] TASK: <Short title>
  - Context: <What this task is about>
  - Acceptance: <How to verify it's done>
  - Notes: <Any additional info>

## Example:

- [ ] TASK: Add user authentication
  - Context: Need JWT-based auth for the API
  - Acceptance: POST /login returns a JWT token, protected routes verify it
  - Notes: Use the existing User model from database

## Task States:
- `[ ]` = Pending
- `[x]` = Complete
- `[!]` = Blocked (agent will add reason)

---

## Your Tasks:


EOF
    echo "Created $TASKS_FILE"
else
    echo "$TASKS_FILE already exists (skipped)"
fi

# Create config.json template
CONFIG_FILE="$AGENT_DIR/config.json"
if [[ ! -f "$CONFIG_FILE" ]]; then
    cat > "$CONFIG_FILE" <<'EOF'
{
  "max_tasks_per_run": 2,
  "branch_prefix": "agent",
  "test_command": "",
  "format_commands": []
}
EOF
    echo "Created $CONFIG_FILE"
else
    echo "$CONFIG_FILE already exists (skipped)"
fi

# Offer to add to .gitignore
GITIGNORE="$REPO_PATH/.gitignore"
if [[ -f "$GITIGNORE" ]] && ! grep -q "^\.agent/$" "$GITIGNORE"; then
    read -p "Add .agent/ to .gitignore? [y/N] " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        echo "" >> "$GITIGNORE"
        echo "# Agent runner logs" >> "$GITIGNORE"
        echo ".agent/" >> "$GITIGNORE"
        echo "Added .agent/ to .gitignore"
    fi
fi

echo ""
echo "✓ Agent initialized in $REPO_PATH"
echo ""
echo "Next steps:"
echo "  1. Edit $TASKS_FILE and add tasks"
echo "  2. Run: agent run $REPO_PATH"
echo "  3. Check status: agent status $REPO_PATH"
