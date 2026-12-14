#!/usr/bin/env bash
# Red test of check-repos.sh (no network): a repo of the list that yielded no .rpm fails and is named.
# shellcheck disable=SC2015
# Counter-check: make check-repos.sh always exit 0 and this test must go red.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
fail=0; ok() { echo "PASS: $1"; }; bad() { echo "FAIL: $1"; fail=1; }
printf '# comment\nfs-a\nfs-b # inline\n\nfs-c\n' > "$w/list"
[[ $("$here/check-repos.sh" list "$w/list" | paste -sd' ') == "fs-a fs-b fs-c" ]] && ok "list reads names, drops comments and blanks" || bad "list"
printf 'taken: fs-a v1 x.rpm\ntaken: fs-b v1 y.rpm\ntaken: fs-c v1 z.rpm\n' > "$w/log"
"$here/check-repos.sh" taken "$w/list" "$w/log" > /dev/null && ok "taken: every repo yielded a package" || bad "taken: all"
printf 'taken: fs-a v1 x.rpm\ntaken: fs-cc v1 z.rpm\nnote: fs-b v1 has no .rpm\n' > "$w/log"
out=$("$here/check-repos.sh" taken "$w/list" "$w/log"); rc=$?
[[ $rc == 1 && $out == *"fs-b yielded no"* && $out == *"fs-c yielded no"* ]] && ok "taken: repos without a package fail and are named" || bad "taken: missing (rc=$rc)"
"$here/check-repos.sh" list "$w/none" > /dev/null 2>&1; [[ $? == 2 ]] && ok "a missing list file is a usage error" || bad "usage"
printf 'fs-a\nfs.b\n' > "$w/badlist"
out=$("$here/check-repos.sh" list "$w/badlist" 2>&1); rc=$?
[[ $rc == 2 && $out == *"bad repo name"* ]] && ok "a name with a dot (a grep wildcard) is refused" || bad "bad name (rc=$rc)"
printf 'Fs-a\n' > "$w/badlist"; "$here/check-repos.sh" list "$w/badlist" > /dev/null 2>&1; [[ $? == 2 ]] && ok "an uppercase name is refused" || bad "uppercase"
printf '# nothing yet\n' > "$w/empty"; : > "$w/elog"
[[ -z $("$here/check-repos.sh" list "$w/empty" | tr -d '[:space:]') ]] && "$here/check-repos.sh" taken "$w/empty" "$w/elog" > /dev/null && ok "an empty list needs nothing and passes" || bad "empty list"
exit "$fail"
