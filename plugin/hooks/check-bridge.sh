#!/bin/sh
# At session start: if Wrist Bridge is set up on this Mac but its bridge isn't answering, say so,
# so you find out before the watch shows "Mac isn't connected". Silent when all is well, and when
# Wrist Bridge was never set up here.

conf="$HOME/.claude-watch"
[ -s "$conf/pairings.json" ] || exit 0
grep -q '"pk"' "$conf/pairings.json" 2>/dev/null || exit 0   # no watch paired yet

port="${BRIDGE_PORT:-8787}"
# The bridge answers 401 without a token: that means it is up.
code=$(curl -s -o /dev/null -m 2 -w '%{http_code}' "http://127.0.0.1:$port/status" 2>/dev/null)
if [ "$code" != "401" ]; then
  msg="Wrist Bridge isn't running on this Mac, so your watch can't reach it. Run /wrist-bridge:status to fix it."
else
  # Up, but is it connected to the relay? The log's last relay line says.
  last=$(grep '^relay:' "$conf/logs/bridge.log" 2>/dev/null | tail -n 1)
  case "$last" in
    *"connected to"*|"") exit 0 ;;
  esac
  msg="Wrist Bridge is running but not connected to its relay ($last), so your watch can't reach this Mac. Run /wrist-bridge:status to fix it."
fi

printf '{"systemMessage": "%s", "hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": "%s"}}\n' "$msg" "$msg"
