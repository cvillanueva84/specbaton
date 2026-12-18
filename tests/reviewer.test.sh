#!/usr/bin/env bash
# Tests specbaton-reviewer's wrapper (reviewer_readonly.sh) and its stream parser with fake CLIs that print each
# adapter's real output format, in a throwaway workspace: no network, no model calls.
# Usage: bash tests/reviewer.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$HERE/plugins/specbaton-reviewer/scripts"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
check() { # check <name> <expected exit> <actual exit> [<grep pattern in output file or stderr>] [<file>]
  local name="$1" want="$2" got="$3" pat="${4:-}" file="${5:-}"
  if [ "$want" != "$got" ]; then echo "FAIL $name: exit $got, expected $want"; sed 's/^/    /' "$T/err" | head -8; fail=$((fail + 1)); return; fi
  if [ -n "$pat" ] && ! grep -q -- "$pat" "${file:-$T/err}"; then echo "FAIL $name: no \"$pat\" in ${file:-stderr}"; sed 's/^/    /' "${file:-$T/err}" | head -8; fail=$((fail + 1)); return; fi
  echo "ok   $name"; pass=$((pass + 1))
}
ok() { echo "ok   $1"; pass=$((pass + 1)); }
no() { echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /' | head -8; fail=$((fail + 1)); }

# The workspace: a private root repo whose .gitignore is an allowlist, with a team repo inside.
W="$T/ws"; mkdir -p "$W/.claude" "$W/api" "$W/.obsidian" "$W/graphify-out"
cd "$W" || exit 1
git init -q && printf '/*\n!/.gitignore\n!/NOW.md\n!/.claude/\n' > .gitignore && echo now > NOW.md
cat > .claude/specbaton.json <<'EOF'
{"version": 1, "memory_dir": ".", "reviewer": {"cli": "agy", "exclude": [".obsidian"],
 "custom": {"command": ["fakecustom", "--ask", "{prompt}"], "model_args": ["-m", "{model}"], "output": "json", "text_field": "answer.text", "id_field": "thread"}}}
EOF
git add -A && git -c user.email=t@t -c user.name=t commit -qm init
git -C api init -q -b main && echo a > api/a.js && git -C api add . && git -C api -c user.email=t@t -c user.name=t commit -qm init

# Fake CLIs. Each records its arguments in $T/args-<name>, and FAKE picks the case.
B="$T/bin"; mkdir -p "$B"
cat > "$B/agy" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = "--help" ] && { echo "  --disable-slash-commands"; exit 0; }
printf '%s\n' "$@" > "$ARGS_DIR/args-agy"
case "${FAKE:-ok}" in
ok) cat <<'J'
{"event":"init","conversation_id":"c-1","init":{"model":"m","permission_mode":"request-review"}}
{"event":"step_update","step_update":{"conversation_id":"c-1","state":"ACTIVE","step_type":"agent_response","text_delta":"Reading"}}
{"event":"step_update","step_update":{"conversation_id":"c-1","state":"ACTIVE","step_type":"tool","tool_name":"read_file","tool_info":{"parameters":{"Path":"/x/NOW.md"}}}}
{"event":"step_update","step_update":{"conversation_id":"c-1","state":"DONE","step_type":"tool","tool_name":"read_file"}}
{"event":"step_update","step_update":{"conversation_id":"c-1","state":"DONE","step_type":"agent_response","text_delta":"# Plan\ndone\n"}}
{"event":"result","result":{"conversation_id":"c-1","status":"SUCCESS","response":"# Plan\ndone\n","duration_seconds":3.2,"usage":{"total_tokens":10}}}
J
;;
denied) echo 'no output produced — a tool required the "command" permission' >&2
  echo '{"event":"result","result":{"conversation_id":"c-2","status":"SUCCESS","response":"","denied_actions":[{"action":"command","display_name":"RunCommand"}]}}' ;;
write-repo) echo x >> api/a.js; echo '{"event":"result","result":{"conversation_id":"c-3","status":"SUCCESS","response":"changed"}}' ;;
write-ignored) echo x > graphify-out/hidden.md; echo '{"event":"result","result":{"conversation_id":"c-4","status":"SUCCESS","response":"ok"}}' ;;
obsidian) echo x > .obsidian/workspace.json; touch api/.DS_Store; echo '{"event":"result","result":{"conversation_id":"c-5","status":"SUCCESS","response":"ok"}}' ;;
badmodel) echo 'error: invalid model selection' >&2; echo '{"conversation_id":"","status":"ERROR","error":"invalid model"}'; exit 1 ;;
limit) echo 'Error: usage limit reached' >&2; exit 1 ;;
slow) mkdir -p "$ARGS_DIR/running"; touch "$ARGS_DIR/running/$$"; ls "$ARGS_DIR/running" | wc -l | tr -d ' ' >> "$ARGS_DIR/overlap"; sleep 1
  rm -f "$ARGS_DIR/running/$$"; echo '{"event":"result","result":{"conversation_id":"c-s","status":"SUCCESS","response":"ok"}}' ;;
hang) sleep 31 ;;
esac
EOF
cat > "$B/cursor-agent" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = "--help" ] && { [ "${FAKE:-}" = grok ] && echo "Grok Build TUI  -m, --model <MODEL>" || echo "--stream-partial-output --mode <mode>"; exit 0; }
[ "${1:-}" = "--version" ] && { echo "grok 2.0.15"; exit 0; }
printf '%s\n' "$@" > "$ARGS_DIR/args-cursor"
printf '%s\n' "${CURSOR_CONFIG_DIR:-}" > "$ARGS_DIR/cursor-config-dir"; cp "${CURSOR_CONFIG_DIR:-/nonexistent}/cli-config.json" "$ARGS_DIR/cursor-config.json" 2>/dev/null
cat <<'J'
{"type":"system","subtype":"init","model":"m","session_id":"s-1"}
{"type":"assistant","message":{"content":[{"type":"text","text":"Checking"}]}}
{"type":"tool_call","subtype":"started","tool_call":{"readToolCall":{"args":{"path":"a"}}}}
{"type":"tool_call","subtype":"completed","tool_call":{"readToolCall":{"args":{"path":"a"}}}}
{"type":"assistant","message":{"content":[{"type":"text","text":"# Review"}]}}
{"type":"assistant","message":{"content":[{"type":"text","text":" ok"}]}}
{"type":"assistant","message":{"content":[{"type":"text","text":"# Review ok"}]}}
{"type":"result","subtype":"success","is_error":false,"result":"Checking# Review ok","session_id":"s-1","duration_ms":2000}
J
EOF
cat > "$B/claude" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$ARGS_DIR/args-claude"
echo "SPECBATON_CHILD=${SPECBATON_CHILD:-}" >> "$ARGS_DIR/args-claude"
case "${FAKE:-ok}" in
ok) cat <<'J'
{"type":"system","subtype":"init","session_id":"cl-1","model":"claude-x","tools":["Glob","Grep","Read"]}
{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Looking"}},"session_id":"cl-1"}
{"type":"assistant","message":{"content":[{"type":"text","text":"Looking"},{"type":"tool_use","name":"Read","input":{"file_path":"/x/a.js"}}]},"session_id":"cl-1"}
{"type":"user","message":{"content":[{"type":"tool_result","content":"1 a","is_error":false}]},"session_id":"cl-1"}
{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"# Review\nfine"}},"session_id":"cl-1"}
{"type":"assistant","message":{"content":[{"type":"text","text":"# Review\nfine"}]},"session_id":"cl-1"}
{"type":"result","subtype":"success","is_error":false,"result":"# Review\nfine","session_id":"cl-1","num_turns":2,"total_cost_usd":0.01,"duration_ms":4000}
J
;;
badmodel) cat <<'J'
{"type":"system","subtype":"init","session_id":"cl-2","model":"no-such"}
{"type":"result","subtype":"success","is_error":true,"result":"There's an issue with the selected model (no-such).","session_id":"cl-2"}
J
exit 1 ;;
esac
EOF
cat > "$B/fakecustom" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$ARGS_DIR/args-custom"
echo 'some progress line'
echo '{"thread":"t-9","answer":{"text":"# Custom review\nall good"}}'
EOF
# Codex's exec --json: the start and error events as the real CLI printed them (2026-12), the items as Codex documents them.
cat > "$B/fakecodex" <<'EOF'
#!/usr/bin/env bash
echo '{"type":"thread.started","thread_id":"01a2677d-b92d-7e20-a1c1-a580a87dcc2e"}'
echo '{"type":"turn.started"}'
if [ "${FAKE:-ok}" = limit ]; then
  echo '{"type":"error","message":"You’ve hit your usage limit. To continue using Codex, start a free trial of Plus today (https://chatgpt.com/explore/plus), or try again at Jan 7th, 2027 9:40 PM."}'
  echo '{"type":"turn.failed","error":{"message":"You’ve hit your usage limit. To continue using Codex, start a free trial of Plus today (https://chatgpt.com/explore/plus), or try again at Jan 7th, 2027 9:40 PM."}}'
  exit 1
