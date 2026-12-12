#!/bin/bash
# Harness for the ui-tester plugin's skill files: every file become-tester's
# SKILL.md names ships where it says. Whether SKILL.md survives a compaction
# whole is checked by local-checks/skill-survives-compaction.sh, which needs a
# logged-in Claude Code and so runs before a push, not here.
# Usage: bash ui-tester/tests/skill-files.sh [repo-root]   (defaults to this checkout)
set -u

WT="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
SKILL_DIR="$WT/ui-tester/skills/become-tester"
SKILL="$SKILL_DIR/SKILL.md"

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ok: $1"; }
fail() { FAIL=$((FAIL+1)); echo "FAIL: $1"; }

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
