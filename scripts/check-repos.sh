#!/usr/bin/env bash
# Pattern: Guard - a publish run may not silently drop a package that is already in the channel.
# The channel rpm/stable is rebuilt from the repos of ONE run; data/rpm-repos.txt lists the repos that must stay (the one source of truth).
#   check-repos.sh taken LISTFILE FETCHLOG     every repo of the file has at least one `taken: <repo> ...` line of fetch-releases.sh
#   check-repos.sh list  LISTFILE              print the repos of the file, one per line
# Exit 0 = fine, 1 = a repo would disappear (named), 2 = usage. (The run always fetches the repos of the file, see publish.yml: no `in` check is needed.)
set -euo pipefail
mode=${1:-}; list=${2:-}
[[ -f $list ]] || { echo "usage: check-repos.sh taken|list LISTFILE ..." >&2; exit 2; }
mapfile -t must < <(sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$list" | grep -E '.' || true)
for r in "${must[@]}"; do [[ $r =~ ^[A-Za-z0-9._-]+$ ]] || { echo "::error::bad repo name in $list: $r" >&2; exit 2; }; done
case $mode in
  list) printf '%s\n' "${must[@]}" ;;
  taken)
    log=${3:?fetch log}; bad=0
    for r in "${must[@]}"; do
      grep -q "^taken: $r " "$log" || { echo "::error::$r yielded no signed .rpm in this run: its packages would disappear from rpm/stable (list: $list)"; bad=1; }
    done
    exit "$bad" ;;
  *) echo "usage: check-repos.sh taken|list LISTFILE ..." >&2; exit 2 ;;
esac