fi
cat <<'J'
{"type":"item.completed","item":{"id":"item_0","type":"reasoning","text":"**Reading the root**"}}
{"type":"item.started","item":{"id":"item_1","type":"command_execution","command":"/bin/zsh -lc ls","aggregated_output":"","exit_code":null,"status":"in_progress"}}
{"type":"item.completed","item":{"id":"item_1","type":"command_execution","command":"/bin/zsh -lc ls","aggregated_output":"NOW.md\n","exit_code":0,"status":"completed"}}
{"type":"item.completed","item":{"id":"item_2","type":"agent_message","text":"Checking the files first."}}
{"type":"item.completed","item":{"id":"item_3","type":"agent_message","text":"# Review\nall good"}}
{"type":"item.completed","item":{"id":"item_4","type":"reasoning","text":"a late thought"}}
{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":5}}
J
EOF
chmod +x "$B"/*
export PATH="$B:$PATH" ARGS_DIR="$T" SPECBATON_RUNS_DIR="$T/runs" CLAUDE_PROJECT_DIR="$W" HOME="$T/home"
unset CURSOR_CONFIG_DIR XDG_CONFIG_HOME; mkdir -p "$HOME"
P="$T/prompt.md"; printf 'Plan the change.\n' > "$P"
run() { OUT="$(mktemp -u "$T/out.XXXX")"; bash "$SCRIPTS/reviewer_readonly.sh" "$P" "$OUT" "${1:-}" >"$T/stdout" 2>"$T/err"; }
reset() { git -C api checkout -q -- . 2>/dev/null; rm -f graphify-out/hidden.md .obsidian/workspace.json api/.DS_Store; }

# agy
FAKE=ok SPECBATON_RESUME=c-0 run gem-high; rc=$?; check "agy: answer" 0 "$rc" "done" "$OUT"
grep -q '^--conversation$' "$T/args-agy" && grep -q '^c-0$' "$T/args-agy" && grep -q 'deny' "$T/args-agy" && grep -q '^--disable-slash-commands$' "$T/args-agy" \
  && { echo "ok   agy: resume, deny rules and flags"; pass=$((pass + 1)); } || { echo "FAIL agy: arguments"; cat "$T/args-agy"; fail=$((fail + 1)); }
grep -q '"conversation_id": "c-1"' "$OUT.meta.json" && { echo "ok   agy: meta"; pass=$((pass + 1)); } || { echo "FAIL agy: meta"; fail=$((fail + 1)); }
python3 -c 'import json,sys; w=json.load(open(sys.argv[1])).get("wall_seconds"); sys.exit(0 if isinstance(w,(int,float)) and w < 3 else 1)' "$OUT.meta.json" \
  && grep -qF '`wall_seconds` in its `.meta.json`' "$HERE/plugins/specbaton-reviewer/skills/setup/SKILL.md" \
  && ok "meta: the run's own wall-clock time (agy reports the whole conversation's)" || no "meta: wall_seconds" "$(cat "$OUT.meta.json")"
FD="$T/fixdate"; mkdir -p "$FD" "$T/l1" "$T/l2"; printf '#!/bin/sh\necho 20260101-000000\n' > "$FD/date"; chmod +x "$FD/date"
for d in l1 l2; do FAKE=ok PATH="$FD:$PATH" bash "$SCRIPTS/reviewer_readonly.sh" "$P" "$T/$d/r1.md" >/dev/null 2>&1; done
[ "$(ls "$T/runs" | grep -c '^20260101-000000-.*r1\.md\.log$')" -eq 2 ] && ok "live log: two runs with the same output name in the same second keep their own logs" \
  || no "live log: names collide" "$(ls "$T/runs" | grep 20260101)"
FAKE=denied run; rc=$?; check "agy: denied and empty -> 5" 5 "$rc" "RunCommand"
FAKE=write-repo run; rc=$?; check "agy: write in a repo -> 4" 4 "$rc" "api"; reset
FAKE=write-ignored run; rc=$?; check "agy: write in an ignored folder -> 4" 4 "$rc" "graphify-out/hidden.md"; reset
FAKE=obsidian run; rc=$?; check "agy: .obsidian and .DS_Store don't count" 0 "$rc"; reset
FAKE=badmodel run nope; rc=$?; check "agy: unknown model -> 5" 5 "$rc" "invalid model"
FAKE=limit run; rc=$?; check "agy: usage limit -> 5" 5 "$rc" "usage limit"

# cursor
SPECBATON_CLI=cursor SPECBATON_RESUME=s-0 run grok; rc=$?; check "cursor: last segment only" 0 "$rc" "# Review ok" "$OUT"
grep -q 'Checking' "$OUT" && { echo "FAIL cursor: progress note in the answer"; fail=$((fail + 1)); } || { echo "ok   cursor: no progress note"; pass=$((pass + 1)); }
grep -q '^--mode=ask$' "$T/args-cursor" && grep -q '^--resume=s-0$' "$T/args-cursor" \
  && { echo "ok   cursor: ask mode and resume"; pass=$((pass + 1)); } || { echo "FAIL cursor: arguments"; cat "$T/args-cursor"; fail=$((fail + 1)); }

# cursor's own settings folder: rules that deny writes, commands and MCP, on top of the user's settings, which stay as they are.
ccfg() { python3 -c "import json,sys; c=json.load(open('$T/cursor-config.json')); p=c['permissions']; print($1)" 2>&1; }
CD="$HOME/.specbaton-runs/.cursor"
[ "$(cat "$T/cursor-config-dir")" = "$CD" ] && [ "$(ccfg "sorted(p['deny'])")" = "['Mcp(*:*)', 'Shell(*)', 'Write(**)']" ] && [ ! -e "$HOME/.cursor/cli-config.json" ] \
  && ok "cursor: denies writes, commands and MCP, in a folder of its own" || no "cursor: its own settings" "$(cat "$T/cursor-config-dir" "$T/cursor-config.json" 2>&1)"
mkdir -p "$HOME/.cursor/chats/w1/old-chat"; echo '{}' > "$HOME/.cursor/grok-switch-opt-out.json"
printf '{"version": 1, "approvalMode": "unrestricted", "network": {"useHttp1ForAgent": true}, "permissions": {"allow": ["Shell(ls)", "Write(**)", "Read(/ref/**)"], "deny": ["Read(**/.env)", "Shell(*)"]}}\n' > "$HOME/.cursor/cli-config.json"
cp "$HOME/.cursor/cli-config.json" "$T/user-config"; SPECBATON_CLI=cursor run grok; rc=$?
[ $rc -eq 0 ] && [ "$(ccfg "sorted(p['deny'])")" = "['Mcp(*:*)', 'Read(**/.env)', 'Shell(*)', 'Write(**)']" ] && [ "$(ccfg "p['allow']")" = "['Read(/ref/**)']" ] \
  && [ "$(ccfg "c['approvalMode'], c['network']['useHttp1ForAgent']")" = "allowlist True" ] && cmp -s "$HOME/.cursor/cli-config.json" "$T/user-config" \
  && ok "cursor: keeps the user's settings and denied reads, drops what they allow, and never writes theirs" || no "cursor: the user's settings" "$(cat "$T/cursor-config.json" "$T/err")"
[ -d "$CD/chats/w1/old-chat" ] && mkdir "$CD/chats/w1/new-chat" && [ -d "$HOME/.cursor/chats/w1/new-chat" ] && [ -f "$CD/grok-switch-opt-out.json" ] \
  && ok "cursor: conversations stay in the user's folder, to resume and open them" || no "cursor: conversations" "$(ls -la "$CD")"
[ "$(python3 -c "import os; print(oct(os.stat('$CD/cli-config.json').st_mode & 0o777))")" = "0o600" ] && ok "cursor: its settings are private" || no "cursor: file mode"
echo '{broken' > "$HOME/.cursor/cli-config.json"; SPECBATON_CLI=cursor run grok; rc=$?
[ $rc -eq 0 ] && [ "$(ccfg "'Write(**)' in p['deny']")" = "True" ] && ok "cursor: broken user settings don't lose the rules" || no "cursor: broken user settings (exit $rc)" "$(cat "$T/err")"
rm -rf "$HOME/.cursor"
# A project's .cursor/cli.json replaces the lists of Cursor's settings instead of adding to them.
mkdir -p "$W/.cursor"; echo '{"permissions": {"deny": ["Read(x)"]}}' > "$W/.cursor/cli.json"; SPECBATON_CLI=cursor run grok; rc=$?
[ $rc -eq 0 ] && grep -q '\.cursor/cli.json.*Write(\*\*)' "$T/err" && ok "cursor: warns when the project's rules replace the read-only ones" || no "cursor: project rules (exit $rc)" "$(cat "$T/err")"
echo '{"permissions": {"deny": ["Write(**)", "Shell(*)", "Mcp(*:*)"]}}' > "$W/.cursor/cli.json"; SPECBATON_CLI=cursor run grok; [ -s "$T/err" ] && no "cursor: a warning for a project with the rules" "$(cat "$T/err")" || ok "cursor: no warning when the project has the rules"
rm -rf "$W/.cursor"
rm -f "$T/args-cursor"; FAKE=grok SPECBATON_CLI=cursor run grok; rc=$?; check "cursor: a cursor-agent that became Grok -> 3" 3 "$rc" "grok 2.0.15"
[ ! -e "$T/args-cursor" ] && ok "cursor: and Grok never runs" || no "cursor: Grok ran"
: > "$T/blocker"; HOME="$T/blocker" SPECBATON_CLI=cursor run grok; rc=$?; check "cursor: without its settings it doesn't run -> 2" 2 "$rc" "read-only settings"

# claude
SPECBATON_CLI=claude SPECBATON_RESUME=cl-0 run sonnet; rc=$?; check "claude: answer" 0 "$rc" "fine" "$OUT"
grep -q 'Looking' "$OUT" && { echo "FAIL claude: progress in the answer"; fail=$((fail + 1)); } || { echo "ok   claude: final message only"; pass=$((pass + 1)); }
for want in '^--tools$' '^Read,Grep,Glob$' '^--disallowedTools$' '^mcp__\*$' '^--setting-sources$' '^--resume$' '^cl-0$' '^SPECBATON_CHILD=1$'; do
  grep -q -- "$want" "$T/args-claude" || { echo "FAIL claude: missing $want"; cat "$T/args-claude"; fail=$((fail + 1)); continue 2; }
