#!/bin/bash
# Harness for the ui-tester plugin's skill files. After a compaction Claude Code
# re-attaches an invoked skill but keeps only its first 5,000 tokens
# (code.claude.com/docs/en/skills.md, "Skill content lifecycle"), and a Tester
# compacts several times a day, so become-tester's SKILL.md has to fit whole.
# A tokenizer isn't available here; 16,000 bytes of this prose stays under the
# limit with room to spare.
# Usage: bash ui-tester/tests/skill-budget.sh [repo-root]   (defaults to this checkout)
set -u

WT="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
SKILL_DIR="$WT/ui-tester/skills/become-tester"
SKILL="$SKILL_DIR/SKILL.md"
LIMIT=16000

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
