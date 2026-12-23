#!/bin/bash
# Run by the become-tester skill from inside the Tester's worktree, at setup
# step 2 and before each run.
# Usage: worktree-lock.sh "<Tester name>"
#
# 1. Locks this worktree. Detached at a commit already on main with nothing
#    uncommitted, it looks finished to anything that prunes worktrees, and only
#    a lock says otherwise. The reason takes the form Claude Code gives the
#    worktrees it locks, "claude session <name> (pid <pid> start <time>)", so
#    a prune script that checks whether the owner is alive can lift the lock
#    once the session is gone. A lock in that form whose owner has exited (the
#    session was restarted) is renewed for this process; any other lock is
#    left as it is.
# 2. Removes each other worktree of this repository that an earlier session
#    of the same name locked, once that session's process is gone and the
#    tree has nothing uncommitted: git never expires a lock, so these would
#    otherwise stay forever, build and all.
#
# The owner is the nearest ancestor process named claude; TESTER_OWNER_PID
# names it instead (for tests). A process is the same one only if its start
# time matches too, so a reused pid doesn't keep a dead session's lock alive.
set -u

name="${1:-}"
[ -n "$name" ] || { echo "usage: $0 <Tester name>" >&2; exit 2; }

# Prints a running process's start time with its spaces squeezed (ps pads it),
# or nothing when no such process runs.
start_of() {
  ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'
}

owner_pid() {
  if [ -n "${TESTER_OWNER_PID:-}" ]; then
    printf '%s\n' "$TESTER_OWNER_PID"
    return 0
  fi
  local pid="$PPID" comm
  while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
    comm="$(ps -o comm= -p "$pid" 2>/dev/null)"
    if [ "${comm##*/}" = claude ]; then
      printf '%s\n' "$pid"
      return 0
    fi
    pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')"
  done
  return 1
}

# A lock reason in Claude Code's form; sets r_name, r_pid and r_start.
lock_re='^claude session (.+) \(pid ([0-9]+) start (.+)\)$'
parse_reason() {
  [[ "$1" =~ $lock_re ]] || return 1
  r_name="${BASH_REMATCH[1]}"
  r_pid="${BASH_REMATCH[2]}"
  r_start="${BASH_REMATCH[3]}"
}

# True when the reason is ours in form and name and its owner has exited.
dead_owner() {
  parse_reason "$1" && [ "$r_name" = "$name" ] && [ "$(start_of "$r_pid")" != "$r_start" ]
}

real() { (cd "$1" 2>/dev/null && pwd -P) || printf '%s\n' "$1"; }

top="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "Not in a git checkout; nothing locked." >&2
  exit 1
}
here="$(real "$top")"

reason="claude session $name"
if pid="$(owner_pid)" && start="$(start_of "$pid")" && [ -n "$start" ]; then
  reason="$reason (pid $pid start $start)"
else
  echo "Couldn't find this session's claude process: locking without a pid, so nothing can tell when this session is gone and the lock must be lifted by hand (git worktree unlock)."
fi

# Each record of the porcelain list: its path, then its lock reason if locked.
first=1 status=0
handle() { # handle <path> <locked: 0|1> <reason>
  local path="$1" locked="$2" why="$3" rpath
  if [ "$first" -eq 1 ]; then
    first=0
    if [ "$(real "$path")" = "$here" ]; then
      echo "This is the main checkout, which git can't lock: enter a worktree first." >&2
      status=1
    fi
    return 0
  fi
  rpath="$(real "$path")"
  if [ "$rpath" = "$here" ]; then
    if [ "$locked" -eq 0 ]; then
      git worktree lock --reason "$reason" "$path" && echo "Locked $path: $reason" || status=1
    elif [ "$why" = "$reason" ]; then
      echo "Already locked by this session: $path"
    elif dead_owner "$why"; then
      if git worktree unlock "$path" && git worktree lock --reason "$reason" "$path"; then
        echo "Renewed the lock on $path for this session: $reason"
      else
        status=1
      fi
    else
      echo "Left the lock already on $path: ${why:-no reason given}"
    fi
    return 0
  fi
  [ "$locked" -eq 1 ] && dead_owner "$why" || return 0
  if [ -d "$path" ] && [ -n "$(git -C "$path" status --porcelain 2>&1)" ]; then
    echo "Kept $path, locked by an earlier $name: it has uncommitted changes."
    return 0
  fi
  git worktree unlock "$path" || return 0
  if git worktree remove "$path"; then
    echo "Removed $path, left locked by an earlier $name."
  else
    git worktree lock --reason "$why" "$path"
    echo "Kept $path, locked by an earlier $name: git wouldn't remove it."
  fi
}

list="$(git worktree list --porcelain)" || exit 1
path="" locked=0 why=""
while IFS= read -r line; do
  case "$line" in
    "worktree "*) path="${line#worktree }" locked=0 why="" ;;
    locked) locked=1 ;;
    "locked "*) locked=1 why="${line#locked }" ;;
    "")
      [ -n "$path" ] && handle "$path" "$locked" "$why"
      path=""
      [ "$status" -eq 0 ] || break
      ;;
  esac
done <<EOF
$list

EOF
exit "$status"
