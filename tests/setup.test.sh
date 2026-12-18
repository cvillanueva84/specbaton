#!/usr/bin/env bash
# Tests check.py, which tells a second /specbaton:setup what's already in place, on throwaway projects: a 0.1 setup
# (the code graphs were never offered), a complete one, one with a deleted file, layer B's ignores, a unit without its
# graph, and features turned down.
# Usage: bash tests/setup.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
CHECK="$HERE/plugins/specbaton/scripts/check.py"
TPL="$HERE/plugins/specbaton/templates"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
has() { # has <name> <output> <line>...: every line must be in the output
  local name="$1" out="$2"; shift 2
  for l in "$@"; do
    grep -qxF "$l" <<<"$out" || { echo "FAIL $name: no \"$l\""; sed 's/^/    /' <<<"$out"; fail=$((fail + 1)); return; }
  done
  echo "ok   $name"; pass=$((pass + 1))
}
hasnt() { # hasnt <name> <output> <regex>: no line matches
  if grep -qE "$3" <<<"$2"; then echo "FAIL $1"; grep -E "$3" <<<"$2" | sed 's/^/    /'; fail=$((fail + 1)); else echo "ok   $1"; pass=$((pass + 1)); fi
}
tab=$'\t'

# A layer A project as a 0.1 setup left it: memory files, rules, .obsidian/ ignored, no "graphs" key.
layer_a() {
  local P="$T/$1"; mkdir -p "$P/.claude" "$P/decisions" "$P/templates" "$P/docs/reference" "$P/openspec"
  git -C "$P" init -q
  printf '# NOW\n' > "$P/NOW.md"; printf '# Decisions\n' > "$P/decisions/README.md"; cp "$TPL/adr.md" "$P/templates/adr.md"
  printf 'Operational reference\n' > "$P/docs/reference/README.md"
  # The 0.1 rules had no markers: the section is found through the command name.
  { printf '@NOW.md\n@decisions/README.md\n\n'; sed 1d "$TPL/rules.md"; } > "$P/CLAUDE.md"
  printf '.obsidian/\n' > "$P/.gitignore"
  printf '{"version": 1, "layer": "A", "memory_dir": ".", "rules_file": "CLAUDE.md", "status_path": "openspec/changes/{change}/status.md", "openspec": true, "farewell_patterns": []}\n' > "$P/.claude/specbaton.json"
  echo "$P"
}

# Not set up: exit 1.
mkdir -p "$T/bare"; python3 "$CHECK" "$T/bare" >/dev/null; [ $? -eq 1 ] && { echo "ok   not set up: exit 1"; pass=$((pass + 1)); } || { echo "FAIL not set up"; fail=$((fail + 1)); }

# A 0.1 setup: everything in place, the graphs, Obsidian and the cycle rules to ask, graphify-out/ not ignored yet.
P="$(layer_a old)"
out="$(python3 "$CHECK" "$P")"
has "0.1 setup: memory and rules in place" "$out" "ok${tab}memory: NOW.md" "ok${tab}rules: memory section" "ok${tab}ignore: .obsidian/${tab}$P"
has "0.1 setup: small imports are only a note" "$out" "note${tab}rules: import @NOW.md${tab}loads the whole file in every turn of every session (0.0 KB now)"
has "0.1 setup: the new features are to ask" "$out" "ask${tab}code graphs${tab}never offered (new in 0.2.0)" "ask${tab}obsidian dashboard${tab}never asked" "ask${tab}ticket cycle rules${tab}never asked" \
  "ask${tab}delegated implementation${tab}never offered (new in 0.5.0)"
has "0.1 setup: graphify-out/ isn't ignored yet" "$out" "missing${tab}ignore: graphify-out/${tab}$P" "summary${tab}1 missing, 4 to ask"
out="$(cd "$P/docs/reference" && python3 "$CHECK")"; [[ "$out" == *"summary"* ]] && { echo "ok   finds the root from a subfolder"; pass=$((pass + 1)); } || { echo "FAIL from a subfolder"; fail=$((fail + 1)); }

