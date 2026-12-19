#!/usr/bin/env bash
# Copies the guide, the library's reference, the comparison and the status page to the
# website, hago.ragnagrok.com, which lives in the Ragnagrok/ragnagrok-web monorepo
# (apps/hago-book). The pages are copied as they are: the site reads the same Markdown that
# GitHub shows, and turns the links between them into its own routes.
#
#   tools/publish-site.sh ../ragnagrok-web
#
#   docs/guide/NN-slug.md  ->  apps/hago-book/content/guide/
#   docs/library/*.md      ->  apps/hago-book/content/library/
#   docs/compare.md        ->  apps/hago-book/content/compare.md
#   docs/status.md         ->  apps/hago-book/content/status.md
#   docs/icon.svg          ->  apps/hago-book/public/hago.svg
#
# Pages that are no longer here are removed there. Then build and commit there.
set -euo pipefail

web=$(cd "${1:?usage: tools/publish-site.sh PATH-TO-RAGNAGROK-WEB}" && pwd)
here=$(cd "$(dirname "$0")/.." && pwd)
app="$web/apps/hago-book"
[ -d "$app" ] || { echo "no apps/hago-book in $web" >&2; exit 1; }

for f in docs/library/README.md docs/compare.md docs/status.md docs/icon.svg; do
  [ -e "$here/$f" ] || { echo "no $f in $here" >&2; exit 1; }
done
shopt -s nullglob
guide=("$here"/docs/guide/[0-9][0-9]-*.md)
[ ${#guide[@]} -gt 0 ] || { echo "no pages in $here/docs/guide (NN-slug.md)" >&2; exit 1; }

# Only publish a library reference that is what `hago doc` makes of the sources.
if [ -n "${HAGO:-}" ]; then
  hago=$HAGO
else
  (cd "$here" && cabal build -v0 exe:hago)
  hago=$(cd "$here" && cabal list-bin -v0 exe:hago)
fi
fresh=$(mktemp -d)
trap 'rm -rf "$fresh"' EXIT
(cd "$here" && "$hago" doc -o "$fresh" >/dev/null)
if ! diff -r -q "$fresh" "$here/docs/library" >/dev/null; then
  echo "docs/library is not what hago doc makes: run hago doc and commit it first" >&2
  diff -r -q "$fresh" "$here/docs/library" >&2 || true
  exit 1
fi

# Every page starts with its title.
for f in "${guide[@]}" "$here"/docs/compare.md "$here"/docs/status.md; do
  head -n 1 "$f" | grep -q '^# ' || { echo "$f does not start with '# Title'" >&2; exit 1; }
done

mkdir -p "$app/content/guide" "$app/content/library"
rm -f "$app/content/guide"/*.md "$app/content/library"/*.md
cp "${guide[@]}" "$app/content/guide/"
cp "$here"/docs/library/*.md "$app/content/library/"
cp "$here/docs/compare.md" "$app/content/compare.md"
cp "$here/docs/status.md" "$app/content/status.md"
cp "$here/docs/icon.svg" "$app/public/hago.svg"

echo "copied $(ls "$app/content/guide" | wc -l) guide pages, $(ls "$app/content/library" | wc -l) library pages, compare.md and status.md to $app/content"
