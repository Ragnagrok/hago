#!/usr/bin/env bash
# The program and the test of AGENTS.md, as they stand there: they compile, they
# are laid out as hago fmt does, and the test passes. check.sh runs it.
set -euo pipefail
cd "$(dirname "$0")/.."
hago=${HAGO:-hago}
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
awk -v dir="$dir" '/^```haskell$/ { getline; split($0, w, " "); file = dir "/" w[2] ".hgo"; inside = 1 } /^```$/ { inside = 0 } inside { print > file }' AGENTS.md
# no line says that it laid something out
[ "$(cd "$dir" && "$hago" verify -o program)" == "$(printf 'checked 3 files\n3 passed\nbuilt program')" ]
[ "$(printf 'n = 6 * 7\nn / 4\n' | "$dir/program")" == "$(printf 'n = 42\n10')" ]
echo "ok   AGENTS.md's program and its test"
