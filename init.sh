#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
TASK_FILE="$SCRIPT_DIR/task.md"
LEADER_PROMPT="$SCRIPT_DIR/leader.md"
GHERKIN_PROMPT="$SCRIPT_DIR/gherkin.md"
DEVELOPER_PROMPT="$SCRIPT_DIR/developer.md"
REVIEWER_PROMPT="$SCRIPT_DIR/reviewer.md"
QA_PROMPT="$SCRIPT_DIR/qa.md"
OUTPUT_DIR="$SCRIPT_DIR/output"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

header() {
    echo ""
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}  $1${NC}"
    echo -e "${CYAN}========================================${NC}"
    echo ""
}

# Open a file in $EDITOR (falls back to vi) and wait for the user to close it
edit_and_wait() {
    local file="$1"
    local editor="${EDITOR:-vi}"
    echo -e "${YELLOW}Opening ${file} in ${editor}. Save & quit when ready.${NC}"
    "$editor" "$file"
}

# Prompt: [a]ccept / [e]dit / [r]egenerate / [q]uit
approval_gate() {
    local file="$1"
    local label="$2"
    while true; do
        echo ""
        echo -e "${CYAN}── ${label} ─────────────────────────────${NC}"
        echo -e "File: ${BLUE}${file}${NC}"
        echo -e "[${GREEN}a${NC}]ccept   [${YELLOW}e${NC}]dit   [${YELLOW}r${NC}]egenerate   [${RED}q${NC}]uit"
        read -r -p "> " choice
        case "$choice" in
            a|A) return 0 ;;
            e|E) edit_and_wait "$file" ;;
            r|R) return 2 ;;
            q|Q) echo "Aborted."; exit 1 ;;
            *)   echo "Unknown choice." ;;
        esac
    done
}

# Prerequisites
if ! command -v claude &> /dev/null; then
    echo -e "${RED}Error: 'claude' CLI not found. Install Claude Code first.${NC}"
    exit 1
fi

TASK_CONTENT=$(cat "$TASK_FILE")
if echo "$TASK_CONTENT" | grep -q "^<!-- Describe your task here"; then
    echo -e "${RED}Error: Please fill in the task description in .claude/task.md before running.${NC}"
    echo -e "${YELLOW}Edit: $TASK_FILE${NC}"
    exit 1
fi

mkdir -p "$OUTPUT_DIR"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
RUN_DIR="$OUTPUT_DIR/$TIMESTAMP"
mkdir -p "$RUN_DIR"

echo -e "${GREEN}Agent Harness — 5-Phase Pipeline${NC}"
echo -e "Project: ${BLUE}$PROJECT_DIR${NC}"
echo -e "Run:     ${BLUE}$RUN_DIR${NC}"
echo ""

GIT_BRANCH=$(cd "$PROJECT_DIR" && git branch --show-current)
GIT_MODIFIED=$(cd "$PROJECT_DIR" && git diff --name-only HEAD)
GIT_LOG=$(cd "$PROJECT_DIR" && git log --oneline -5)

# ─────────────────────────────────────────────
# Phase 1: Leader — Analyze & Plan
# ─────────────────────────────────────────────
run_leader() {
    header "Phase 1/5: LEADER — Analyzing & Planning"

    local LEADER_SYSTEM
    LEADER_SYSTEM=$(cat "$LEADER_PROMPT")

    local LEADER_INPUT="$LEADER_SYSTEM

---

## Task to Analyze

$TASK_CONTENT

---

## Current Git State
Branch: $GIT_BRANCH
Modified files:
$GIT_MODIFIED

Recent commits:
$GIT_LOG

Analyze this task, read the relevant files, and produce your implementation plan."

    claude --print \
        --allowedTools "Read,Glob,Grep,Bash(git diff:*),Bash(git log:*),Bash(git show:*)" \
        -p "$LEADER_INPUT" \
        > "$RUN_DIR/01_leader_plan.md" 2>&1

    echo -e "${GREEN}Leader plan saved to: $RUN_DIR/01_leader_plan.md${NC}"
}

while true; do
    run_leader
    set +e
    approval_gate "$RUN_DIR/01_leader_plan.md" "Approve Leader Plan?"
    rc=$?
    set -e
    [ $rc -eq 0 ] && break