done; echo "ok   claude: read-only flags, resume and child guard"; pass=$((pass + 1))
grep -q '"total_cost_usd": 0.01' "$OUT.meta.json" && { echo "ok   claude: meta"; pass=$((pass + 1)); } || { echo "FAIL claude: meta"; cat "$OUT.meta.json"; fail=$((fail + 1)); }
SPECBATON_CLI=claude FAKE=badmodel run no-such; rc=$?; check "claude: unknown model -> 5" 5 "$rc" "selected model"

# custom
SPECBATON_CLI=custom run mx; rc=$?; check "custom: JSON answer" 0 "$rc" "all good" "$OUT"
grep -q '"conversation_id": "t-9"' "$OUT.meta.json" && grep -q '^-m$' "$T/args-custom" && grep -q '^Plan the change.$' "$T/args-custom" \
  && { echo "ok   custom: id, model args and prompt"; pass=$((pass + 1)); } || { echo "FAIL custom: meta or arguments"; cat "$T/args-custom" "$OUT.meta.json"; fail=$((fail + 1)); }
# custom with JSON Lines (Codex's exec --json): a line per event in the live log, the answer from the last matching event.
cp .claude/specbaton.json "$T/settings.bak"
python3 - "$W/.claude/specbaton.json" <<'PY'
import json, sys
p = sys.argv[1]; c = json.load(open(p))
c["reviewer"]["custom"] = {"command": ["fakecodex", "exec", "--json", "{prompt}"], "model_args": ["-m", "{model}"], "output": "jsonl",
                           "text_field": "item.text", "text_when": {"type": "item.completed", "item.type": "agent_message"}, "id_field": "thread_id"}
json.dump(c, open(p, "w"))
PY
SPECBATON_CLI=custom run; rc=$?; check "custom jsonl: runs" 0 "$rc"
[ "$(cat "$OUT" 2>/dev/null)" = "$(printf '# Review\nall good')" ] && ok "custom jsonl: the answer is the last event that matches text_when" || no "custom jsonl: answer" "$(cat "$OUT" 2>/dev/null)"
grep -q '"conversation_id": "01a2677d-b92d-7e20-a1c1-a580a87dcc2e"' "$OUT.meta.json" && grep -q '"output_tokens": 5' "$OUT.meta.json" \
  && ok "custom jsonl: the thread's id and the usage in the meta" || no "custom jsonl: meta" "$(cat "$OUT.meta.json")"
LOGF="$(sed -n 's/^Live progress: tail -f "\(.*\)"$/\1/p' "$T/stdout")"
grep -q 'command_execution · /bin/zsh -lc ls' "$LOGF" && ! grep -q '^{"type"' "$LOGF" && ok "custom jsonl: one readable line per event in the live log" || no "custom jsonl: live log" "$(cat "$LOGF")"
FAKE=limit SPECBATON_CLI=custom run; rc=$?; check "custom jsonl: usage limit -> 5" 5 "$rc" "usage limit"
cp "$T/settings.bak" .claude/specbaton.json

# The wrapper with roles.
W2="$T/ws2"; mkdir -p "$W2/.claude" && git -C "$W2" init -q
printf '{"version": 1, "memory_dir": ".", "reviewer": {"roles": {"file": {"cli": "cursor", "model": "m-file"}, "integration": {"cli": "agy", "model": "m-int", "effort": "high"}}}}\n' > "$W2/.claude/specbaton.json"
rrun() { OUT="$(mktemp -u "$T/out.XXXX")"; SPECBATON_ROOT="$W2" bash "$SCRIPTS/reviewer_readonly.sh" "$P" "$OUT" "${1:-}" >"$T/stdout" 2>"$T/err"; }
SPECBATON_ROLE=file rrun; rc=$?; [ $rc -eq 0 ] && grep -qx 'm-file' "$T/args-cursor" && ok "role file: its CLI and model" || no "role file" "$(cat "$T/err")"
SPECBATON_ROLE=integration FAKE=ok rrun; grep -qx 'm-int' "$T/args-agy" && grep -qx -- '--effort' "$T/args-agy" && grep -qx 'high' "$T/args-agy" \
  && ok "role integration: model and effort" || no "role integration" "$(cat "$T/args-agy")"
python3 -c 'import json,glob,os,sys; m=json.load(open(max(glob.glob(sys.argv[1]+"/*.meta.json"),key=os.path.getmtime))); sys.exit(0 if (m.get("cli"),m.get("model"))==("agy","m-int") else 1)' "$T" \
  && ok "meta: the CLI and the model of the run" || no "meta: cli and model"
rm -f "$T/args-claude"; SPECBATON_ROLE=integration SPECBATON_CLI=claude rrun; rc=$?
[ $rc -eq 0 ] && [ -s "$T/args-claude" ] && ! grep -q 'm-int' "$T/args-claude" && ok "role on another CLI for one run: without the role's model" || no "role on another CLI (exit $rc)" "$(cat "$T/args-claude" "$T/err")"
SPECBATON_ROLE=file rrun m-arg; grep -qx 'm-arg' "$T/args-cursor" && ok "role: the model argument wins" || no "role: model argument"
rm -f "$T/args-claude"; SPECBATON_ROLE=integration SPECBATON_CLI=claude rrun; [ -f "$T/args-claude" ] && ok "role: SPECBATON_CLI wins" || no "role: env override"
SPECBATON_ROLE=plan rrun; rc=$?; check "role off -> 2" 2 "$rc" "is off"

# run_reviews.py
J="$T/jobs.tsv"; : > "$J"; for i in 1 2 3 4; do printf 'integration\t%s\t%s\n' "$P" "$T/job$i.md" >> "$J"; done
rm -f "$T/overlap"; FAKE=slow python3 "$SCRIPTS/run_reviews.py" "$J" --parallel 2 >"$T/rout" 2>"$T/err"; rc=$?
[ $rc -eq 0 ] && [ "$(grep -c '^done integration .* exit=0 ' "$T/rout")" -eq 4 ] && [ "$(sort -n "$T/overlap" 2>/dev/null | tail -1)" = "2" ] \
  && ok "run_reviews: 4 jobs, 2 at once and never more" || no "run_reviews: cap" "$(cat "$T/rout" "$T/err" "$T/overlap" 2>&1)"
printf 'integration\t%s\t%s\n' "$P" "$T/hang.md" > "$J"
FAKE=hang python3 "$SCRIPTS/run_reviews.py" "$J" --timeout 2 >"$T/rout" 2>&1; rc=$?
[ $rc -eq 1 ] && grep -q 'exit=timeout' "$T/rout" && ! pgrep -f 'sleep 31' >/dev/null && ok "run_reviews: a timeout kills the job's group" || no "run_reviews: timeout" "$(cat "$T/rout")"
printf 'integration\t%s\t%s\n' "$P" "$T/w.md" > "$J"; FAKE=write-repo python3 "$SCRIPTS/run_reviews.py" "$J" >"$T/rout" 2>&1; rc=$?; reset
[ $rc -eq 4 ] && grep -q 'exit=4' "$T/rout" && ok "run_reviews: a write -> 4" || no "run_reviews: write" "$(cat "$T/rout")"
printf 'integration only-two-fields\n' > "$J"; python3 "$SCRIPTS/run_reviews.py" "$J" >/dev/null 2>&1; [ $? -eq 2 ] && ok "run_reviews: malformed line -> 2" || no "run_reviews: usage"

# usage errors
bash "$SCRIPTS/reviewer_readonly.sh" "$P" "$W/inside.md" >/dev/null 2>"$T/err"; check "output inside the workspace -> 2" 2 $? "outside the workspace"
SPECBATON_CLI=nope bash "$SCRIPTS/reviewer_readonly.sh" "$P" "$T/x.md" >/dev/null 2>"$T/err"; check "unknown cli -> 2" 2 $? "cursor, agy, claude or custom"
PATH="/usr/bin:/bin" SPECBATON_CLI=claude bash "$SCRIPTS/reviewer_readonly.sh" "$P" "$T/x.md" >/dev/null 2>"$T/err"; check "missing CLI -> 3" 3 $? "isn't on the PATH"

# change_diff.sh masks secrets
git -C api checkout -qb feat && printf 'STRIPE_SECRET_KEY=sk_live_abcdefghijk123\n"password": "supersecret123"\nghp_abcdefghijklmnopqrstuvwxyz1234\nconst k = process.env.API_TOKEN;\n' > api/s.env \
  && git -C api add . && git -C api -c user.email=t@t -c user.name=t commit -qm s
bash "$SCRIPTS/change_diff.sh" main api > "$T/diff" 2>"$T/err"
if grep -q 'sk_live_\|supersecret\|ghp_' "$T/diff"; then echo "FAIL change_diff: a secret survived"; grep 'sk_live_\|supersecret\|ghp_' "$T/diff"; fail=$((fail + 1))
elif grep -q 'process.env.API_TOKEN' "$T/diff" && grep -q '<redacted>' "$T/diff"; then echo "ok   change_diff: secrets masked, code kept"; pass=$((pass + 1))
else echo "FAIL change_diff: unexpected output"; head -20 "$T/diff"; fail=$((fail + 1)); fi
# change_diff.sh --exclude: paths relative to the root, out of the commits, the edits and the new files alike.
mkdir -p api/openspec/changes/c api/src && echo spec > api/openspec/changes/c/design.md && echo code > api/src/x.js && echo now > api/NOW.md \
  && git -C api add . && git -C api -c user.email=t@t -c user.name=t commit -qm docs
