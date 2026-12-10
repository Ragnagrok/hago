#!/usr/bin/env bash
# Random programs against Hago (see Main.hs): fuzz/fuzz.sh [COUNT [FROM]]
#
# Seeds FROM to FROM + COUNT - 1 (200 from 1 by default), JOBS at a time
# (the processors there are). Failures are shrunk and left in OUT
# (fuzz/out), one for each kind of message. Each program is compiled twice,
# with and without optimising (HAGO_OPTIMISE=0) and by GHC, and must print
# the same; what GHC rejects of its mutants (fuzz/Mutate.hs), hago must too.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${OUT:-fuzz/out}
mkdir -p "$out/build"
cabal build -v0 exe:hago
ghc -v0 -O1 -threaded -rtsopts -with-rtsopts=-N4 -package containers -package process -package directory -package filepath \
  -ifuzz -outputdir "$out/build" -o "$out/build/hago-fuzz" fuzz/Main.hs
HAGO_CACHE=${HAGO_CACHE:-$out/cache} "$out/build/hago-fuzz" "$(cabal list-bin -v0 exe:hago)" "$out" "${2:-1}" "${1:-200}" "${JOBS:-$(nproc)}"
