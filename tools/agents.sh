#!/usr/bin/env bash
# The program and the test of AGENTS.md, as they stand there: they compile, they
# are laid out as hago fmt does, and the test passes. check.sh runs it.
set -euo pipefail
cd "$(dirname "$0")/.."
hago=${HAGO:-hago}
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
awk -v dir="$dir" '/^```haskell$/ { getline; split($0, w, " "); file = dir "/" w[2] ".hgo"; inside = 1 } /^```$/ { inside = 0 } inside { print > file }' AGENTS.md
"$hago" fmt --check "$dir"/*.hgo
"$hago" check "$dir/Main.hgo"
"$hago" test "$dir" >/dev/null
[ "$(printf 'n = 6 * 7\nn / 4\n' | "$hago" run "$dir/Main.hgo")" == "$(printf 'n = 42\n10')" ]
echo "ok   AGENTS.md's program and its test"