echo edit >> api/src/x.js; echo edit >> api/openspec/changes/c/design.md; echo r > api/openspec/changes/c/review.md; echo r > api/openspec/changes/c/review-ABC-1.md
bash "$SCRIPTS/change_diff.sh" --exclude 'api/openspec/changes/c/review*.md' main api > "$T/diff-full" 2>"$T/err"
bash "$SCRIPTS/change_diff.sh" --exclude 'api/openspec/changes/c/review*.md' --exclude api/openspec/ --exclude "$W/api/NOW.md" --exclude other/x main api > "$T/diff-team" 2>"$T/err"
files() { grep '^diff --git a/' "$1" | sed 's|^diff --git a/||; s| b/.*||' | LC_ALL=C sort -u | tr '\n' ' '; }
[ "$(files "$T/diff-full")" = "NOW.md openspec/changes/c/design.md s.env src/x.js " ] && ok "change_diff: --exclude leaves the reviews out" || no "change_diff: full diff" "$(files "$T/diff-full")"
[ "$(files "$T/diff-team")" = "s.env src/x.js " ] && ok "change_diff: --exclude leaves the author's reasoning out of the team's diff" || no "change_diff: team diff" "$(files "$T/diff-team")"
bash "$SCRIPTS/change_diff.sh" --exclude >/dev/null 2>&1; [ $? -eq 2 ] && ok "change_diff: --exclude without a path -> 2" || no "change_diff: --exclude usage"
git -C api checkout -q -- . && rm -f api/openspec/changes/c/review*.md

# The workspace is untouched by the wrapper itself.
[ -z "$(git status --porcelain)" ] && { echo "ok   the root has no stray files"; pass=$((pass + 1)); } || { echo "FAIL stray files:"; git status --porcelain; fail=$((fail + 1)); }

# The reviewer pass: settings default, prompts and templates.
R="$HERE/plugins/specbaton-reviewer"
v="$(python3 "$SCRIPTS/reviewer_config.py" "$W" --key pass_model)"
[ "$v" = "sonnet" ] && { echo "ok   pass_model defaults to sonnet"; pass=$((pass + 1)); } || { echo "FAIL pass_model default: $v"; fail=$((fail + 1)); }
mkdir -p "$T/pe/.claude"; v="$(python3 "$SCRIPTS/reviewer_config.py" "$W" --key pass_effort)"
for e in null '""' '"high"'; do printf '{"reviewer": {"pass_effort": %s}}\n' "$e" > "$T/pe/.claude/specbaton.json"; v="$v/$(python3 "$SCRIPTS/reviewer_config.py" "$T/pe" --key pass_effort)"; done
[ "$v" = "medium/medium//high" ] && ok "pass_effort: medium by default, empty for the model's own" || no "pass_effort" "$v"
v="$(python3 "$SCRIPTS/reviewer_config.py" "$W" --key implement_enabled)"
[ "$v" = "false" ] && { echo "ok   implement_enabled false by default"; pass=$((pass + 1)); } || { echo "FAIL implement_enabled default: $v"; fail=$((fail + 1)); }
mkdir -p "$T/impl-rev/.claude"; printf '{"version": 1, "implement": {"enabled": true}}\n' > "$T/impl-rev/.claude/specbaton.json"
v="$(python3 "$SCRIPTS/reviewer_config.py" "$T/impl-rev" --key implement_enabled)"
[ "$v" = "true" ] && { echo "ok   implement_enabled true when on"; pass=$((pass + 1)); } || { echo "FAIL implement_enabled on: $v"; fail=$((fail + 1)); }

# Roles: legacy fallback, new settings, defaults and paths.
cfgv() { python3 "$SCRIPTS/reviewer_config.py" "$1" "${@:2}"; }
[ "$(cfgv "$W" --role integration | sed -n 's/^cli=//p')" = "agy" ] && [ "$(cfgv "$W" --role file | sed -n 's/^cli=//p')" = "off" ] \
  && [ "$(cfgv "$W" --role plan | sed -n 's/^cli=//p')" = "agy" ] && ok "roles: old settings fall back (file off)" || no "roles: legacy fallback" "$(cfgv "$W" --role file 2>&1)"
RS="$T/roles"; mkdir -p "$RS/.claude"
cat > "$RS/.claude/specbaton.json" <<'EOF'
{"version": 1, "memory_dir": "mem", "openspec": false, "reviewer": {"bins": {"cursor": "/opt/cursor-agent"}, "large_pr": {"files": 5},
 "plan_path": "docs/plans/{change}.md", "tested": ["agy:m-int"],
 "roles": {"file": {"cli": "cursor", "model": "m-file"}, "integration": {"cli": "agy", "model": "m-int", "effort": "high"},
           "compliance": {"cli": "claude", "model": "opus"}}}}
EOF
r="$(cfgv "$RS" --role integration 2>&1)"
grep -qx 'model=m-int' <<<"$r" && grep -qx 'effort=high' <<<"$r" && ok "roles: a role's model and effort" || no "roles: integration" "$r"
grep -qx 'bin=/opt/cursor-agent' <<<"$(cfgv "$RS" --role file 2>&1)" && ok "roles: bins by CLI" || no "roles: bins" "$(cfgv "$RS" --role file 2>&1)"
grep -qx 'cli=off' <<<"$(cfgv "$RS" --role plan 2>&1)" && ok "roles: a missing role is off" || no "roles: missing role"
r="$(cfgv "$RS" --role integration --cli cursor 2>&1)"; grep -qx 'cli=cursor' <<<"$r" && grep -qx 'bin=/opt/cursor-agent' <<<"$r" && grep -qx 'model=' <<<"$r" && ok "roles: another CLI takes its own bin, not the role's model" || no "roles: --cli" "$r"
cfgv "$RS" --role nope >/dev/null 2>&1; [ $? -eq 2 ] && ok "roles: unknown role -> 2" || no "roles: unknown role"
[ "$(cfgv "$W" --key large_pr_files)/$(cfgv "$W" --key large_pr_kb)/$(cfgv "$W" --key group_kb)/$(cfgv "$W" --key parallel)" = "10/80/30/4" ] \
  && ok "defaults: 10 files, 80 KB, 30 KB groups, 4 at once" || no "defaults"
[ "$(cfgv "$RS" --key large_pr_files)/$(cfgv "$RS" --key large_pr_kb)" = "5/80" ] && ok "large_pr: a partial map keeps the other default" || no "large_pr partial"
[ "$(cfgv "$W" --key change_dir_abs)" = "$W/openspec/changes/{change}" ] && [ "$(cfgv "$W" --key plan_path_abs)" = "$W/openspec/changes/{change}/plan.md" ] \
  && ok "change_dir: OpenSpec's folder by default" || no "change_dir with OpenSpec" "$(cfgv "$W" --key change_dir_abs)"
[ "$(cfgv "$RS" --key change_dir_abs)" = "$RS/mem/changes/{change}" ] && [ "$(cfgv "$RS" --key plan_path_abs)" = "$RS/docs/plans/{change}.md" ] \
  && ok "change_dir: the memory layer without OpenSpec, plan_path set" || no "change_dir without OpenSpec" "$(cfgv "$RS" --key change_dir_abs)"
[ "$(cfgv "$W" --key roles_set)/$(cfgv "$RS" --key roles_set)" = "false/true" ] && [ "$(cfgv "$RS" --key tested)" = "agy:m-int" ] \
  && ok "roles_set and tested" || no "roles_set or tested"
AO="$T/alloff"; mkdir -p "$AO/.claude"; printf '{"reviewer": {"roles": {"integration": {"cli": "off"}}, "pass_model": "off"}}\n' > "$AO/.claude/specbaton.json"
[ "$(for r in plan file integration compliance; do cfgv "$AO" --role $r | sed -n 's/^cli=//p'; done | sort -u)" = "off" ] && ok "roles: every role off" || no "roles: all off"

# --check: a 0.2.x setup, a complete one, and missing parts.
CK="$T/chk"; mkdir -p "$CK/.claude/skills/acme-review"
printf '{"version": 1, "reviewer": {"cli": "agy", "review_model": "m", "skill": "acme-review"}}\n' > "$CK/.claude/specbaton.json"
printf -- '---\nname: acme-review\n---\n| # | Pass | Ask | Default severity |\n' > "$CK/.claude/skills/acme-review/SKILL.md"
printf '# Rules\n\n## Reviewer agent (specbaton-reviewer)\n\n- Each change can have plan.md.\n' > "$CK/CLAUDE.md"
out="$(cfgv "$CK" --check 2>&1)"; bad=""
for want in 'ask	roles' 'ask	large_pr' 'ask	group_kb' 'ask	parallel' 'ask	change_dir' 'ask	plan_path' 'ok	skill' 'ask	skill_scope' 'ask	rules'; do
  grep -q "^$want" <<<"$out" || bad="$bad [$want]"