# The same project, brought up to date with the features turned down: nothing missing, nothing to ask.
printf 'graphify-out/\n' >> "$P/.gitignore"
python3 - "$P/.claude/specbaton.json" <<'PY'
import json, sys
p = sys.argv[1]; c = json.load(open(p))
c.update({"graphs": {"enabled": False}, "obsidian": False, "cycle_rules": False, "implement": {"enabled": False}})
json.dump(c, open(p, "w"))
PY
out="$(python3 "$CHECK" "$P")"
has "up to date, features turned down" "$out" "off${tab}code graphs" "off${tab}obsidian dashboard" "off${tab}ticket cycle rules" \
  "off${tab}delegated implementation" "summary${tab}0 missing, 0 to ask"

# Memory files that grew: the imports are to ask about, and so are the files.
python3 - "$P" <<'PY'
import sys
p = sys.argv[1]
open(p + "/NOW.md", "w").write("# NOW\n" + "| change | a long history |\n" * 500)
open(p + "/decisions/README.md", "w").write("# Decisions\n\n| ADR | Units | Status | Decision |\n| --- | --- | --- | --- |\n"
    + "| [0001](0001-a.md) | api | accepted | Short |\n| [0002](0002-b.md) | api | accepted | " + "x" * 900 + " |\n| [0003](0003-c.md) | web | accepted | " + "y" * 400 + " |\n")
PY
out="$(python3 "$CHECK" "$P")"
has "grown memory: imports and sizes to ask" "$out" "ask${tab}rules: import @NOW.md${tab}loads the whole file in every turn of every session (13.7 KB now)" \
  "ask${tab}memory size: NOW.md${tab}13.7 KB, over 8 KB: keep only what's active" \
  "ask${tab}memory size: decisions/README.md${tab}2 of 3 rows over 300 characters (the longest: 0002, 0003): one short sentence per ADR" "summary${tab}0 missing, 4 to ask"
sizes="$(python3 "$HERE/plugins/specbaton/scripts/memory_size.py" "$P")"
[ "$(wc -l <<<"$sizes" | tr -d ' ')" = 2 ] && grep -q '^NOW.md' <<<"$sizes" && { echo "ok   memory_size.py: the same two lines for the handoff"; pass=$((pass + 1)); } || { echo "FAIL memory_size.py: $sizes"; fail=$((fail + 1)); }
python3 "$HERE/plugins/specbaton/scripts/memory_size.py" "$T/bare" >/dev/null; [ $? -eq 1 ] && { echo "ok   memory_size.py: not set up -> 1"; pass=$((pass + 1)); } || { echo "FAIL memory_size.py: not set up"; fail=$((fail + 1)); }

# Without the imports, nothing about them is missing. A deleted file is.
rm "$P/NOW.md"; printf '# Decisions\n' > "$P/decisions/README.md"; sed -i.bak '/^@/d' "$P/CLAUDE.md"
out="$(python3 "$CHECK" "$P")"
has "deleted file, no imports" "$out" "missing${tab}memory: NOW.md${tab}$P/NOW.md" "ok${tab}rules: memory files not imported" "summary${tab}1 missing, 0 to ask"

# Features turned on but not in place: dashboard, cycle rules without the gates table, graphs without graphify's output.
P="$(layer_a on)"; printf 'graphify-out/\n' >> "$P/.gitignore"
mkdir -p "$P/apps/web"; echo '{}' > "$P/apps/web/package.json"
python3 - "$P/.claude/specbaton.json" <<'PY'
import json, sys
p = sys.argv[1]; c = json.load(open(p))
c.update({"graphs": {"enabled": True}, "obsidian": True, "cycle_rules": True, "graphify_cmd": ""})
json.dump(c, open(p, "w"))
PY
cat "$TPL/cycle-rules.md" >> "$P/CLAUDE.md"
out="$(python3 "$CHECK" "$P")"
has "turned on, not in place" "$out" "missing${tab}obsidian dashboard${tab}dashboard.md doesn't exist" "ok${tab}ticket cycle rules" \
  "missing${tab}ticket cycle: gates table${tab}docs/reference/gates.md" "missing${tab}code graphs: units without a graph${tab}web" \
  "missing${tab}rules: code graphs section${tab}templates/graphs-rules.md isn't in the rules file"
