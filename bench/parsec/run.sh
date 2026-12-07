#!/usr/bin/env bash
# Text.Parser against Parsec and megaparsec (GHC -O2, on Data.Text), on the
# same grammars: the 3.7 MB of JSON of bench/json-input.go, parsed into a
# tree whose values are counted, and the 5.9 MB of expressions of
# expr-input.go (let, operators to the left and to the right, keywords that
# must not be the start of a name: chainl1, chainr1, try, notFollowedBy),
# parsed and evaluated. Each pair prints the same. The median of nine runs,
# interleaved, on the cores given (CORES, 0-15 by default).
#
#   bench/parsec/run.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
cores=${CORES:-0-15}
runs=${RUNS:-9}
cabal build -v0 exe:hago && hago=$(cabal list-bin -v0 exe:hago)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
go run bench/json-input.go > "$work/input.json"
go run bench/parsec/expr-input.go > "$work/expr.txt"
cabal install -v0 --lib megaparsec --package-env "$work/env" || exit 1

for n in json expr; do
  extra=$([ $n == json ] && echo "-i examples")
  # shellcheck disable=SC2086
  "$hago" build $extra "bench/parsec/$n.hgo" -o "$work/$n.go" && (cd "$work" && go build -o "hago-$n" "$n.go") || exit 1
done
for n in ParsecJson MegaJson ParsecExpr MegaExpr; do
  mkdir -p "$work/o-$n"
  ghc -O2 -v0 -package-env "$work/env" -package text -package parsec -package megaparsec \
    -outputdir "$work/o-$n" -o "$work/$n" "bench/parsec/$n.hs" || exit 1
done

row() { # label, input, programs...
  local label=$1 input=$2; shift 2
  local first="" line="| $label |"
  declare -A times=() mems=()
  for p in "$@"; do
    out=$("$work/$p" "$input")
    [ -z "$first" ] && first=$out
    [ "$out" == "$first" ] || { echo "$label: $p prints something else"; return; }
  done
  for _ in $(seq "$runs"); do
    for p in "$@"; do
      o=$( { /usr/bin/time -f "%e %M" taskset -c "$cores" "$work/$p" "$input" >/dev/null; } 2>&1 | tail -1)
      times[$p]+="${o% *} "; mems[$p]=${o#* }
    done
  done
  for p in "$@"; do
    med=$(tr ' ' '\n' <<<"${times[$p]}" | grep . | sort -n | sed -n "$(( (runs + 1) / 2 ))p")
    line+=" $med s, $(( ${mems[$p]} / 1024 )) MB |"
  done
  echo "$line"
}

echo "| Program | Text.Parser | megaparsec | Parsec |"
echo "|---|---|---|---|"
row "JSON, 3.7 MB" "$work/input.json" hago-json MegaJson ParsecJson
row "expressions, 5.9 MB" "$work/expr.txt" hago-expr MegaExpr ParsecExpr
