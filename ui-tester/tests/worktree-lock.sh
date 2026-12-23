#!/bin/bash
# Harness for ui-tester/scripts/worktree-lock.sh: setup locks the Tester's
# worktree in Claude Code's form, renews a lock a restarted session left, and
# removes an earlier Tester's worktree only once its session is gone and the
# tree is clean.
# Usage: bash ui-tester/tests/worktree-lock.sh [repo-root]   (defaults to this checkout)
set -u

WT="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
SCRIPT="$WT/ui-tester/scripts/worktree-lock.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ok: $1"; }
fail() { FAIL=$((FAIL+1)); echo "FAIL: $1"; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/worktree-lock.XXXXXX")" || exit 1
TMP="$(cd "$TMP" && pwd -P)"
PIDS=""
cleanup() {
  for p in $PIDS; do kill "$p" 2>/dev/null; done
  rm -rf "$TMP"
}
trap cleanup EXIT

# Pin everything git and the script read from the environment.
export HOME="$TMP/home"
mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset CLAUDE_PLUGIN_DATA TESTER_OWNER_PID GIT_DIR GIT_WORK_TREE
git() { command git -c user.name=t -c user.email=t@example.com "$@"; }

NAME="Acme Tester"

start_of() { ps -o lstart= -p "$1" | tr -s ' ' | sed 's/^ //; s/ $//'; }

# A live stand-in for a session's claude process.
live() { sleep 600 & LIVE=$!; PIDS="$PIDS $LIVE"; }
# The pid and start time of a process that has exited.
dead() {
  sleep 600 & DEAD=$!
  DEAD_START="$(start_of "$DEAD")"
  kill "$DEAD"; wait "$DEAD" 2>/dev/null
}
reason_for() { printf 'claude session %s (pid %s start %s)\n' "$1" "$2" "$3"; }

# The lock reason git records for a worktree, "-" when unlocked.
lock_of() {
  git -C "$TMP/repo" worktree list --porcelain | awk -v p="$1" '
    $1 == "worktree" { cur = substr($0, 10); next }
    cur == p && /^locked/ { found = 1; print (length($0) > 7 ? substr($0, 8) : "") }
    END { if (!found) print "-" }'
}
listed() { git -C "$TMP/repo" worktree list --porcelain | grep -qxF "worktree $1"; }

git init -q "$TMP/repo"
printf 'build/\n' > "$TMP/repo/.gitignore"
git -C "$TMP/repo" add .gitignore
git -C "$TMP/repo" commit -q -m init
add() { git -C "$TMP/repo" worktree add -q --detach "$TMP/$1"; }

run() { # run <dir> [env...]: runs the script there, output in $OUT, status in $RC
  local dir="$1"; shift
  OUT="$(cd "$dir" && env "$@" bash "$SCRIPT" "$NAME" 2>&1)"; RC=$?
}

# --- The main checkout can't be locked ---
live
run "$TMP/repo" TESTER_OWNER_PID="$LIVE"
if [ "$RC" -ne 0 ]; then ok "main checkout: exits non-zero"; else fail "main checkout: exited 0"; fi
case "$OUT" in *"main checkout"*) ok "main checkout: says so" ;; *) fail "main checkout: output was: $OUT" ;; esac

# --- A fresh worktree is locked in Claude Code's form ---
add tester
run "$TMP/tester" TESTER_OWNER_PID="$LIVE"
want="$(reason_for "$NAME" "$LIVE" "$(start_of "$LIVE")")"
if [ "$RC" -eq 0 ]; then ok "fresh worktree: exits 0"; else fail "fresh worktree: exit $RC: $OUT"; fi
if [ "$(lock_of "$TMP/tester")" = "$want" ]; then ok "fresh worktree: locked as '$want'"; else fail "fresh worktree: lock is '$(lock_of "$TMP/tester")', want '$want'"; fi

# --- Running it again changes nothing ---
run "$TMP/tester" TESTER_OWNER_PID="$LIVE"
if [ "$(lock_of "$TMP/tester")" = "$want" ]; then ok "rerun: lock unchanged"; else fail "rerun: lock is '$(lock_of "$TMP/tester")'"; fi
case "$OUT" in *"Already locked"*) ok "rerun: says already locked" ;; *) fail "rerun: output was: $OUT" ;; esac

# --- After a restart, a lock naming the exited process is renewed ---
first="$LIVE"
kill "$first"; wait "$first" 2>/dev/null
live
run "$TMP/tester" TESTER_OWNER_PID="$LIVE"
want="$(reason_for "$NAME" "$LIVE" "$(start_of "$LIVE")")"
if [ "$(lock_of "$TMP/tester")" = "$want" ]; then ok "restart: lock renewed for the new process"; else fail "restart: lock is '$(lock_of "$TMP/tester")', want '$want'"; fi
owner="$LIVE"