# Once the unit has its graph, the graphs rules are in and the dashboard exists, those lines are ok.
mkdir -p "$P/graphify-out/units/web/graphify-out"; echo '{}' > "$P/graphify-out/units/web/graphify-out/graph.json"; echo '{}' > "$P/graphify-out/graph.json"
cat "$TPL/graphs-rules.md" >> "$P/CLAUDE.md"; cp "$TPL/dashboard.md" "$P/dashboard.md"; printf '| Unit |\n' > "$P/docs/reference/gates.md"
out="$(python3 "$CHECK" "$P")"
has "graphs, dashboard and gates in place" "$out" "ok${tab}code graphs: units${tab}1" "ok${tab}rules: code graphs section" "ok${tab}obsidian dashboard" "ok${tab}ticket cycle: gates table"
hasnt "no unit without a graph" "$out" "units without a graph"

# Layer B: the memory beside the team repo, rules in CLAUDE.local.md, ignores in .git/info/exclude.
P="$T/team"; M="$T/team-memory"; mkdir -p "$P/.claude" "$M/decisions" "$M/templates" "$M/docs/reference" "$M/status"
git -C "$P" init -q; git -C "$M" init -q
for f in NOW.md decisions/README.md templates/adr.md docs/reference/README.md; do echo x > "$M/$f"; done
printf '.obsidian/\n' > "$M/.gitignore"
{ printf '@../team-memory/NOW.md\n@../team-memory/decisions/README.md\n\n'; cat "$TPL/rules.md"; } > "$P/CLAUDE.local.md"
printf 'CLAUDE.local.md\n.claude/specbaton.json\n' >> "$P/.git/info/exclude"
printf '{"version": 1, "layer": "B", "memory_dir": "../team-memory", "rules_file": "CLAUDE.local.md", "status_path": "../team-memory/status/{change}.md", "openspec": false, "farewell_patterns": [], "graphs": {"enabled": false}, "obsidian": false, "cycle_rules": false}\n' > "$P/.claude/specbaton.json"
out="$(python3 "$CHECK" "$P")"
has "layer B: memory beside the repo" "$out" "ok${tab}memory folder${tab}$M" "ok${tab}status folder" "note${tab}rules: import @../team-memory/NOW.md${tab}loads the whole file in every turn of every session (0.0 KB now)" \
  "ok${tab}ignore: .obsidian/${tab}$M" "ok${tab}ignore: CLAUDE.local.md${tab}$P" "missing${tab}ignore: graphify-out/${tab}$P" "summary${tab}1 missing, 0 to ask"
hasnt "layer B: no implement line without OpenSpec" "$out" "delegated implementation"

# Delegated implementation turned on: the rules section is missing until templates/implement-rules.md is in.
P="$(layer_a impl)"
python3 - "$P/.claude/specbaton.json" <<'PY2'
import json, sys
p = sys.argv[1]; c = json.load(open(p)); c["implement"] = {"enabled": True}; json.dump(c, open(p, "w"))
PY2
out="$(python3 "$CHECK" "$P")"
has "implement: on without the rules section" "$out" "missing${tab}rules: delegated implementation section${tab}templates/implement-rules.md isn't in the rules file"
cat "$TPL/implement-rules.md" >> "$P/CLAUDE.md"; out="$(python3 "$CHECK" "$P")"
has "implement: on with the rules section" "$out" "ok${tab}delegated implementation"
python3 - "$P/.claude/specbaton.json" <<'PY2'
import json, sys
p = sys.argv[1]; c = json.load(open(p)); c["implement"] = False; json.dump(c, open(p, "w"))
PY2
out="$(python3 "$CHECK" "$P")"
has "implement: false is turned down, not asked again" "$out" "off${tab}delegated implementation"

