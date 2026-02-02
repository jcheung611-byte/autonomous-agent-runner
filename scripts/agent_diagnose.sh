#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/agent_lib.sh"

# Parse arguments
REPO_PATH="${1:-.}"
REPO_PATH=$(cd "$REPO_PATH" && pwd)  # Normalize to absolute path

# Validate
is_git_repo "$REPO_PATH" || die "Not a git repo: $REPO_PATH"

# Setup logging
REPO_NAME=$(basename "$REPO_PATH")
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_DIR="$HOME/.agent/logs"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/${REPO_NAME}-diagnose-${TIMESTAMP}.log"

echo "=== Agent Diagnose Started: $(date) ===" | tee "$LOG_FILE"
echo "Repo: $REPO_PATH" | tee -a "$LOG_FILE"
echo "Log: $LOG_FILE" | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"

# Detect repo context
REPO_CONTEXT=$(detect_repo_context "$REPO_PATH")
echo "Context: $REPO_CONTEXT" | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"

# Diagnose policy for Claude
POLICY="You are a systematic debugger investigating an issue.

WORKFLOW:
1. REPRODUCE: Try to reproduce the issue
   - Run builds, tests, or check symptoms
   - Document exact error messages or behavior
   - Use execute_bash to run commands like 'npm run build' or 'npm test'

2. HYPOTHESIZE: Propose 1-2 root cause hypotheses
   - What could cause this symptom?
   - Use your tools to explore the codebase
   - Use ripgrep to find patterns and usages
   - Use glob to discover relevant files

3. EXPERIMENT: Test hypotheses with minimal experiments
   - Read relevant files with read_file
   - Search for patterns with ripgrep
   - Check configurations
   - Run targeted commands

4. REPORT: Summarize findings
   - What is the root cause?
   - What files are involved?
   - What should be changed?
   - Be specific and actionable

CRITICAL RULES:
- DO NOT make any changes to code
- DO NOT use write_file, edit_file, or apply_patch
- This is investigation only
- Your output will guide the fix

REPO CONTEXT:
$REPO_CONTEXT

Be systematic and thorough."

# Get task description from command line
if [ $# -lt 2 ]; then
    echo "Usage: agent diagnose <repo_path> \"<issue description>\""
    echo "Example: agent diagnose . \"Investigate why Tailwind styling is broken\""
    exit 1
fi

TASK_TEXT="$2"

echo "Issue to diagnose:" | tee -a "$LOG_FILE"
echo "$TASK_TEXT" | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"

# Build full prompt
PROMPT="$POLICY

ISSUE:
$TASK_TEXT

Working directory: $REPO_PATH

Diagnose this issue now. Remember: investigation only, no code changes."

# Invoke Claude with diagnose policy
echo "Invoking Claude for diagnosis..." | tee -a "$LOG_FILE"

if ! python3 "$SCRIPT_DIR/lib/claude_invoke.py" "$POLICY" "$PROMPT" "$REPO_PATH" 2>&1 | tee -a "$LOG_FILE"; then
    die "Claude invocation failed - see log: $LOG_FILE"
fi

echo "" | tee -a "$LOG_FILE"
echo "=== Diagnosis Complete: $(date) ===" | tee -a "$LOG_FILE"
echo "Log saved to: $LOG_FILE"
echo ""
echo "Next steps:"
echo "  1. Review the diagnosis above"
echo "  2. If the root cause is clear, create tasks in .agent/tasks.md"
echo "  3. Run: agent run $REPO_PATH"
