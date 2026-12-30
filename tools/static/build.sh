#!/usr/bin/env bash
# Makes OUT, a hago that runs in any Linux of this processor, with no library of
# the system: tools/static/build.sh OUT. It needs docker.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(realpath -m "$1")
mkdir -p "$(dirname "$out")"
docker build -q -t hago-static tools/static
# what git has, and nothing that is here besides
git archive HEAD | docker run --rm -i hago-static bash -c '
  mkdir /src && cd /src && tar -x && cabal build -v1 --enable-executable-static exe:hago >&2 && strip -o /hago "$(cabal list-bin --enable-executable-static hago)" && cat /hago' >"$out"
chmod +x "$out"