# Obsidian's excluded folders.
OB="$HERE/plugins/specbaton/scripts/obsidian.py"
V="$T/vault"; mkdir -p "$V/.obsidian" "$V/.claude" "$V/decisions" "$V/api" "$V/web" "$V/node_modules" "$V/notes" "$V/apps/admin"
git -C "$V" init -q; git -C "$V/api" init -q; echo '{}' > "$V/web/package.json"; echo '{}' > "$V/apps/admin/package.json"
printf '{"promptDelete": false, "userIgnoreFilters": ["archive/"]}\n' > "$V/.obsidian/app.json"
out="$(python3 "$OB" "$V")"
has "obsidian: an existing vault and its filters" "$out" "vault${tab}$V${tab}exists" "filter${tab}archive/" "always${tab}graphify-out/${tab}code graphs, written by graphify"
has "obsidian: suggests code and dependencies" "$out" "suggest${tab}api/${tab}its own git repo" "suggest${tab}node_modules/${tab}dependencies or build output" "folder${tab}notes/"
hasnt "obsidian: never suggests the memory folders" "$out" "decisions"
# Without settings yet (the setup asks before writing them), discovery is the plain one: here api/ is a repo, so the
# other folders aren't units.
python3 "$OB" "$V" --add api/ node_modules >/dev/null
out="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["promptDelete"], d["userIgnoreFilters"])' "$V/.obsidian/app.json")"
[ "$out" = "False ['archive/', 'graphify-out/', 'api/', 'node_modules/']" ] && { echo "ok   obsidian --add keeps the other settings and adds graphify-out/"; pass=$((pass + 1)); } || { echo "FAIL obsidian --add: $out"; fail=$((fail + 1)); }
out="$(python3 "$OB" "$V" --add api)"; [ "$out" = "added${tab}nothing (already excluded)" ] && { echo "ok   obsidian --add twice adds nothing"; pass=$((pass + 1)); } || { echo "FAIL obsidian twice: $out"; fail=$((fail + 1)); }
# A monorepo vault: its units (also one level down) are suggested.
M2="$T/monovault"; mkdir -p "$M2/apps/web" "$M2/packages/ui" "$M2/notes"; echo '{}' > "$M2/apps/web/package.json"; echo '{}' > "$M2/packages/ui/package.json"
out="$(python3 "$OB" "$M2")"
has "obsidian: a monorepo's units are suggested" "$out" "vault${tab}$M2${tab}absent" "suggest${tab}apps/web/${tab}a code unit" "suggest${tab}packages/ui/${tab}a code unit" "folder${tab}notes/"
python3 "$OB" "$M2" --add apps/web >/dev/null; [ -f "$M2/.obsidian/app.json" ] && { echo "ok   obsidian --add creates app.json in a new vault"; pass=$((pass + 1)); } || { echo "FAIL no app.json"; fail=$((fail + 1)); }
# app.json in a shape it doesn't expect: left untouched.
printf '{"userIgnoreFilters": "oops"}\n' > "$M2/.obsidian/app.json"; python3 "$OB" "$M2" --add x >/dev/null 2>&1; rc=$?
[ $rc -eq 3 ] && grep -q oops "$M2/.obsidian/app.json" && { echo "ok   obsidian: an unexpected app.json is left alone"; pass=$((pass + 1)); } || { echo "FAIL unexpected app.json: rc $rc"; fail=$((fail + 1)); }
# check.py: an open vault without graphify-out/ excluded is missing it.
Q="$T/old"; mkdir -p "$Q/.obsidian"; printf '{}\n' > "$Q/.obsidian/app.json"
out="$(python3 "$CHECK" "$Q")"
has "check: graphify-out/ not excluded in Obsidian" "$out" "missing${tab}obsidian: graphify-out/ excluded${tab}not in Files and links > Excluded files (.obsidian/app.json)"
python3 "$OB" "$Q" --add >/dev/null; out="$(python3 "$CHECK" "$Q")"
has "check: graphify-out/ excluded in Obsidian" "$out" "ok${tab}obsidian: graphify-out/ excluded"

# Graph colors by path: proposed for the memory files that exist and the folders not excluded; the vault's own groups
# are kept as they are.
C="$T/colors"; mkdir -p "$C/.obsidian" "$C/decisions" "$C/openspec/changes/archive" "$C/openspec/specs" "$C/notes" "$C/api" "$C/node_modules"
echo x > "$C/NOW.md"
printf '{"userIgnoreFilters": ["api/"]}\n' > "$C/.obsidian/app.json"
printf '{"showTags": true, "colorGroups": [{"query": "path:decisions", "color": {"a": 1, "rgb": 255}}]}\n' > "$C/.obsidian/graph.json"
out="$(python3 "$OB" "$C" --colors)"
has "colors: memory files, other folders, the vault's own kept" "$out" "color${tab}file:NOW.md${tab}#e8b931${tab}NOW.md, the starting point${tab}new" \
  "color${tab}path:decisions${tab}#4c8bf5${tab}ADRs${tab}kept" "color${tab}path:openspec/changes/archive${tab}#8a8f98${tab}archived changes${tab}new" \
  "color${tab}path:openspec/specs${tab}#14a3a3${tab}specs${tab}new" "color${tab}path:notes${tab}#d08770${tab}the notes/ folder${tab}new"