done
[ -z "$bad" ] && grep -qx 'summary	0 missing, 8 to ask' <<<"$out" && ok "check: a 0.2.x setup asks only about what's new" || no "check 0.2.x:$bad" "$out"
printf '{"version": 1, "reviewer": {"skill": "acme-review", "roles": {}, "large_pr": {}, "group_kb": 30, "parallel": 4, "change_dir": "", "plan_path": ""}}\n' > "$CK/.claude/specbaton.json"
printf -- '---\nname: acme-review\n---\n| # | Pass | Scope | Ask | Default severity |\n' > "$CK/.claude/skills/acme-review/SKILL.md"
printf '<!-- specbaton:reviewer -->\n## Reviewer agent (specbaton-reviewer)\n\n- When a change comes from a ticket, an RFC or a PRD, write it into the documents: the reviewers read only local documents.\n' > "$CK/CLAUDE.md"
grep -qx 'summary	0 missing, 0 to ask' <<<"$(cfgv "$CK" --check 2>&1)" && ok "check: a complete setup is all ok" || no "check complete" "$(cfgv "$CK" --check 2>&1)"
sed -i.bak '2d' "$CK/CLAUDE.md"; grep -q '^ok	rules' <<<"$(cfgv "$CK" --check 2>&1)" && ok "check: the block is found by its marker alone" || no "check: marker"
printf '# Reglas\n\n## Agente revisor\n\n- `plan.md` sale de `/specbaton-reviewer:plan` y `review.md` de `/specbaton-reviewer:code`.\n- Si el cambio viene de un ticket, un RFC o un PRD, va en los documentos.\n\n## Otra\n' > "$CK/CLAUDE.md"
grep -q '^ok	rules' <<<"$(cfgv "$CK" --check 2>&1)" && ok "check: a translated block is found by its commands" || no "check: translated block" "$(cfgv "$CK" --check 2>&1)"
printf '# Reglas\n\n## Agente revisor\n\n- `/specbaton-reviewer:plan` y `/specbaton-reviewer:code`.\n' > "$CK/CLAUDE.md"
grep -q '^ask	rules' <<<"$(cfgv "$CK" --check 2>&1)" && ok "check: a translated block without the documents line is to ask" || no "check: translated, incomplete"
printf '# Rules\n\n## Delegated\n\n- After `/specbaton-reviewer:plan`, offer it.\n' > "$CK/CLAUDE.md"
grep -q '^missing	rules' <<<"$(cfgv "$CK" --check 2>&1)" && ok "check: a section that only names a command isn't the block" || no "check: another section taken for the block"
rm -rf "$CK/.claude/skills/acme-review"; : > "$CK/CLAUDE.md"
out="$(cfgv "$CK" --check 2>&1)"; grep -q '^missing	skill' <<<"$out" && grep -q '^missing	rules' <<<"$out" && ! grep -q 'skill_scope' <<<"$out" \
  && ok "check: a missing skill and a missing block" || no "check missing" "$out"
NR="$T/norev"; mkdir -p "$NR/.claude"; printf '{"version": 1}\n' > "$NR/.claude/specbaton.json"
grep -q '^missing	reviewer' <<<"$(cfgv "$NR" --check 2>&1)" && ok "check: no reviewer section" || no "check: no reviewer section"
[ "$(cfgv "$NR" --key reviewer_set)/$(cfgv "$W" --key reviewer_set)" = "false/true" ] && ok "reviewer_set: false without a reviewer section" || no "reviewer_set"
missing=""
for pair in "review-file.md:code" "review-integration.md:code" "review-compliance.md:code" "review-followup.md:code" "reviewer-pass.md:code" "plan.md:plan" "plan-followup.md:plan"; do
  prompt="${pair%%:*}"; skill="${pair##*:}"
  for ph in $(grep -o '{{[A-Z_]*}}' "$R/prompts/$prompt" | sort -u); do
    grep -qF -- "$ph" "$R/skills/$skill/SKILL.md" || missing="$missing $prompt:$ph"
  done
done
[ -z "$missing" ] && { echo "ok   every prompt placeholder is filled by its skill"; pass=$((pass + 1)); } || { echo "FAIL placeholders no skill fills:$missing"; fail=$((fail + 1)); }
# Prompts: exact placeholders and the rules each role depends on.
for pair in "review-file.md:{{DIFF}} {{FILES}} {{GROUP}} {{LANGUAGE}} {{REVIEW_SKILL}} {{ROOT}}" \
  "review-integration.md:{{CHANGE}} {{DIFF}} {{LANGUAGE}} {{PASSES}} {{PR_TEXT}} {{REVIEW_SKILL}} {{ROOT}} {{SCOPE}}" \
  "review-compliance.md:{{CHANGE}} {{DIFF}} {{DOCUMENTS}} {{LANGUAGE}} {{MEMORY_CONTEXT}} {{MEM_DIR}} {{PR_TEXT}} {{REVIEW_SKILL}} {{ROOT}} {{SCOPE}}" \
  "reviewer-pass.md:{{BASE}} {{BRANCH}} {{DIFF_PATH}} {{LANGUAGE}} {{OUTPUT_PATH}} {{PASS_SCOPE}} {{PR_TEXT_PATH}} {{PR}} {{REPO}} {{ROOT}} {{SCRATCH}} {{SKILL_DIR}} {{TICKET}}"; do
  f="${pair%%:*}"; want="${pair#*:}"; got="$(grep -o '{{[A-Z_]*}}' "$R/prompts/$f" 2>/dev/null | LC_ALL=C sort -u | tr '\n' ' ')"
  [ "$got" = "$want " ] && ok "prompt $f: placeholders" || no "prompt $f: placeholders" "$got"
done
[ ! -f "$R/prompts/review.md" ] && ok "review.md became review-compliance.md" || no "prompts/review.md still exists"
bad=""; for f in review-file.md review-integration.md review-compliance.md reviewer-pass.md; do grep -q '^- \*\*Checked:\*\*' "$R/prompts/$f" 2>/dev/null || bad="$bad $f"; done
[ -z "$bad" ] && ok "prompts: the shared finding format" || no "prompts without the shared finding format:$bad"
bad=""; for f in review-file.md review-integration.md reviewer-pass.md; do grep -q "Don't read \`openspec/\`" "$R/prompts/$f" 2>/dev/null || bad="$bad $f"; done
[ -z "$bad" ] && ok "prompts: file and integration don't read the author's reasoning" || no "prompts that don't forbid the author's reasoning:$bad"
bad=""; for f in review-file.md review-integration.md review-compliance.md plan.md; do
  grep -q "don't run commands that change anything" "$R/prompts/$f" || bad="$bad $f"; grep -q "don't run commands," "$R/prompts/$f" && bad="$bad $f(bare)"
done; [ -z "$bad" ] && ok "CLI prompts: reading commands allowed, changing ones not (Codex reads through the shell)" || no "CLI prompts forbid every command:$bad"
grep -q 'read-only shell commands' "$R/skills/setup/SKILL.md" && grep -qF '"--ignore-user-config"' "$R/skills/setup/SKILL.md" \
  && ok "setup: the read test lets a shell-reading CLI read, and the Codex example is the checked one" || no "setup: Codex"
grep -q 'python3 -B' "$R/prompts/reviewer-pass.md" && grep -q 'nothing inside the workspace' "$R/prompts/reviewer-pass.md" && ok "reviewer pass: no caches in the workspace" || no "reviewer pass: caches"
grep -q 'TICKET_PATH\|RFC_PATH' "$R/prompts/reviewer-pass.md" && no "reviewer pass still reads the ticket" || ok "reviewer pass: no ticket or RFC"
grep -q '^### Spec coverage' "$R/prompts/review-compliance.md" 2>/dev/null && ok "compliance keeps spec coverage" || no "compliance: spec coverage"
grep -q 'F, I, C, TF' "$R/prompts/review-followup.md" && ok "followup: every origin" || no "followup: origins"
# The code skill orchestrates the roles.
CS="$R/skills/code/SKILL.md"
grep -m1 '^allowed-tools:' "$CS" | grep -qF 'scripts/review_groups.py" *)' && grep -m1 '^allowed-tools:' "$CS" | grep -qF 'scripts/run_reviews.py" *)' \
  && ok "code skill: the new scripts are in allowed-tools" || no "code skill: allowed-tools"
bad=""; for want in '<role>_cli' 'change_dir_abs' 'review_groups.py' 'run_reviews.py' 'production' 'TF' 'TI' 'the worst' 'validator' 'roles_set'; do
  grep -qF -- "$want" "$CS" || bad="$bad [$want]"
done; [ -z "$bad" ] && ok "code skill: roles, groups, runner, verdict and validator" || no "code skill: no mention of$bad"
grep -A12 'run plan' "$CS" | grep -q '⏸ CONFIRM' && ok "code skill: big pull requests confirm the run plan" || no "code skill: run plan confirmation"
grep -q '`integration_cli` and `compliance_cli` are both `off`' "$CS" && grep -q "isn't set up" "$CS" && ok "code skill: every role off means not set up" || no "code skill: all roles off"
grep -q 'reviewer_set' "$CS" && grep -q 'No role runs' "$CS" && ok "code skill: no reviewer section, or no role to run, stops" || no "code skill: not-set-up checks"
grep -qF 'When `F` doesn'"'"'t run' "$CS" && grep -qF 'When `TF` doesn'"'"'t run' "$CS" && ok "code skill: file passes move to integration and TI independently" || no "code skill: decoupled file passes"
grep '{{DOCUMENTS}}' "$CS" | grep -q 'outside the root' && ok "code skill: documents outside the root go inline" || no "code skill: documents outside the root"
grep -q 'exit=timeout' "$CS" && ok "code skill: a timeout is checked for writes" || no "code skill: timeout"
sed -n '/^## B\./,/^## C\./p' "$CS" | grep -q 'generated_by' && sed -n '/^## B\./,/^## C\./p' "$CS" | grep -q 'SPECBATON_CLI' \
  && sed -n '/^## B\./,/^## C\./p' "$CS" | grep -qF 'between the frontmatter and `## Reviewer pass (Claude)`' \
  && ok "code skill: an old review validates on its own CLI and model" || no "code skill: old review validation"