# --- Someone else's lock on this worktree is left alone ---
add foreign
git -C "$TMP/repo" worktree lock --reason "kept by hand" "$TMP/foreign"
run "$TMP/foreign" TESTER_OWNER_PID="$owner"
if [ "$(lock_of "$TMP/foreign")" = "kept by hand" ]; then ok "foreign lock: left as it was"; else fail "foreign lock: now '$(lock_of "$TMP/foreign")'"; fi
git -C "$TMP/repo" worktree unlock "$TMP/foreign"
git -C "$TMP/repo" worktree remove "$TMP/foreign"

# --- Earlier worktrees, cleared from the Tester's worktree ---
dead
add gone-clean
mkdir -p "$TMP/gone-clean/build" && echo bin > "$TMP/gone-clean/build/app"
git -C "$TMP/repo" worktree lock --reason "$(reason_for "$NAME" "$DEAD" "$DEAD_START")" "$TMP/gone-clean"

add gone-dirty
echo wip > "$TMP/gone-dirty/notes.txt"
git -C "$TMP/repo" worktree lock --reason "$(reason_for "$NAME" "$DEAD" "$DEAD_START")" "$TMP/gone-dirty"

add gone-missing
git -C "$TMP/repo" worktree lock --reason "$(reason_for "$NAME" "$DEAD" "$DEAD_START")" "$TMP/gone-missing"
rm -rf "$TMP/gone-missing"

add alive
live; other="$LIVE"
git -C "$TMP/repo" worktree lock --reason "$(reason_for "$NAME" "$other" "$(start_of "$other")")" "$TMP/alive"

add reused
# A live pid with another start time: the pid was reused, the owner is gone.
git -C "$TMP/repo" worktree lock --reason "$(reason_for "$NAME" "$other" "Mon Jan 1 00:00:00 2001")" "$TMP/reused"

add other-name
git -C "$TMP/repo" worktree lock --reason "$(reason_for "Other Tester" "$DEAD" "$DEAD_START")" "$TMP/other-name"

add unlocked

run "$TMP/tester" TESTER_OWNER_PID="$owner"
if [ "$RC" -eq 0 ]; then ok "cleanup: exits 0"; else fail "cleanup: exit $RC: $OUT"; fi

if listed "$TMP/gone-clean"; then fail "earlier, clean: still listed"; else ok "earlier, clean: removed"; fi
if [ -e "$TMP/gone-clean" ]; then fail "earlier, clean: folder (with its ignored build) left behind"; else ok "earlier, clean: folder gone"; fi

if listed "$TMP/gone-dirty" && [ "$(lock_of "$TMP/gone-dirty")" != "-" ] && [ -f "$TMP/gone-dirty/notes.txt" ]; then ok "earlier, uncommitted changes: kept, still locked"; else fail "earlier, uncommitted changes: not kept locked"; fi

if listed "$TMP/gone-missing"; then fail "earlier, folder already deleted: record still listed"; else ok "earlier, folder already deleted: record removed"; fi

if [ "$(lock_of "$TMP/alive")" != "-" ] && [ -d "$TMP/alive" ]; then ok "owner still running: kept"; else fail "owner still running: removed or unlocked"; fi

if listed "$TMP/reused"; then fail "pid reused by another process: kept"; else ok "pid reused by another process: removed"; fi

if [ "$(lock_of "$TMP/other-name")" != "-" ]; then ok "another session's name: kept"; else fail "another session's name: removed or unlocked"; fi

if [ -d "$TMP/unlocked" ] && listed "$TMP/unlocked"; then ok "unlocked worktree: untouched"; else fail "unlocked worktree: removed"; fi

want="$(reason_for "$NAME" "$owner" "$(start_of "$owner")")"
if [ "$(lock_of "$TMP/tester")" = "$want" ]; then ok "cleanup: the Tester's own lock stays"; else fail "cleanup: own lock is '$(lock_of "$TMP/tester")'"; fi

# --- With no override, the owner is the nearest ancestor named claude ---
mkdir -p "$TMP/bin"
cp "$(command -v bash)" "$TMP/bin/claude"
add found
# The trailing ':' keeps the stand-in from exec'ing the script in its place.
# shellcheck disable=SC2016 # expanded by the stand-in, not here
OUT="$(cd "$TMP/found" && "$TMP/bin/claude" -c 'echo "$$" > "$1/claude.pid"; bash "$2" "$3"; :' _ "$TMP" "$SCRIPT" "$NAME" 2>&1)"
cpid="$(cat "$TMP/claude.pid")"
case "$(lock_of "$TMP/found")" in
  "claude session $NAME (pid $cpid start "*")") ok "ancestor claude: its pid is the owner" ;;
  *) fail "ancestor claude: lock is '$(lock_of "$TMP/found")', want pid $cpid ($OUT)" ;;
esac

echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