done

LEADER_PLAN=$(cat "$RUN_DIR/01_leader_plan.md")

# ─────────────────────────────────────────────
# Phase 2: Gherkin — Behavior Spec
# ─────────────────────────────────────────────
run_gherkin() {
    header "Phase 2/5: GHERKIN — Generating Behavior Spec"

    local GHERKIN_SYSTEM
    GHERKIN_SYSTEM=$(cat "$GHERKIN_PROMPT")

    local GHERKIN_INPUT="$GHERKIN_SYSTEM

---

## Original Task
$TASK_CONTENT

---

## Leader's Plan
$LEADER_PLAN

---

Produce the Gherkin behavior specification now. Output ONLY the Gherkin document."

    claude --print \
        --allowedTools "Read,Glob,Grep" \
        -p "$GHERKIN_INPUT" \
        > "$RUN_DIR/02_gherkin.md" 2>&1

    # Mirror to a stable path the user can edit/keep across runs
    cp "$RUN_DIR/02_gherkin.md" "$SCRIPT_DIR/gherkin_current.md"

    echo -e "${GREEN}Gherkin spec saved to: $RUN_DIR/02_gherkin.md${NC}"
    echo -e "${GREEN}(mirrored to: $SCRIPT_DIR/gherkin_current.md)${NC}"
}

while true; do
    run_gherkin
    set +e
    approval_gate "$SCRIPT_DIR/gherkin_current.md" "Approve Gherkin Spec?"
    rc=$?
    set -e
    [ $rc -eq 0 ] && break
done

# Sync any edits back into the run dir
cp "$SCRIPT_DIR/gherkin_current.md" "$RUN_DIR/02_gherkin.md"
GHERKIN_SPEC=$(cat "$RUN_DIR/02_gherkin.md")