PS="$R/skills/plan/SKILL.md"
grep -q 'SPECBATON_ROLE=plan' "$PS" && grep -q -- '--role plan' "$PS" && grep -q 'plan_path_abs' "$PS" && ok "plan skill: the plan role and plan_path" || no "plan skill"
SS="$R/skills/setup/SKILL.md"
bad=""; for want in '--check' '<!-- specbaton:reviewer -->' 'the reviewers read only local documents' '"roles"' '"tested"' '"large_pr"' 'pass_model' 'lessons.md'; do
  grep -qF -- "$want" "$SS" || bad="$bad [$want]"
done; [ -z "$bad" ] && ok "setup skill: roles, check, marker and new settings" || no "setup skill: no mention of$bad"
grep -F '**Cursor:**' "$SS" | grep -q 'Grok Build' && ok "setup: a cursor-agent that became Grok isn't offered as cursor" || no "setup: Grok"
grep -q "vendor's own CLI" "$SS" && grep -q 'GPT through Codex' "$SS" && ok "setup: each model family through its vendor's CLI" || no "setup: model family to CLI"
grep -q 'unless the user asked to change something' "$SS" && ok "setup: an up-to-date setup can still change a role" || no "setup: changing a role"
grep -B2 -A8 'already has a `reviewer` section' "$SS" | grep -q 'ask.*missing\|missing.*ask' && ok "setup: an existing setup asks only about ask and missing" || no "setup: upgrade path"
# Found by the check by hand (2026-12).
sed -n '/^## 6\./,/^## 7\./p' "$SS" | grep -q 'run_in_background' && sed -n '/^## 6\./,/^## 7\./p' "$SS" | grep -qF 'not the `timeout` command' \
  && ok "setup: the real test's limit is the Bash tool's, not the timeout command (macOS has none)" || no "setup: real test limit"
grep -F 'skill_scope' "$SS" | grep -qF 'Run every pass' && grep -F 'skill_scope' "$SS" | grep -qF 'In `file` scope, also check' \
  && ok "setup: the Scope migration also scopes the passes line and the Baseline" || no "setup: scope lines in the migration"
sed -n '/^## 7\./,$p' "$SS" | grep -i 'switching a role' | grep -qF '/specbaton-reviewer:setup' && ok "setup: switching a role goes through the setup" || no "setup: switching a role"
sed -n '/^9\. \*\*Triage/,/^10\./p' "$CS" | grep -qF 'origin `Claude`' && grep -qF '`Claude`' "$R/skills/code/references/learn.md" \
  && grep -q 'Claude (what only my triage found)' "$R/prompts/review-followup.md" \
  && ok "code skill: what only the triage found has origin Claude, and learning counts it as missed" || no "code skill: Claude origin"
sed -n '/^## Between rounds/,/^## B\./p' "$CS" | grep -q 'state of the commit' && sed -n '/^## Between rounds/,/^## B\./p' "$CS" | grep -q '⏸ CONFIRM' \
  && ok "code skill: Responses never carry the commit's state, and the fixes' commit is confirmed" || no "code skill: Responses and commit"
sed -n '/^5\. \*\*Closing/,/^6\./p' "$CS" | grep -q "User's decision" && sed -n '/^5\. \*\*Closing/,/^6\./p' "$CS" | grep -q 'no more validation' \
  && ok "code skill: after needs-decision, the decisions are recorded and the review can close" || no "code skill: after needs-decision"
sed -n '/^8\. \*\*Summary/,$p' "$PS" | grep -qF '`custom`' && sed -n '/^8\. \*\*Summary/,$p' "$PS" | grep -q "isn't read-only" \
  && ok "plan skill: how to open a custom CLI's conversation" || no "plan skill: custom conversation"
grep -qF -- '--exclude "<DIR>/review*.md"' "$CS" && grep -qF '`{{DIFF}}` (the full diff)' "$CS" && grep -qF '`{{DIFF}}` (the team'"'"'s diff)' "$CS" \
  && sed -n '/^## B\./,/^## C\./p' "$CS" | grep -q "the team's diff when it's integration" \
  && ok "code skill: compliance gets the full diff, the other roles the team's diff without the author's reasoning" || no "code skill: two diffs"
grep -qF '"codex", "exec", "--json"' "$SS" && grep -qF '"output": "jsonl"' "$SS" && grep -qF '"item.type": "agent_message"' "$SS" \
  && ok "setup: the Codex example streams its events to the live log (jsonl)" || no "setup: Codex jsonl example"
# The session reads the review in parts (0.4.0): its context is what a review costs.
[ "$(wc -c <"$CS")" -le 25600 ] && ok "code skill: under 25 KB, since every turn reads it again" || no "code skill: $(wc -c <"$CS") bytes, over 25600"
grep -q 'references/learn.md' "$CS" && grep -q 'pr_human_comments.sh' "$R/skills/code/references/learn.md" && ok "code skill: learning lives in its own file, read when it runs" || no "code skill: learn.md"
sed -n '/^10\. /,/^## /p' "$CS" | grep -q 'before anything else' && ok "code skill: the clean session is offered before any fix or draft" || no "code skill: the offer after the triage"
sed -n '/^\*\*Exit codes/,/^## /p' "$CS" | grep -q 'usage limit' && sed -n '/^\*\*Exit codes/,/^## /p' "$CS" | grep -q 'SPECBATON_CLI' && ok "code skill: a role out of quota can run on another CLI" || no "code skill: usage limit"
sed -n '/^## B\./,/^## C\./p' "$CS" | grep -q 'validator_run' && ok "code skill: validation runs where round 1 ran" || no "code skill: validator_run"
grep -q 'in one call' <<<"$(sed -n '/^## What you read/,/^## /p' "$CS")" && ok "code skill: reads go together" || no "code skill: batched reads"
grep -q 'reads it from the log' "$SS" && ok "setup: the permission test needs an attempt in the log" || no "setup: permission attempt"
grep -m1 '^allowed-tools:' "$CS" | grep -qF 'scripts/review_md.py" *)' && ok "code skill: review_md.py is in allowed-tools" || no "code skill: review_md.py in allowed-tools"
sed -n '/^8\. \*\*`review.md`/,/^9\./p' "$CS" | grep -q 'assemble' && sed -n '/^8\. \*\*`review.md`/,/^9\./p' "$CS" | grep -q 'unparsed' \
  && sed -n '/^9\. \*\*Triage/,/^10\./p' "$CS" | grep -q 'show <' && sed -n '/^9\. \*\*Triage/,/^10\./p' "$CS" | grep -qF '`check <review.md>`' \
  && ok "code skill: assemble, index, one finding per cause, and check" || no "code skill: reading the review in parts"
B="$(sed -n '/^## B\./,/^## C\./p' "$CS")"
grep -qF 'review_md.py` `triage`' <<<"$B" && grep -qF 'review_md.py` `replace <review.md>' <<<"$B" && ok "code skill: validation reads the triage and replaces one section" || no "code skill: validation in parts"
BP="$(sed -n '/^## Between phases/,/^## /p' "$CS")"
grep -q '/specbaton:handoff' <<<"$BP" && grep -q '/clear' <<<"$BP" && grep -q "don't offer it again" <<<"$BP" && [ "$(grep -c '"Between phases"' "$CS")" -ge 3 ] \
  && ok "code skill: each phase's end offers a clean session" || no "code skill: between phases"
sed -n '/^7\. \*\*Launch/,/^8\./p' "$CS" | grep -qF 'effort: "<pass_effort>"' && ok "code skill: the subagents' effort is explicit" || no "code skill: pass_effort"
grep -qF '"pass_effort": "medium"' "$SS" && ok "setup: writes pass_effort" || no "setup: pass_effort"
sed -n '/^## Output/,$p' "$R/prompts/reviewer-pass.md" | grep -q 'OUTPUT_PATH' && sed -n '/^## Output/,$p' "$R/prompts/reviewer-pass.md" | grep -q 'two lines' \
  && ok "reviewer pass: writes its review to a file and answers in two lines" || no "reviewer pass: output file"
grep -qF 'write `review.md` in it too' "$CS" && ok "code skill: the whole review.md is in the user's language, like the roles' outputs" || no "code skill: review.md language"
bad=""; for f in review-file.md review-integration.md reviewer-pass.md; do grep -q 'git ls-files' "$R/prompts/$f" || bad="$bad $f"; done
[ -z "$bad" ] && ok "prompts: the author's reasoning stays out of searches and listings too" || no "prompts: searches and listings:$bad"
S="$R/templates/review-skill/SKILL.md"
if [ "$(wc -c <"$S")" -lt 12288 ] && ! grep -q 'lessons' "$S"; then echo "ok   review skill template: under 12 KB, no reference to the lessons"; pass=$((pass + 1)); else echo "FAIL review skill template size or reference"; fail=$((fail + 1)); fi
got="$(grep -E '^\| [0-9]+ \|' "$S" | awk -F'|' '{gsub(/ /,"",$2); gsub(/ /,"",$4); print $2":"$4}' | tr '\n' ' ')"
[ "$got" = "1:integration 2:file 3:file 4:integration 5:integration 6:integration 7:integration 8:integration 9:file 10:file 11:file 12:file 13:compliance " ] \
  && ok "review skill template: every pass has its scope" || no "template scopes" "$got"
L="$R/templates/review-skill/references/lessons.md"
[ "$(grep -c ' · seed · {{DATE}}$' "$L")" -eq 7 ] && { echo "ok   lessons template: seven seeds"; pass=$((pass + 1)); } || { echo "FAIL lessons seeds"; fail=$((fail + 1)); }

