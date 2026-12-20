# Structure rules: context budgets, one-hop references, and every script listed and well-formed.
. "$(dirname "$0")/lib.sh"
K=$ROOT/skills/quietwatch
SKILL=$K/SKILL.md

CASE="SKILL.md stays small"
n=$(wc -l <"$SKILL" | tr -d ' ')
[ "$n" -le 150 ] && ok || bad "SKILL.md has $n lines (budget 150)"

CASE="description fits in 200 characters"
d=$(sed -n 's/^description: //p' "$SKILL")
[ -n "$d" ] && [ "${#d}" -le 200 ] && ok || bad "description is ${#d} characters"

CASE="name is lowercase-hyphen"
eq "$(sed -n 's/^name: //p' "$SKILL")" quietwatch

for f in "$K"/references/*.md; do
  b=${f##*/}
  CASE="references/$b under 200 lines"
  n=$(wc -l <"$f" | tr -d ' ')
  [ "$n" -le 200 ] && ok || bad "$n lines"
  CASE="references/$b is linked from SKILL.md"
  grep -q "references/$b" "$SKILL" && ok || bad "not linked"
  CASE="references/$b links no other reference (one hop)"
  others=$(cd "$K/references" && ls *.md | grep -vx "$b" | tr '\n' '|' | sed 's/|$//; s/\./\\./g')
  if grep -nE "references/|${others:-^$}" "$f" >/dev/null; then bad "$(grep -nE "references/|$others" "$f" | head -3)"; else ok; fi
  CASE="references/$b uses \$Q, not \${CLAUDE_SKILL_DIR}"
  lacks "$(cat "$f")" 'CLAUDE_SKILL_DIR'
done

CASE="every reference named in SKILL.md exists"
for r in $(grep -oE 'references/[a-z0-9-]+\.md' "$SKILL" | sort -u); do
  [ -f "$K/$r" ] && ok || bad "$r missing"
done

for f in "$K"/scripts/*; do
  [ -f "$f" ] || continue
  b=${f##*/}
  CASE="scripts/$b"
  [ -x "$f" ] && ok || bad "not executable"
  bash -n "$f" && ok || bad "syntax"
  n=$(wc -l <"$f" | tr -d ' ')
  [ "$n" -le 300 ] && ok || bad "$n lines (budget 300)"
  grep -qF -e "\`$b\`" -e "\$Q/$b " "$SKILL" && ok || bad "not listed in SKILL.md"
  run "$f" --help
  eq "$rc" 0
  [ -n "$out" ] && ok || bad "--help printed nothing on stdout"
done

CASE="lib parses"
for f in "$K"/scripts/lib/*.sh; do bash -n "$f" && ok || bad "$f syntax"; done

if command -v shellcheck >/dev/null; then
  CASE="shellcheck -S warning"
  o=$(find "$K/scripts" -type f -print0 | xargs -0 shellcheck -S warning -x -e SC1090,SC1091 2>&1 | grep -v '^$' | head -20)
  eq "$o" ""
fi

finish
