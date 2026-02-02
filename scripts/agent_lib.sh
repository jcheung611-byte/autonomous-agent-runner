#!/bin/bash

# Error handling
die() {
    echo "ERROR: $1" >&2
    exit 1
}

# Git operations
is_git_repo() {
    local path="$1"
    git -C "$path" rev-parse --git-dir >/dev/null 2>&1
}

current_branch() {
    local path="$1"
    git -C "$path" rev-parse --abbrev-ref HEAD
}

ensure_not_main() {
    local path="$1"
    local branch=$(current_branch "$path")
    if [[ "$branch" =~ ^(main|master)$ ]]; then
        die "Cannot run on main/master branch"
    fi
}

ensure_branch() {
    local path="$1"
    local branch=$(current_branch "$path")

    if [[ "$branch" =~ ^(main|master|HEAD)$ ]]; then
        local timestamp=$(date +%Y%m%d_%H%M%S)
        local new_branch="agent/${timestamp}"
        git -C "$path" checkout -b "$new_branch" || die "Failed to create branch"
        echo "$new_branch"
    else
        echo "$branch"
    fi
}

# Task parsing
next_task() {
    local path="$1"
    local tasks_file="$path/.agent/tasks.md"

    [[ -f "$tasks_file" ]] || die "No tasks file at $tasks_file"

    # Extract first unchecked task block (multi-line)
    # Returns: line_number|task_text
    awk '
        /^## Your Tasks:/ {
            in_user_tasks=1;
            next
        }
        in_user_tasks && /^- \[ \] TASK:/ {
            capture=1;
            line=NR;
            text=$0
        }
        capture && /^- \[(x|!)\] TASK:/ {
            capture=0
        }
        capture && !/^- \[ \] TASK:/ && !/^$/ {
            text = text "\n" $0
        }
        capture && /^$/ {
            print line "|" text;
            exit
        }
        END {
            if (capture) print line "|" text
        }
    ' "$tasks_file"
}

mark_task_done() {
    local path="$1"
    local line_num="$2"
    local tasks_file="$path/.agent/tasks.md"

    sed -i.bak "${line_num}s/- \[ \]/- [x]/" "$tasks_file"
    rm "${tasks_file}.bak"
}

mark_task_blocked() {
    local path="$1"
    local line_num="$2"
    local reason="$3"
    local tasks_file="$path/.agent/tasks.md"

    sed -i.bak "${line_num}s/- \[ \]/- [!]/" "$tasks_file"
    sed -i.bak "$((line_num + 1))i\\
  - BLOCKED: $reason" "$tasks_file"
    rm "${tasks_file}.bak"
}

# Check execution
run_checks() {
    local path="$1"
    local config_file="$path/.agent/config.json"
    local exit_code=0

    cd "$path" || die "Cannot cd to $path"

    # Load config if exists
    if [[ -f "$config_file" ]]; then
        local test_cmd=$(jq -r '.test_command // empty' "$config_file")
        local format_cmds=$(jq -r '.format_commands[]? // empty' "$config_file")

        # Custom format commands
        if [[ -n "$format_cmds" ]]; then
            while IFS= read -r cmd; do
                echo "Running format: $cmd"
                eval "$cmd" || exit_code=1
            done <<< "$format_cmds"
        fi

        # Custom test command
        if [[ -n "$test_cmd" ]]; then
            echo "Running tests: $test_cmd"
            eval "$test_cmd" || exit_code=1
            return $exit_code
        fi
    fi

    # Default Python checks
    if [[ -f "pyproject.toml" ]] || ls *.py >/dev/null 2>&1; then
        if command -v ruff >/dev/null; then
            ruff format . || exit_code=1
            ruff check . || exit_code=1
        fi
        if command -v pytest >/dev/null; then
            pytest -q || exit_code=1
        fi
    fi

    # Default Node checks
    if [[ -f "package.json" ]]; then
        if jq -e '.scripts.test' package.json >/dev/null; then
            npm test || exit_code=1
        fi
    fi

    return $exit_code
}

checkpoint_commit() {
    local path="$1"
    local message="$2"

    cd "$path" || die "Cannot cd to $path"

    if [[ -n "$(git status --porcelain)" ]]; then
        git add -A
        git commit -m "$message" || die "Commit failed"
    else
        echo "No changes to commit"
    fi
}

# Repo context detection
detect_repo_context() {
    local path="$1"
    local context="Repository type: "

    [[ -f "$path/package.json" ]] && context+="Node.js/JavaScript "
    [[ -f "$path/pyproject.toml" ]] && context+="Python "
    [[ -f "$path/go.mod" ]] && context+="Go "
    [[ -f "$path/Cargo.toml" ]] && context+="Rust "

    # Detect frameworks
    if [[ -f "$path/next.config.js" ]] || [[ -f "$path/next.config.mjs" ]]; then
        context+="(Next.js) "
    fi
    if grep -q "django" "$path/requirements.txt" 2>/dev/null; then
        context+="(Django) "
    fi

    echo "$context"
}