hasnt "colors: nothing for excluded folders or dependencies" "$out" "path:(api|node_modules|status)"
cmp -s <(printf '{"showTags": true, "colorGroups": [{"query": "path:decisions", "color": {"a": 1, "rgb": 255}}]}\n') "$C/.obsidian/graph.json" && { echo "ok   colors: without --apply nothing is written"; pass=$((pass + 1)); } || { echo "FAIL colors wrote"; fail=$((fail + 1)); }
python3 "$OB" "$C" --colors --apply >/dev/null
out="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["showTags"], [(g["query"], g["color"]["rgb"]) for g in d["colorGroups"]][:3])' "$C/.obsidian/graph.json")"
[ "$out" = "True [('path:decisions', 255), ('file:NOW.md', 15251761), ('path:openspec/changes/archive', 9080728)]" ] && { echo "ok   colors --apply: after the vault's own, archive before changes"; pass=$((pass + 1)); } || { echo "FAIL colors --apply: $out"; fail=$((fail + 1)); }
out="$(python3 "$OB" "$C" --colors --apply | tail -1)"; [ "$out" = "added${tab}0 color group(s)" ] && { echo "ok   colors --apply twice adds nothing"; pass=$((pass + 1)); } || { echo "FAIL colors twice: $out"; fail=$((fail + 1)); }
# check.py: in a vault the setup never asked about colors, they're to ask; once applied, ok; a memory folder created
# later is missing its group when the user said yes.
python3 - "$Q/.claude/specbaton.json" <<'PY2'
import json, sys
p = sys.argv[1]; c = json.load(open(p)); c["obsidian"] = True; json.dump(c, open(p, "w"))
PY2
out="$(python3 "$CHECK" "$Q")"; has "check: graph colors to ask" "$out" "ask${tab}obsidian: graph colors${tab}never asked"
python3 - "$Q/.claude/specbaton.json" <<'PY2'
import json, sys
p = sys.argv[1]; c = json.load(open(p)); c["obsidian_colors"] = True; json.dump(c, open(p, "w"))
PY2
python3 "$OB" "$Q" --colors --apply >/dev/null; out="$(python3 "$CHECK" "$Q")"; has "check: graph colors in place" "$out" "ok${tab}obsidian: graph colors"
mkdir -p "$Q/pull-request"; out="$(python3 "$CHECK" "$Q")"; has "check: a new memory folder lacks its color" "$out" "missing${tab}obsidian: graph colors${tab}path:pull-request"

# Invalid JSON: exit 2.
echo '{nope' > "$P/.claude/specbaton.json"; python3 "$CHECK" "$P" >/dev/null 2>&1; [ $? -eq 2 ] && { echo "ok   invalid JSON: exit 2"; pass=$((pass + 1)); } || { echo "FAIL invalid JSON"; fail=$((fail + 1)); }

# check.py only reads: the projects' git status is the same before and after.
before="$(git -C "$T/old" status --porcelain --ignored)"; python3 "$CHECK" "$T/old" >/dev/null; after="$(git -C "$T/old" status --porcelain --ignored)"
[ "$before" = "$after" ] && { echo "ok   check.py writes nothing"; pass=$((pass + 1)); } || { echo "FAIL check.py wrote"; fail=$((fail + 1)); }

# The memory files aren't imported, and the skills search the index instead of reading it whole.
K="$HERE/plugins/specbaton/skills"
txt() { if grep -qF -- "$3" "$2"; then echo "ok   $1"; pass=$((pass + 1)); else echo "FAIL $1"; fail=$((fail + 1)); fi; }
txt "setup: doesn't import the memory files" "$K/setup/SKILL.md" "Never import \`NOW.md\` or \`decisions/README.md\`"
if grep -qF '`@<MEM>/NOW.md`, `@<MEM>/decisions/README.md`' "$K/setup/SKILL.md"; then echo "FAIL setup still adds the imports"; fail=$((fail + 1)); else echo "ok   setup: no longer adds the imports"; pass=$((pass + 1)); fi
txt "handoff: keeps the memory files short" "$K/handoff/SKILL.md" 'scripts/memory_size.py"'
txt "resume-work: searches the index" "$K/resume-work/SKILL.md" "don't read the index whole"
txt "implement: searches the index" "$K/implement/SKILL.md" "don't read the index whole"
txt "rules template: searches the index" "$TPL/rules.md" "don't read it whole"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
