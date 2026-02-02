#!/bin/bash
set -euo pipefail

# Clear Portkey headers to use direct Anthropic API
unset ANTHROPIC_CUSTOM_HEADERS

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/agent_lib.sh"

# Parse arguments
REPO_PATH="${1:-.}"
REPO_PATH=$(cd "$REPO_PATH" && pwd)  # Normalize to absolute path

# Validate
is_git_repo "$REPO_PATH" || die "Not a git repo: $REPO_PATH"

# Initialize if needed
if [[ ! -f "$REPO_PATH/.agent/tasks.md" ]]; then
    echo "No tasks file found. Run: agent init $REPO_PATH"
    exit 1
fi

# Load config
CONFIG_FILE="$REPO_PATH/.agent/config.json"
MAX_TASKS=2  # Default
if [[ -f "$CONFIG_FILE" ]]; then
    MAX_TASKS=$(jq -r '.max_tasks_per_run // 2' "$CONFIG_FILE")
fi
MAX_TASKS=${AGENT_MAX_TASKS:-$MAX_TASKS}

# Setup logging
REPO_NAME=$(basename "$REPO_PATH")
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_DIR="$HOME/.agent/logs"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/${REPO_NAME}-${TIMESTAMP}.log"

# Clean old logs (older than 30 days)
find "$LOG_DIR" -name "*.log" -mtime +30 -delete 2>/dev/null || true

echo "=== Agent Run Started: $(date) ===" | tee "$LOG_FILE"
echo "Repo: $REPO_PATH" | tee -a "$LOG_FILE"
echo "Max tasks: $MAX_TASKS" | tee -a "$LOG_FILE"
echo "Log: $LOG_FILE" | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"

# Ensure safe branch
BRANCH=$(ensure_branch "$REPO_PATH")
echo "Running on branch: $BRANCH" | tee -a "$LOG_FILE"

# Detect repo context
REPO_CONTEXT=$(detect_repo_context "$REPO_PATH")
echo "Context: $REPO_CONTEXT" | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"

# Safety policy for Claude
POLICY="You are a careful, autonomous junior engineer working on tasks.

SAFETY RULES (CRITICAL):
- Make minimal, reversible changes only
- Never use sudo or destructive commands (rm -rf, git clean -fdx, etc.)
- Never read/write .env*, *.key, *.pem, ~/.ssh, ~/.aws unless explicitly instructed
- Never edit .git/ directly; use git commands only
- Do not install new dependencies without noting it in your summary
- If you need a decision, make a reasonable choice and document it

WORKFLOW:
1. Read the task requirements carefully
2. Explore the codebase to understand context
3. Implement the minimal changes needed
4. Run formatting and tests (will be run automatically after)
5. Summarize: what you changed, files touched, any decisions made

REPO CONTEXT:
$REPO_CONTEXT

Be concise and autonomous. Make reasonable decisions without asking questions."

# Main task loop
for ((i=1; i<=MAX_TASKS; i++)); do
    echo "=== Task $i/$MAX_TASKS ===" | tee -a "$LOG_FILE"

    # Get next task
    TASK_DATA=$(next_task "$REPO_PATH")
    if [[ -z "$TASK_DATA" ]]; then
        echo "No more tasks to run" | tee -a "$LOG_FILE"
        exit 0
    fi

    LINE_NUM=$(echo "$TASK_DATA" | cut -d'|' -f1)
    TASK_TEXT=$(echo "$TASK_DATA" | cut -d'|' -f2-)

    echo "Task from line $LINE_NUM:" | tee -a "$LOG_FILE"
    echo "$TASK_TEXT" | tee -a "$LOG_FILE"
    echo "" | tee -a "$LOG_FILE"

    # Build prompt
    PROMPT="$POLICY

$TASK_TEXT

Working directory: $REPO_PATH
Current branch: $BRANCH

Execute this task now."

    # Invoke Claude (using Python wrapper with tool use)
    echo "Invoking Claude..." | tee -a "$LOG_FILE"

    if ! python3 "$SCRIPT_DIR/lib/claude_invoke.py" "$POLICY" "$PROMPT" "$REPO_PATH" 2>&1 | tee -a "$LOG_FILE"; then
        mark_task_blocked "$REPO_PATH" "$LINE_NUM" "Claude invocation failed"
        die "Claude invocation failed - see log: $LOG_FILE"
    fi

    echo "" | tee -a "$LOG_FILE"

    # Run checks
    echo "Running checks..." | tee -a "$LOG_FILE"
    if ! run_checks "$REPO_PATH" 2>&1 | tee -a "$LOG_FILE"; then
        echo "Checks failed, attempting fix..." | tee -a "$LOG_FILE"

        # Retry with fix prompt
        FIX_PROMPT="The previous implementation failed checks. Here is the error output:

$(run_checks "$REPO_PATH" 2>&1)

Fix ONLY the failing checks. Do not do new work."

        python3 "$SCRIPT_DIR/lib/claude_invoke.py" "$POLICY" "$FIX_PROMPT" "$REPO_PATH" 2>&1 | tee -a "$LOG_FILE"

        # Re-run checks
        if ! run_checks "$REPO_PATH" 2>&1 | tee -a "$LOG_FILE"; then
            mark_task_blocked "$REPO_PATH" "$LINE_NUM" "Tests failed after retry"
            die "Tests still failing - see log: $LOG_FILE"
        fi
    fi

    echo "Checks passed ✓" | tee -a "$LOG_FILE"

    # Extract task title for commit
    TASK_TITLE=$(echo "$TASK_TEXT" | grep "TASK:" | sed 's/.*TASK: //')

    # Checkpoint commit
    checkpoint_commit "$REPO_PATH" "agent: $TASK_TITLE"
    echo "Committed changes ✓" | tee -a "$LOG_FILE"

    # Mark done
    mark_task_done "$REPO_PATH" "$LINE_NUM"
    echo "Task marked complete ✓" | tee -a "$LOG_FILE"
    echo "" | tee -a "$LOG_FILE"
done

echo "=== Agent Run Complete: $(date) ===" | tee -a "$LOG_FILE"
echo "Log saved to: $LOG_FILE"
