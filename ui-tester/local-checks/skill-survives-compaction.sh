#!/bin/bash
# Checks that become-tester's SKILL.md comes back whole after a compaction, by
# compacting a real session and reading what Claude Code re-attached.
#
# Claude Code re-attaches an invoked skill after a compaction but keeps only its
# start (code.claude.com/docs/en/skills.md, "Skill content lifecycle"), and a
# Tester compacts several times a day, so a SKILL.md that has outgrown the limit
# works from then on without its end. This measures the result instead of a size.
#
# It runs one headless `claude` session on the haiku model with no tools: invoke
# the skill, /compact, one more turn. That needs a logged-in Claude Code and
# costs a few cents, so CI does not run it; it lives outside tests/ for that
# reason. The transcript records it reads (`compact_boundary`, then an
# `invoked_skills` attachment) are undocumented, so finding neither is a failure,
# never a pass.
#
# Usage: bash ui-tester/local-checks/skill-survives-compaction.sh [plugin-dir]
#        (defaults to this checkout's ui-tester)
set -u

PLUGIN="$(cd "${1:-$(dirname "$0")/..}" && pwd -P)" || { echo "FAIL: no such plugin directory"; exit 1; }
SKILL_DIR="$PLUGIN/skills/become-tester"
SKILL="$SKILL_DIR/SKILL.md"
CONFIG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

for tool in claude jq; do
  command -v "$tool" >/dev/null || { echo "FAIL: $tool is not on PATH"; exit 1; }
done
[ -f "$SKILL" ] || { echo "FAIL: $SKILL is missing"; exit 1; }

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/skill-compaction.XXXXXX")" || { echo "FAIL: cannot create a scratch directory"; exit 1; }
[ -n "$SCRATCH" ] && [ -d "$SCRATCH" ] || { echo "FAIL: cannot create a scratch directory"; exit 1; }
TRANSCRIPT=""
# shellcheck disable=SC2329  # run by the EXIT trap
cleanup() {
  # The session's transcript folder is named for the scratch directory, so it holds nothing else.
  if [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ]; then
    case "$(basename "$(dirname "$TRANSCRIPT")")" in
      *"$(basename "$SCRATCH" | tr '.' '-')") rm -rf "$(dirname "$TRANSCRIPT")" ;;
      *) rm -f "$TRANSCRIPT" ;;
    esac
  fi
  rm -rf "$SCRATCH"
}
trap cleanup EXIT

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ok: $1"; }
fail() { FAIL=$((FAIL+1)); echo "FAIL: $1"; }
finish() { echo "passed: $PASS, failed: $FAIL"; [ "$FAIL" -eq 0 ]; exit; }

turn() { jq -cn --arg text "$1" '{type:"user",message:{role:"user",content:$text}}'; }

# One process: a /compact sent to a resumed session re-attaches nothing.
# TESTER_SESSION is cleared so the plugin's own hooks stay out of the session.
OUT="$SCRATCH/out.jsonl"
( cd "$SCRATCH" && { turn "/ui-tester:become-tester"; turn "/compact"; turn "Reply with the single word: ok"; } \
    | env -u TESTER_SESSION claude -p --input-format stream-json --output-format stream-json --verbose \
        --model haiku --tools "" --strict-mcp-config --plugin-dir "$PLUGIN" >"$OUT" 2>"$SCRATCH/err.txt" )
status=$?
if [ "$status" -ne 0 ]; then
  fail "claude exited $status: $(head -c 400 "$SCRATCH/err.txt")"
  finish
fi

session=$(jq -r 'select(.type == "system" and .subtype == "init") | .session_id' "$OUT" 2>/dev/null | head -n 1)
[ -n "$session" ] || { fail "the run reported no session id"; finish; }
TRANSCRIPT=$(find "$CONFIG/projects" -name "$session.jsonl" 2>/dev/null | head -n 1)
[ -n "$TRANSCRIPT" ] || { fail "no transcript for session $session under $CONFIG/projects"; finish; }

boundary=$(grep -n '"subtype":"compact_boundary"' "$TRANSCRIPT" | head -n 1 | cut -d: -f1)
if [ -n "$boundary" ]; then
  ok "the session compacted"
else
  fail "the transcript has no compact_boundary record: the session did not compact, or the record's shape changed"
  finish
fi

content=$(tail -n "+$boundary" "$TRANSCRIPT" \
  | jq -rs '[.[] | select(.type == "attachment" and .attachment.type == "invoked_skills")
             | .attachment.skills[] | select(.name == "ui-tester:become-tester") | .content] | first // empty')
if [ -n "$content" ]; then
  ok "become-tester was re-attached after the compaction (${#content} characters from a $(wc -c < "$SKILL" | tr -d ' ')-byte SKILL.md)"
else
  fail "no invoked_skills attachment carries ui-tester:become-tester after the compaction: the record's shape changed, or the skill was dropped"
  finish
fi

# An installed copy of the plugin must not be the one that answered.
case "$content" in
  "Base directory for this skill: $SKILL_DIR"*) ok "the re-attached skill is this checkout's" ;;
  *) fail "the re-attached skill is not from $SKILL_DIR: ${content:0:160}" ;;
esac

# The content has a preamble and substituted variables, so compare the end.
last=$(grep -v '^[[:space:]]*$' "$SKILL" | tail -n 1)
last="${last: -200}"
# shellcheck disable=SC2016  # a literal ${, not an expansion
case "$last" in *'${'*) fail "SKILL.md's last line holds a variable Claude Code substitutes; this check can't compare it" ;; esac
trimmed="${content%"${content##*[![:space:]]}"}"
case "$trimmed" in
  *"$last") ok "the re-attached skill ends where SKILL.md ends" ;;
  *) fail "the re-attached skill is cut short: it ends \"${trimmed: -120}\". Move once-only or reference text to a supporting file beside SKILL.md" ;;
esac

finish
