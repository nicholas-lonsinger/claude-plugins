#!/bin/bash
# Harness for the ui-tester plugin's skill files.
#
# The rule: become-tester's SKILL.md fits whole in what Claude Code re-attaches
# after a compaction. Text the Tester needs once, or only for reference, goes in
# a supporting file beside SKILL.md, which SKILL.md names and says when to read;
# what the Tester needs at any moment stays in SKILL.md. LIMIT below is the number.
#
# The limit, as last checked on 2026-12-11: Claude Code's docs say that after a
# compaction it re-attaches an invoked skill but keeps only its first 5,000
# tokens (code.claude.com/docs/en/skills.md, "Skill content lifecycle"). A Tester
# compacts several times a day, and past the limit the end of the file drops
# with no sign.
#
# LIMIT is the largest size the evidence supports under that figure. On Claude
# Code 2.1.34x an 18,445-byte SKILL.md came back whole, 18,372 characters, after
# each of ten compactions; nothing larger has been observed to survive. 5,000
# tokens is 20,000 bytes only where the text runs 4 characters per token.
#
# Re-check: a change to become-tester's SKILL.md includes reading the documented
# figure again. If it has moved, the same change updates the figure and date
# above and LIMIT.
# Usage: bash ui-tester/tests/skill-budget.sh [repo-root]   (defaults to this checkout)
set -u

WT="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
SKILL_DIR="$WT/ui-tester/skills/become-tester"
SKILL="$SKILL_DIR/SKILL.md"
LIMIT=18000

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ok: $1"; }
fail() { FAIL=$((FAIL+1)); echo "FAIL: $1"; }

size=$(wc -c < "$SKILL" | tr -d ' ')
if [ "$size" -le "$LIMIT" ]; then
  ok "become-tester SKILL.md is $size bytes, within $LIMIT"
else
  fail "become-tester SKILL.md is $size bytes, over $LIMIT: move run-once or reference text to a supporting file"
fi

# Every file SKILL.md names under the skill's directory or the plugin root ships there.
check_refs() { # check_refs <variable name> <directory it resolves to>
  local var="$1" dir="$2" ref file found=0
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    found=1
    file="${ref#*/}"
    if [ -f "$dir/$file" ]; then ok "$file exists"; else fail "$file is named in SKILL.md but missing"; fi
  done < <(grep -o "[$]{$var}/[A-Za-z0-9._/-]*" "$SKILL" | sort -u)
  [ "$found" -eq 1 ]
}
check_refs CLAUDE_SKILL_DIR "$SKILL_DIR" || fail "SKILL.md names no supporting file"
check_refs CLAUDE_PLUGIN_ROOT "$WT/ui-tester" || true

echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
