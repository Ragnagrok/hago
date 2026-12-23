#!/bin/sh
# next.sh N RUN...: makes RUN ready for session N (1 copies the base, 2 adds CHANGES.md), committing what the one before left.
R=$(dirname "$0"); n=$1; shift
for run in "$@"; do
  d=$R/runs/$run; lang=${run%-*}
  if [ "$n" = 1 ]; then
    rm -rf "$d"; mkdir -p "$R/runs"; cp -r "$R/base-$lang" "$d"
    cp "$R/SPEC-1.md" "$d/SPEC.md"; cp "$R/task-1.md" "$d/TASK.md"
    (cd "$d" && git init -q && git add -A && git commit -qm "The start")
  else
    (cd "$d" && git add -A && git commit -qm "Session $((n - 1))")
    cp "$R/SPEC-$n.md" "$d/CHANGES.md"; cp "$R/task-2.md" "$d/TASK.md"
  fi
done