# review_groups.py
G="$T/groups"; python3 "$SCRIPTS/review_groups.py" "$HERE/tests/fixtures/review-groups.diff" "$G" --files 5 --group-kb 2 >"$T/gout" 2>"$T/err"; rc=$?
[ $rc -eq 0 ] && grep -q '^large=true ' "$T/gout" && ok "groups: runs and reports" || no "groups: run" "$(cat "$T/err" "$T/gout")"
q() { python3 -c "import json,sys; m=json.load(open('$G/manifest.json')); print($1)" 2>&1; }
[ "$(q "sorted((f['file'],f['reason']) for f in m['filtered'])")" = "[('README.md', 'docs'), ('__snapshots__/x.snap', 'snapshot'), ('assets/logo.png', 'binary'), ('config/app.yaml', 'config'), ('package-lock.json', 'lockfile'), ('src/gen.ts', 'generated'), ('src/gone.ts', 'deleted'), ('src/new_name.ts', 'rename'), ('src/ws.ts', 'whitespace')]" ] \
  && ok "groups: each filter with its reason" || no "groups: filters" "$(q "m['filtered']")"
python3 "$SCRIPTS/review_groups.py" "$HERE/tests/fixtures/review-groups.diff" "$T/gu" --files 5 --group-kb 0.01 >/dev/null 2>&1
u() { python3 -c "import json,sys; m=json.load(open('$T/gu/manifest.json')); print($1)" 2>&1; }
[ "$(u "[g['files'] for g in m['groups'] if 'src/pay.ts' in g['files'] and g['repo']=='api'][0]")" = "['src/pay.test.ts', 'src/pay.ts']" ] \
  && ok "groups: a source goes with its test" || no "groups: pairing" "$(u "m['groups']")"
[ "$(q "[g['files'] for g in m['groups'] if 'src/big.ts' in g['files']][0]")" = "['src/big.ts']" ] && ok "groups: a file over the budget alone" || no "groups: budget"
[ "$(u "[g['production'] for g in m['groups'] if g['files']==['tests/test_util.py']]")" = "[False]" ] && ok "groups: tests alone aren't production" || no "groups: production flag"
[ "$(q "sorted(g['repo'] for g in m['groups'] if 'src/pay.ts' in g['files'])")" = "['api', 'web']" ] && ok "groups: never across repos" || no "groups: repos"
[ "$(q "[g['files'] for g in m['groups'] if g['repo']=='.']")" = "[['cli.py']]" ] && ok "groups: repo . without ./" || no "groups: single repo"
q "[f for g in m['groups'] for f in g['files']]" | grep -q "lib/fresh.ts" && q "[f for g in m['groups'] for f in g['files']]" | grep -q "lib/my file.ts" \
  && ok "groups: untracked and quoted paths" || no "groups: untracked or quoted"
q "[g['repo'] for g in m['groups']]" | grep -q lib && no "groups: a repo without a diff got a group" || ok "groups: blocks without a diff are skipped"
head -1 "$G/g01.diff" 2>/dev/null | grep -q '^### Repo: ' && grep -q '^```diff$' "$G/g01.diff" && ok "groups: a group's diff keeps the repo header" || no "groups: diff file"
python3 "$SCRIPTS/review_groups.py" "$HERE/tests/fixtures/review-groups.diff" "$T/g2" --files 100 --kb 1000 2>/dev/null | grep -q '^large=false ' && ok "groups: under both thresholds" || no "groups: small"
python3 "$SCRIPTS/review_groups.py" "$HERE/tests/fixtures/review-groups.diff" "$T/g3" --files 100 --kb 0.5 2>/dev/null | grep -q '^large=true ' && ok "groups: big by KB" || no "groups: KB threshold"
python3 - "$T/many.diff" <<'PY'
import sys
def f(p, n): return f"diff --git a/{p} b/{p}\nindex 1..2 100644\n--- a/{p}\n+++ b/{p}\n@@ -0,0 +1,{n} @@\n" + "".join(f"+const v{i} = {i}; // some text to fill the line\n" for i in range(n))
small = "".join(f(f"src/m{i // 2}/f{i}.ts", 55) for i in range(14))
tiny = "".join(f(f"lib/t{i:02d}/x{i}.ts", 2) for i in range(24))
open(sys.argv[1], "w").write("### Repo: api · branch: f · base: main\n\n```diff\n" + small + "```\n\n### Repo: web · branch: f · base: main\n\n```diff\n" + tiny + "```\n")
PY
python3 "$SCRIPTS/review_groups.py" "$T/many.diff" "$T/g5" >"$T/gout" 2>&1
got="$(python3 -c "import json; m=json.load(open('$T/g5/manifest.json')); print([(g['repo'], len(g['files'])) for g in m['groups']], max(g['kb'] for g in m['groups']) <= 30)" 2>&1)"
[ "$got" = "[('api', 10), ('api', 4), ('web', 10), ('web', 10), ('web', 4)] True" ] && ok "groups: small files of several folders go together, up to 30 KB and 10 files" || no "groups: across folders" "$got $(cat "$T/gout")"
python3 "$SCRIPTS/review_groups.py" /nonexistent "$T/g4" >/dev/null 2>&1; [ $? -eq 2 ] && ok "groups: unreadable diff -> 2" || no "groups: usage"
q "[f['file'] for f in m['filtered']]" | grep -q 'logic.py\|order.ts' && no "groups: a real change was filtered as whitespace" "$(q "m['filtered']")" || ok "groups: re-indented Python and swapped lines aren't whitespace"
[ "$(u "[g['files'] for g in m['groups'] if 'svc/pay.service.ts' in g['files']][0]")" = "['svc/__tests__/pay.service.spec.ts', 'svc/pay.service.ts']" ] \
  && ok "groups: a dotted source pairs with its spec" || no "groups: dotted source" "$(q "m['groups']")"

