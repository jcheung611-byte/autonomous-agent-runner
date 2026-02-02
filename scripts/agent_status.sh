#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/agent_lib.sh"

REPO_PATH="${1:-.}"
REPO_PATH=$(cd "$REPO_PATH" && pwd)

is_git_repo "$REPO_PATH" || die "Not a git repo: $REPO_PATH"

echo "=== Agent Status ==="
echo "Repo: $REPO_PATH"
echo ""

# Current branch
BRANCH=$(current_branch "$REPO_PATH")
echo "Current branch: $BRANCH"
echo ""

# Next pending task
if [[ -f "$REPO_PATH/.agent/tasks.md" ]]; then
    NEXT_TASK=$(next_task "$REPO_PATH" | cut -d'|' -f2-)
    if [[ -n "$NEXT_TASK" ]]; then
        echo "Next pending task:"
        echo "$NEXT_TASK"
    else
        echo "No pending tasks"
    fi
else
    echo "No tasks file (run: agent init)"
fi
echo ""

# Recent commits
echo "Last 5 commits:"
git -C "$REPO_PATH" log --oneline -5 || echo "No commits yet"
echo ""

# Last run log
REPO_NAME=$(basename "$REPO_PATH")
LAST_LOG=$(ls -t ~/.agent/logs/${REPO_NAME}-*.log 2>/dev/null | head -1 || echo "")
if [[ -n "$LAST_LOG" ]]; then
    echo "Last run log: $LAST_LOG"
else
    echo "No run logs found"
fi
