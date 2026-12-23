#!/usr/bin/env bash
# Random calls to the library against GHC's (see Lib.hs): fuzz/library.sh [COUNT [FROM]]
#
# Seeds FROM to FROM + COUNT - 1 (30 from 1 by default), of 150 calls each,
# half as many at a time as there are processors (or JOBS). What differs is
# said, the shortest call of each function, and is in OUT/library.txt
# (fuzz/out) with what GHC does not compile.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${OUT:-fuzz/out}
mkdir -p "$out/build-library"
cabal build -v0 exe:hago
ghc -v0 -O1 -threaded -rtsopts -with-rtsopts=-N4 -package containers -package process -package directory -package filepath \
  -ifuzz -outputdir "$out/build-library" -o "$out/build-library/hago-fuzz-library" fuzz/Lib.hs
HAGO_CACHE=${HAGO_CACHE:-$out/cache} "$out/build-library/hago-fuzz-library" "$(cabal list-bin -v0 exe:hago)" "$PWD/fuzz/ghc" "$out" "${2:-1}" "${1:-30}" "${JOBS:-$((($(nproc) + 1) / 2))}"
