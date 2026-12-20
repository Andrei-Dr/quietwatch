# lib/qw.sh: shared helpers used by every check.
. "$(dirname "$0")/lib.sh"

CASE="qw_tmp: a forked child that runs the EXIT trap leaves the scratch dir alone"
# A child killed between its fork and its trap reset runs the parent's EXIT trap with the same $$
# (ops_bounded's watchdog, killed right after the command ends). Calling the handler in a subshell
# is that child, made deterministic.
cat >"$T/tmpuser" <<EOF
#!/usr/bin/env bash
. "$S/lib/qw.sh"
qw_tmp
echo "\$tmp"
( qw_tmp_clean )
[ -d "\$tmp" ] && echo kept-by-child
EOF
chmod +x "$T/tmpuser"
run "$T/tmpuser"
eq "$rc" 0
has "$out" kept-by-child
d=$(printf '%s\n' "$out" | head -1)
[ -n "$d" ] && [ ! -e "$d" ] && ok || bad "the script left $d behind"

CASE="qw_tmp: the scratch dir is gone after the script exits non-zero"
cat >"$T/tmpfail" <<EOF
#!/usr/bin/env bash
. "$S/lib/qw.sh"
qw_tmp
echo "\$tmp"
exit 5
EOF
chmod +x "$T/tmpfail"
run "$T/tmpfail"
eq "$rc" 5
[ -n "$out" ] && [ ! -e "$out" ] && ok || bad "left $out behind"

finish