# ─────────────────────────────────────────────
# Phase 3a: Developer — Change Preview (no writes)
# ─────────────────────────────────────────────
run_dev_preview() {
    header "Phase 3/5: DEVELOPER — Change Preview (no files modified yet)"

    local DEV_SYSTEM
    DEV_SYSTEM=$(cat "$DEVELOPER_PROMPT")

    local DEV_PREVIEW_INPUT="$DEV_SYSTEM

---

## Leader's Plan
$LEADER_PLAN

---

## Approved Gherkin Spec (source of truth)
\`\`\`gherkin
$GHERKIN_SPEC
\`\`\`

---

## Original Task
$TASK_CONTENT

---

MODE: PREVIEW

Produce the change preview. Do NOT modify any files yet. Read whatever you need to make the preview concrete."

    claude --print \
        --allowedTools "Read,Glob,Grep,Bash(git diff:*),Bash(php artisan route:list:*)" \
        -p "$DEV_PREVIEW_INPUT" \
        > "$RUN_DIR/03_dev_preview.md" 2>&1

    cp "$RUN_DIR/03_dev_preview.md" "$SCRIPT_DIR/changes_preview.md"
    echo -e "${GREEN}Preview saved to: $RUN_DIR/03_dev_preview.md${NC}"
    echo -e "${GREEN}(mirrored to: $SCRIPT_DIR/changes_preview.md — edit to constrain what gets applied)${NC}"
}

while true; do
    run_dev_preview
    set +e
    approval_gate "$SCRIPT_DIR/changes_preview.md" "Approve Change Preview?"
    rc=$?
    set -e
    [ $rc -eq 0 ] && break
done

cp "$SCRIPT_DIR/changes_preview.md" "$RUN_DIR/03_dev_preview.md"
DEV_PREVIEW=$(cat "$RUN_DIR/03_dev_preview.md")

# ─────────────────────────────────────────────
# Phase 3b: Developer — Apply
# ─────────────────────────────────────────────
header "Phase 3/5: DEVELOPER — Applying Approved Changes"

# Snapshot the file list that was already dirty before APPLY,
# so we can show ONLY the files the Developer touched in this phase.
PRE_APPLY_DIRTY="$RUN_DIR/.pre_apply_dirty"
(cd "$PROJECT_DIR" && {
    git diff --name-only HEAD
    git ls-files --others --exclude-standard
} | sort -u) > "$PRE_APPLY_DIRTY"

DEVELOPER_SYSTEM=$(cat "$DEVELOPER_PROMPT")

DEV_APPLY_INPUT="$DEVELOPER_SYSTEM

---

## Leader's Plan
$LEADER_PLAN

---

## Approved Gherkin Spec (source of truth)
\`\`\`gherkin
$GHERKIN_SPEC
\`\`\`

---

## Approved Change Preview (implement EXACTLY this — no more, no less)
$DEV_PREVIEW

---

## Original Task
$TASK_CONTENT

---

MODE: APPLY

Implement the approved changes. Only change what the preview lists."

claude --print \
    --allowedTools "Read,Edit,Write,Glob,Grep,Bash(git diff:*),Bash(php artisan route:list:*)" \
    -p "$DEV_APPLY_INPUT" \
    > "$RUN_DIR/04_developer_changes.md" 2>&1

echo -e "${GREEN}Developer output saved to: $RUN_DIR/04_developer_changes.md${NC}"

# ─────────────────────────────────────────────
# Phase 3c: Step-by-step change review
# ─────────────────────────────────────────────
header "Phase 3/5: STEP-BY-STEP REVIEW — Inspect each change"

POST_APPLY_DIRTY="$RUN_DIR/.post_apply_dirty"
(cd "$PROJECT_DIR" && {
    git diff --name-only HEAD
    git ls-files --others --exclude-standard
} | sort -u) > "$POST_APPLY_DIRTY"

# Files newly touched by the Developer (not dirty before APPLY)
CHANGED_FILES=$(comm -23 "$POST_APPLY_DIRTY" "$PRE_APPLY_DIRTY" || true)

if [ -z "$CHANGED_FILES" ]; then
    echo -e "${YELLOW}No new file changes detected from this APPLY phase.${NC}"
else
    # Pager: prefer delta, then bat, then less -R
    if command -v delta &>/dev/null; then
        PAGER_CMD="delta"
    elif command -v bat &>/dev/null; then
        PAGER_CMD="bat --paging=always --language=diff"
    else
        PAGER_CMD="less -R"
    fi

    # Build numbered list (portable for bash 3.2 / macOS)
    FILES_ARR=()
    while IFS= read -r line; do
        [ -n "$line" ] && FILES_ARR+=("$line")
    done <<< "$CHANGED_FILES"
    TOTAL=${#FILES_ARR[@]}
    echo -e "${CYAN}${TOTAL} file(s) changed by Developer.${NC}"
    echo ""

    i=0
    for f in "${FILES_ARR[@]}"; do
        i=$((i+1))
        echo ""
        echo -e "${CYAN}── [${i}/${TOTAL}] ${f} ─────────────────────────────${NC}"
        # Show stat line
        if (cd "$PROJECT_DIR" && git ls-files --error-unmatch "$f" &>/dev/null); then
            (cd "$PROJECT_DIR" && git diff --stat HEAD -- "$f")
        else
            echo -e "${GREEN}(new untracked file)${NC}"
            wc -l "$PROJECT_DIR/$f" 2>/dev/null || true
        fi

        while true; do
            echo ""
            echo -e "[${GREEN}v${NC}]iew diff   [${GREEN}k${NC}]eep   [${YELLOW}e${NC}]dit   [${RED}r${NC}]evert   [${YELLOW}s${NC}]kip   [${RED}q${NC}]uit"
            read -r -p "> " choice
            case "$choice" in
                v|V)
                    if (cd "$PROJECT_DIR" && git ls-files --error-unmatch "$f" &>/dev/null); then
                        (cd "$PROJECT_DIR" && git diff HEAD -- "$f") | eval "$PAGER_CMD"
                    else
                        eval "$PAGER_CMD" < "$PROJECT_DIR/$f"
                    fi
                    ;;
                k|K|s|S)
                    echo -e "${GREEN}Kept.${NC}"
                    break
                    ;;
                e|E)
                    edit_and_wait "$PROJECT_DIR/$f"
                    ;;
                r|R)
                    if (cd "$PROJECT_DIR" && git ls-files --error-unmatch "$f" &>/dev/null); then
                        (cd "$PROJECT_DIR" && git checkout HEAD -- "$f")
                        echo -e "${RED}Reverted to HEAD.${NC}"
                    else
                        rm -f "$PROJECT_DIR/$f"
                        echo -e "${RED}New file deleted.${NC}"
                    fi
                    break
                    ;;
                q|Q)
                    echo "Aborted by user during step-by-step review."
                    exit 1
                    ;;
                *) echo "Unknown choice." ;;
            esac
        done
    done
fi

# ─────────────────────────────────────────────
# Phase 4: Reviewer
# ─────────────────────────────────────────────
header "Phase 4/5: REVIEWER — Reviewing Changes"

REVIEWER_SYSTEM=$(cat "$REVIEWER_PROMPT")
CURRENT_DIFF=$(cd "$PROJECT_DIR" && git diff HEAD)

REVIEWER_INPUT="$REVIEWER_SYSTEM

---

## Leader's Plan
$LEADER_PLAN

---

## Approved Gherkin Spec
\`\`\`gherkin
$GHERKIN_SPEC
\`\`\`

---

## Approved Change Preview
$DEV_PREVIEW

---

## Original Task
$TASK_CONTENT

---

## Current Diff (all uncommitted changes)
\`\`\`diff
$CURRENT_DIFF
\`\`\`

---

Review the diff against the Leader's plan AND the Gherkin spec. Flag any scenario that isn't covered by the diff."

claude --print \
    --allowedTools "Read,Glob,Grep,Bash(git diff:*),Bash(git log:*)" \
    -p "$REVIEWER_INPUT" \
    > "$RUN_DIR/05_reviewer_report.md" 2>&1

echo -e "${GREEN}Reviewer report saved to: $RUN_DIR/05_reviewer_report.md${NC}"

# ─────────────────────────────────────────────
# Phase 5: QA
# ─────────────────────────────────────────────
header "Phase 5/5: QA — Testing & Validation"

QA_SYSTEM=$(cat "$QA_PROMPT")
REVIEWER_REPORT=$(cat "$RUN_DIR/05_reviewer_report.md")

QA_INPUT="$QA_SYSTEM

---

## Leader's Plan
$LEADER_PLAN

---

## Approved Gherkin Spec (every scenario must be validated)
\`\`\`gherkin
$GHERKIN_SPEC
\`\`\`

---

## Reviewer's Report
$REVIEWER_REPORT

---

## Original Task
$TASK_CONTENT

---

## Current Diff (all uncommitted changes)
\`\`\`diff
$CURRENT_DIFF
\`\`\`

---

Validate the changes against the Gherkin scenarios: write tests, trace execution paths, check edge cases."

MCP_CONFIG="$PROJECT_DIR/.mcp.json"

claude --print \
    --mcp-config "$MCP_CONFIG" \
    --allowedTools "Read,Write,Glob,Grep,Bash(php artisan test:*),Bash(./vendor/bin/phpunit:*),Bash(./vendor/bin/pest:*),Bash(git diff:*),Bash(composer:*),mcp__postman__*" \
    -p "$QA_INPUT" \
    > "$RUN_DIR/06_qa_report.md" 2>&1

echo -e "${GREEN}QA report saved to: $RUN_DIR/06_qa_report.md${NC}"

# ─────────────────────────────────────────────
# Summary
# ─────────────────────────────────────────────
header "Pipeline Complete"

echo -e "Outputs in: ${BLUE}$RUN_DIR/${NC}"
echo ""
echo -e "  ${CYAN}01_leader_plan.md${NC}        — Architecture & plan"
echo -e "  ${CYAN}02_gherkin.md${NC}            — Approved behavior spec"
echo -e "  ${CYAN}03_dev_preview.md${NC}        — Approved change preview"
echo -e "  ${CYAN}04_developer_changes.md${NC}  — Implementation log"
echo -e "  ${CYAN}05_reviewer_report.md${NC}    — Code review"
echo -e "  ${CYAN}06_qa_report.md${NC}          — QA testing & validation"
echo ""
echo -e "${YELLOW}Tip: Review 06_qa_report.md for test results and issues.${NC}"