# review_md.py: review.md is built once from the roles' outputs, then read in parts.
X="$HERE/tests/fixtures/review-md"; M="$T/rmd"; mkdir -p "$M"; cp "$X"/* "$M/"; RV="$M/change/review.md"
rmd() { python3 "$SCRIPTS/review_md.py" "$@" >"$T/mout" 2>"$T/err"; }
line() { grep -nF -- "$1" "${2:-$RV}" | head -1 | cut -d: -f1; }
printf '{"conversation_id": "conv-9"}\n' > "$M/C.md.meta.json"
rmd assemble "$RV" --front "$M/front.yml" --title "# Review: ABC-1 — receipts" --section "TI=$M/TI.md" --section "F:g01=$M/F-g01.md" \
  --section "I=$M/I.md" --section "C=$M/C.md" --skip "TF:g01=off in the settings"; rc=$?
[ $rc -eq 0 ] && [ "$(line '# Review: ABC-1')" -lt "$(line '## Compliance review')" ] && [ "$(line '## Compliance review')" -lt "$(line '## Integration review')" ] \
  && [ "$(line '## Integration review')" -lt "$(line '## File review: g01')" ] && [ "$(line '## File review: g01')" -lt "$(line '## Reviewer pass (Claude): integration')" ] \
  && [ "$(line '## Reviewer pass (Claude): integration')" -lt "$(line '## Reviewer pass (Claude): files g01')" ] && grep -q 'off in the settings' "$RV" \
  && ok "review_md: assemble puts the roles in order, a skipped one included" || no "review_md: assemble (exit $rc)" "$(cat "$T/err" "$T/mout")"
grep -qx 'verdict: fail' "$RV" && grep -qx 'reviewer_chat: conv-9' "$RV" && ok "review_md: the worst verdict and the validator's conversation" || no "review_md: frontmatter" "$(head -16 "$RV" 2>&1)"
grep -q 'Here is my review' "$RV" && [ "$(grep -c '^## Integration review' "$RV")" -le 2 ] && ok "review_md: text before a role's heading is kept" || no "review_md: preamble"
rmd index "$RV"; rc=$?; bad=""
for want in '5 findings: 2 High, 1 Medium, 1 Low, 1 Hardening' '^I  *pass ' '^TF:g01  *did not run' '^ws/api/src/pay.ts$' '^  38  *High  *F:g01#1 .*unverified, trigger unconfirmed.*charges twice' \
  '^  40  *Medium  *C#1 .*read ' '^  41  *High  *TI#1 .*run ' '^  3  *Low  *C#2 ' 'Hardening  *F:g01#2 '; do grep -q -- "$want" "$T/mout" || bad="$bad [$want]"; done
[ $rc -eq 0 ] && [ -z "$bad" ] && ! grep -q 'inside a code block' "$T/mout" && ok "review_md: the index has every finding, by file and line" || no "review_md: index (exit $rc):$bad" "$(cat "$T/err" "$T/mout")"
[ "$(wc -c < "$T/mout")" -lt "$(($(wc -c < "$RV") / 2))" ] && ok "review_md: the index is under half of the review" || no "review_md: index size" "$(wc -c "$T/mout" "$RV")"
[ "$(grep -c '^[^ ]*pay\.ts$' "$T/mout")" -eq 1 ] && ok "review_md: one file under the several paths the roles write" || no "review_md: path variants" "$(cat "$T/mout")"
printf '## Integration review\n\n**Verdict:** fail\n\n#### Low: A\n- **Where:** `web/src/x.ts:1`\n\n#### Low: B\n- **Where:** `api/src/x.ts:2`\n\n#### Low: C\n- **Where:** `x.ts:3`\n' > "$M/amb.md"
rmd assemble "$M/amb-review.md" --front "$M/front.yml" --title "# x" --section "I=$M/amb.md"
[ "$(grep -c '^[^ ]*x\.ts$' "$T/mout")" -eq 3 ] && ok "review_md: a name that fits two files stays apart" || no "review_md: ambiguous path" "$(cat "$T/mout")"
rmd show "$RV" F:g01#1 C#2; rc=$?
[ $rc -eq 0 ] && grep -q 'an idempotency key' "$T/mout" && grep -q 'inside a code block' "$T/mout" && grep -q 'unclear name' "$T/mout" && ! grep -q "What's good\|A guard the type" "$T/mout" \
  && ok "review_md: show prints whole findings, and only those" || no "review_md: show (exit $rc)" "$(cat "$T/mout")"
rmd show "$RV" TI; grep -q '^### Dismissed candidates' "$T/mout" && ok "review_md: show prints a whole section" || no "review_md: show section" "$(cat "$T/mout")"
rmd show "$RV" C#9 C#1; [ $? -eq 2 ] && grep -q 'C#9' "$T/err" && grep -q 'nothing proves the fee' "$T/mout" && ok "review_md: an unknown id -> 2, the others still print" || no "review_md: show unknown id"
printf '{"conversation_id": "conv-late", "cli": "claude", "model": "opus"}\n' > "$M/late.md.meta.json"; cp "$M/C.md" "$M/late.md"
rmd assemble "$M/l.md" --front "$M/front.yml" --title "# x" --section "F:g01=$M/F-g01.md" --skip "C=usage limit"; rmd replace "$M/l.md" C "$M/late.md"; rc=$?
[ $rc -eq 0 ] && grep -qx 'verdict: fail' "$M/l.md" && grep -qx 'reviewer_chat: conv-late' "$M/l.md" && grep -qx 'validator_run: claude opus' "$M/l.md" && ! grep -q "didn't run" "$M/l.md" && grep -q 'F:g01#1' "$T/mout" && grep -q 'C#2' "$T/mout" \
  && ok "review_md: a role that comes late in round 1 keeps the worst verdict and brings its conversation" || no "review_md: a late role (exit $rc)" "$(head -18 "$M/l.md")"
rmd check "$RV"; [ $? -eq 2 ] && ok "review_md: check without a triage -> 2" || no "review_md: check without a triage"
cp "$RV" "$M/no-triage.md"
printf '\n## Triage (Claude)\n\n| Origin | Finding | Claude'"'"'s opinion | User'"'"'s decision | Response |\n| --- | --- | --- | --- | --- |\n| F+TI | Charges twice [F:g01#1, TI#1] | agree | | |\n| C | No test [C#1] | agree | | |\n| Claude | A race | agree | | |\n' >> "$RV"
rmd check "$RV"; rc=$?
[ $rc -eq 1 ] && grep -q 'F:g01#2' "$T/mout" && grep -q 'C#2' "$T/mout" && ! grep -q 'TI#1\|C#1' "$T/mout" && ok "review_md: check lists the findings with no triage row" || no "review_md: check (exit $rc)" "$(cat "$T/mout")"
printf '| F+C | Small ones [F:g01#2, C#2] | agree | | |\n' >> "$RV"; rmd check "$RV"; [ $? -eq 0 ] && ok "review_md: check passes when every finding has its row" || no "review_md: check complete" "$(cat "$T/mout")"
printf '| C | A typo [C#7] | agree | | |\n' > "$M/typo"; cat "$RV" "$M/typo" > "$M/typo.md"; rmd check "$M/typo.md"; [ $? -eq 1 ] && grep -q 'C#7' "$T/mout" && ok "review_md: check catches an id that doesn't exist" || no "review_md: check unknown id" "$(cat "$T/mout")"
rmd triage "$RV"; [ $? -eq 0 ] && grep -q '^validator: compliance' "$T/mout" && grep -q 'Small ones' "$T/mout" && ! grep -q '^## Compliance\|idempotency' "$T/mout" \
  && ok "review_md: triage prints the frontmatter and the triage only" || no "review_md: triage" "$(cat "$T/mout")"
rmd assemble "$RV" --front "$M/front.yml" --title "# x" --section "C=$M/C.md"; [ $? -eq 2 ] && grep -q 'Small ones' "$RV" && ok "review_md: assemble never overwrites a triage without --force" || no "review_md: assemble overwrote a triage"
cp "$RV" "$M/before.md"; rmd replace "$RV" C "$M/C-round2.md" --set round=2 --set "heads=api@def5678"; rc=$?; bad=""
grep -qx 'round: 2' "$RV" && grep -qx 'heads: api@def5678' "$RV" && grep -qx 'verdict: pass_with_risks' "$RV" && grep -qx 'reviewer_chat: conv-9' "$RV" || bad="frontmatter"
[ "$(sed -n '/^## File review: g01/,$p' "$RV")" = "$(sed -n '/^## File review: g01/,$p' "$M/before.md")" ] || bad="$bad other-sections"
grep -q 'The new test sleeps' "$RV" && [ "$(grep -c '^## Compliance review' "$RV")" -eq 1 ] && ! grep -q 'nothing proves the fee' "$RV" || bad="$bad section"
[ $rc -eq 0 ] && [ -z "$bad" ] && ok "review_md: replace swaps one section and sets the frontmatter" || no "review_md: replace (exit $rc): $bad" "$(cat "$T/err"; head -16 "$RV")"
rmd index "$RV" --open; rc=$?; bad=""
for want in 'C#3 .*sleeps two seconds' "C#4 .*rounding" 'F+TI .*not resolved.*Charges twice' 'TI .*insist.*Something else'; do grep -q -- "$want" "$T/mout" || bad="$bad [$want]"; done
[ $rc -eq 0 ] && [ -z "$bad" ] && ! grep -q 'C#1\|C#2\|F:g01#\|A guard\|A race' "$T/mout" && ok "review_md: --open keeps what isn't closed, an unknown status included" || no "review_md: --open (exit $rc):$bad" "$(cat "$T/mout")"
sed '/^### Other reviewers/,$d' "$M/C-round2.md" > "$M/no-table.md"; cp "$M/before.md" "$M/nt.md"; rmd replace "$M/nt.md" C "$M/no-table.md" --set round=2
[ $? -eq 3 ] && grep -q "unparsed.*C" "$T/mout" && ok "review_md: a validation without the other reviewers' table is flagged" || no "review_md: validation without the table" "$(cat "$T/mout")"
printf '## File review: g01\n\n**Files:** pass/x.ts · **Verdict:** fail\n\n### High-level summary\nText.\n\n### Findings\n\n#### **High** — Uno\n- **Where:** `pass/x.ts:4`\n' > "$M/tr.md"
rmd assemble "$M/tr-review.md" --front "$M/front.yml" --title "# x" --section "F:g01=$M/tr.md"; rc=$?
[ $rc -eq 0 ] && grep -q '^F:g01  *fail  *1 finding: 1 High' "$T/mout" && ok "review_md: a path isn't a verdict, nor a subtitle a finding" || no "review_md: false matches (exit $rc)" "$(cat "$T/mout")"
printf '\n## Triage (Claude)\n\n| F | Needs C#8 and I#5 [F:g01#1] | agree | | |\n' >> "$M/tr-review.md"; rmd check "$M/tr-review.md"; [ $? -eq 0 ] && ok "review_md: check reads ids only in brackets (C#8 is a language)" || no "review_md: ids out of brackets" "$(cat "$T/mout")"
# Nothing is hidden: what it can't read is said, with exit 3.
printf '## Reviewer pass (Claude): integration\n\n**Verdict:** fail\n\n### Findings\n\n1. High, the retry pays twice.\n' > "$M/odd1.md"
printf '## Integration review\n\n**Verdict:** fail\n\n### Findings\n\n#### High: One\n- **Where:** `a.ts:1`\n\n#### Crítico: Dos\n- **Where:** `b.ts:2`\n' > "$M/odd2.md"
printf '## File review: g01\n\n### Findings\n\n#### Low: Uno\n- **Where:** `a.ts:9`\n\n```\nan unclosed block\n\n#### High: After it\n- **Where:** `a.ts:10`\n' > "$M/odd3.md"
rmd assemble "$M/odd.md" --front "$M/front.yml" --title "# x" --section "TI=$M/odd1.md" --section "I=$M/odd2.md" --section "F:g01=$M/odd3.md" --section "C=$M/C.md"; rc=$?
[ $rc -eq 3 ] && grep -q '^unparsed.*TI' "$T/mout" && grep -q '^unparsed.*I: .*Crítico' "$T/mout" && grep -q '^unparsed.*F:g01: .*verdict' "$T/mout" && grep -q 'After it' "$T/mout" && grep -q 'C#1' "$T/mout" \
  && ok "review_md: what it can't read comes as unparsed, with exit 3" || no "review_md: unparsed (exit $rc)" "$(cat "$T/err" "$T/mout")"
rmd assemble "$M/e.md" --front "$M/front.yml" --title "# x" --section "C=$M/nope.md"; [ $? -eq 2 ] && [ ! -e "$M/e.md" ] && ok "review_md: a missing output -> 2, nothing written" || no "review_md: missing output"
rmd assemble "$M/e.md" --front "$M/front.yml" --title "# x" --section "Z=$M/C.md"; [ $? -eq 2 ] && ok "review_md: an unknown tag -> 2" || no "review_md: unknown tag"
printf -- '---\ntype: review\n---\n# Review\n\n## Findings\n\n- old\n\n## Reviewer pass (Claude)\n\n- old\n\n## Triage (Claude)\n\n| A | old | | | |\n' > "$M/old.md"
rmd index "$M/old.md"; [ $? -eq 2 ] && grep -q '0.3.0' "$T/err" && rmd triage "$M/old.md" && grep -q '| A | old' "$T/mout" && ok "review_md: a review from before 0.3.0 says so, and its triage still prints" || no "review_md: old review" "$(cat "$T/err")"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
