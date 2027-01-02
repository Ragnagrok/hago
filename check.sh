#!/usr/bin/env bash
# Builds the compiler, compiles and runs every example program comparing its
# output with the .out file next to it (the concurrent ones also under Go's
# race detector), checks that every program in failing/ fails at run time,
# replays every session in repl/, runs search-path/ (modules found through
# -i and HAGO_PATH, hago run in a Go module), orphans/ (warnings), packages/
# (a package that a go.mod requires, and hago diff between versions),
# hago-test/ (hago test) and verify/ (hago verify and hago api), and checks that every file in
# rejected/ fails with the error announced on its "-- expects:" line, with
# hago build and with hago check, which must pass every example and module of
# the library. Modules
# are compiled with an empty cache, and every example again with the cache
# full, which must give the same Go. The reference in docs/library must be
# what hago doc makes, hago fmt must keep every file's meaning and comments, and
# every file must be as hago fmt lays it out. Every example compiled without
# optimising must print the same, or fail, and so must sixty random programs
# (fuzz/), and random calls to the library must give what GHC's give.
#
# The programs of each part run JOBS at a time (the processors there are),
# and what each printed is shown in order. CHECK_FUZZ=no leaves out what
# is random, and CHECK_FUZZ=only builds the compiler and runs nothing
# else: CI runs the two halves as jobs of their own, side by side.
set -euo pipefail
# where it is without links, which is how a program that fails says its place
cd -P "$(dirname "$0")"
fuzz=${CHECK_FUZZ:-yes}
case $fuzz in
  yes | no | only) ;;
  *) echo "CHECK_FUZZ is yes, no or only, not $fuzz" >&2; exit 2 ;;
esac
export JOBS=${JOBS:-$(nproc)}

# the runtime, in both versions (see runtime/concurrent.go), vetted while the
# compiler builds
if [ "$fuzz" != only ]; then
  (cd runtime && go vet runtime.go int.go thunk_sequential.go lib_*.go && go vet -tags hago_concurrent runtime.go int.go concurrent.go lib_*.go \
    && export GOARCH=386 && go vet -tags hago_int64 runtime.go int64.go thunk_sequential.go lib_*.go && go vet -tags hago_int64,hago_concurrent runtime.go int64.go concurrent.go lib_*.go) &
  vet=$!
fi
cabal build -v0 exe:hago
[ -z "${vet:-}" ] || wait "$vet"
hago=$(cabal list-bin -v0 exe:hago)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
export HAGO_CACHE="$out/cache"
unset HAGO_PATH
export hago out

failures=0

# each FUNCTION ARGUMENT...: FUNCTION on every ARGUMENT, JOBS at a time, each
# in a process of its own, and then what each printed, in the arguments'
# order. A line of it that starts with FAIL fails the check, and each too, as
# does a FUNCTION that stops with a status other than 0
each() {
  local f=$1 dir i=0 a report
  shift
  dir=$(mktemp -d "$out/each.XXXXXX")
  for a in "$@"; do i=$((i + 1)); echo "$i $a"; done \
    | xargs -P "$JOBS" -L 1 bash -c "$f \"\$1\" >\"$dir/\$0\" 2>&1 || echo \"FAIL $f \$1 stopped with status \$?\" >>\"$dir/\$0\"" || true
  i=0
  report=$(for a in "$@"; do i=$((i + 1)); cat "$dir/$i" 2>/dev/null || echo "FAIL $f $a didn't run"; done)
  [ -z "$report" ] || echo "$report"
  if grep -q '^FAIL' <<<"$report"; then failures=1; return 1; fi
}

# random programs (fuzz/), with fixed seeds, both ways
random_programs() {
  if fuzzed=$(OUT="$out/fuzz" fuzz/fuzz.sh 60 1 2>&1); then
    echo "ok   fuzz/: $(echo "$fuzzed" | tr '\n' ' ')"
  else
    echo "FAIL fuzz/:"; echo "$fuzzed"; cat "$out"/fuzz/*.hgo 2>/dev/null | head -60; failures=1
  fi
}
# random calls to the library, against GHC's
random_calls() {
  if called=$(OUT="$out/fuzz-library" fuzz/library.sh 12 1 2>&1); then
    echo "ok   fuzz/library.sh: $called"
  else
    echo "FAIL fuzz/library.sh:"; echo "$called" | head -80; failures=1
  fi
}
if [ "$fuzz" == only ]; then
  random_programs
  random_calls
  exit $failures
fi

# a program has an .out next to it; the other .hgo files are its modules
examples=$(for f in examples/*.out; do basename "$f" .out; done)
example() {
  name=$1
  f="examples/$name.hgo"
  mkdir -p "$out/$name"
  if ! "$hago" build "$f" -o "$out/$name/main.go"; then
    echo "FAIL $f doesn't compile"; return
  fi
  if actual=$(cd "$out/$name" && go run main.go 2>&1) && [ "$actual" == "$(cat "examples/$name.out")" ]; then
    echo "ok   $f"
  else
    echo "FAIL $f printed:"; echo "$actual"
  fi
}
export -f example
each example $examples || true

# every example again with Int as Go's int64 (HAGO_INT=64), as for TinyGo,
# whose int has 32 bits in WebAssembly: built here with Go for a processor of
# 32 bits, whose int has them too, and run, it prints the same. Only what
# fails is said
example64() {
  name=$1
  mkdir -p "$out/int64/$name"
  if ! HAGO_INT=64 "$hago" build "examples/$name.hgo" -o "$out/int64/$name/main.go" >/dev/null 2>&1; then
    echo "FAIL examples/$name.hgo doesn't compile with HAGO_INT=64"; return
  fi
  if ! actual=$(cd "$out/int64/$name" && GOARCH=386 go run main.go 2>&1) || [ "$actual" != "$(cat "examples/$name.out")" ]; then
    echo "FAIL examples/$name.hgo with HAGO_INT=64 printed:"; echo "$actual"
  fi
}
export -f example64
# the Go for TinyGo (HAGO_GO=tinygo) compiles, with threads and without (it
# is not linked, since it calls a function that only TinyGo has),
# and where there is TinyGo, what stops threads does there what it does with Go
tinygo=${TINYGO:-tinygo}
for name in concurrent-async concurrent-escapes concurrent-failures concurrent-shared callback-failures map-in-place; do
  dir="$out/tinygo/$name"
  mkdir -p "$dir"
  HAGO_GO=tinygo GOOS=js "$hago" build "examples/$name.hgo" -o "$dir/main.go" >/dev/null
  if ! output=$(cd "$dir" && GOOS=js GOARCH=wasm go list -export main.go 2>&1); then
    echo "FAIL examples/$name.hgo with HAGO_GO=tinygo:"; head -5 <<<"$output"; failures=1
  elif command -v "$tinygo" >/dev/null; then
    (cd "$dir" && "$tinygo" build -target=wasm -no-debug -opt=2 -stack-size=1MB -o page.wasm main.go)
    actual=$(node -e 'require(process.argv[1]); const go = new Go(); go.argv = ["main"]; WebAssembly.instantiate(require("fs").readFileSync(process.argv[2]), go.importObject).then((r) => go.run(r.instance))' \
      "$("$tinygo" env TINYGOROOT)/targets/wasm_exec.js" "$dir/page.wasm" 2>&1 </dev/null) || true
    if [ "$actual" == "$(cat "examples/$name.out")" ]; then
      echo "ok   examples/$name.hgo with TinyGo"
    else
      echo "FAIL examples/$name.hgo with TinyGo gave:"; diff <(echo "$actual") "examples/$name.out" | head -10 || true; failures=1
    fi
  fi
done
echo "ok   the Go made for TinyGo (HAGO_GO=tinygo) compiles"

if each example64 $examples; then echo "ok   every example with Int as int64 (HAGO_INT=64), where Go's int has 32 bits"; fi

# and every one in parts, as a big program is built to be run (Hago.Parts)
in_parts() {
  name=$1
  dir="$out/parts-$name"
  mkdir -p "$dir"
  # what go refuses is said, and then it is built as one
  actual=$(here=$PWD && cd "$dir" && HAGO_PARTS=always "$hago" run "$here/examples/$name.hgo" 2>&1 </dev/null | grep -v ': warning: ') || true
  if [ "$actual" != "$(cat "examples/$name.out")" ]; then
    echo "FAIL examples/$name.hgo in parts printed:"; diff <(echo "$actual") "examples/$name.out" | head -10
  fi
}
export -f in_parts
if each in_parts $examples; then echo "ok   every example built in parts (HAGO_PARTS=always)"; fi

# a big module takes as much longer as it is longer: 4,000 functions full of
# numbers take a second or two, and took minutes when the lexer went to the end
# of the file for the width of each number
{
  echo "module Main where"
  for i in $(seq 4000); do printf 'f%d :: Int -> Int\nf%d !x = x * %d + 0x%x - if x > 1_000 then 1.5e1 |> floor else n\n  where\n    n = x + %d\n' "$i" "$i" "$i" "$i" "$i"; done
  echo "main :: IO ()"
  echo "main = print (f1 1)"
} >"$out/big-module.hgo"
if timeout 40 "$hago" check "$out/big-module.hgo"; then echo "ok   a module of 4,000 functions is checked in time"; else echo "FAIL a module of 4,000 functions is not checked in 40 s"; failures=1; fi

# the concurrent examples again under Go's race detector, which fails a
# program that touches memory from two goroutines without synchronising. It
# waits before the program exits, for the goroutines still running to show
# their races: 0.4 s, more than the 0.3 s of the actions that lose a race in
# the examples, and not its usual second
raced() {
  f=$1
  name=$(basename "$f" .hgo)
  if actual=$(cd "$out/$name" && GORACE=atexit_sleep_ms=400 go run -race main.go 2>&1) && [ "$actual" == "$(cat "examples/$name.out")" ]; then
    echo "ok   $f under the race detector"
  else
    echo "FAIL $f under the race detector printed:"; echo "$actual"
  fi
}
export -f raced
each raced examples/concurrent-*.hgo examples/parallel.hgo examples/net-http.hgo examples/http-server.hgo examples/http-tasks.hgo examples/http-chat.hgo examples/http-compress.hgo examples/memo-weak.hgo || true

# programs that compile, and then fail as their "-- expects:" line says,
# and say where in them, at the line of an "-- at:" one if they have it
failing() {
  f=$1
  expected=$(sed -n 's/^-- expects: //p' "$f")
  at=$(sed -n 's/^-- at: //p' "$f")
  name=failing-$(basename "$f" .hgo)
  mkdir -p "$out/$name"
  if ! "$hago" build "$f" -o "$out/$name/main.go"; then
    echo "FAIL $f doesn't compile"; return
  fi
  if ! (cd "$out/$name" && go build -o prog main.go); then
    echo "FAIL $f is Go that Go refuses"; return
  fi
  if output=$("$out/$name/prog" 2>&1); then
    echo "FAIL $f didn't fail"
  elif [ "$(head -1 <<<"$output")" == "$expected" ] && { [ "$(wc -l <<<"$output")" -eq 1 ] || { [ "$(wc -l <<<"$output")" -eq 2 ] && [[ "$(tail -1 <<<"$output")" == "  at $f:"* ]]; }; } \
      && { [ -z "$at" ] || [ "$(tail -1 <<<"$output")" == "  at $f:$at" ]; }; then
    echo "ok   $f fails: $expected${at:+, at line $at}"
  else
    echo "FAIL $f failed with:"; echo "$output"
  fi
}
export -f failing
each failing failing/*.hgo || true

# exitWith ends the program with its status, from the main thread or another
for p in exit-cleanup:3 thread-exit:4; do
  status=0; "$out/failing-${p%%:*}/prog" >/dev/null 2>&1 || status=$?
  if [ "$status" == "${p##*:}" ]; then
    echo "ok   failing/${p%%:*}.hgo exits with ${p##*:}"
  else
    echo "FAIL failing/${p%%:*}.hgo exited with $status, not ${p##*:}"; failures=1
  fi
done

# a read of standard input that was cancelled leaves what is typed afterwards
# to the next one: the lines come once the program has given up on two reads
mkdir "$out/cancel-input" && mkfifo "$out/cancel-input/typed"
type_late() {
  exec 3<>"$out/cancel-input/typed"
  timeout 60 "$out/cancel-input/prog" <"$out/cancel-input/typed" 2>&1 | while read -r line; do
    echo "$line"
    [ "$line" != "Right ()" ] || printf 'one\ntwo\n' >&3
  done
}
if "$hago" build examples/cancel-input.hgo -o "$out/cancel-input/main.go" && (cd "$out/cancel-input" && go build -race -o prog main.go) \
  && actual=$(type_late) && [ "$actual" == $'Nothing\nRight ()\nJust "one"\ntwo' ]; then
  echo "ok   examples/cancel-input.hgo, with lines typed after a read was cancelled"
else
  echo "FAIL examples/cancel-input.hgo printed:"; echo "${actual:-}"; failures=1
fi

# a program with threads for WebAssembly, which is told to hago too, since what
# the runtime does when it starts does not exist there. Go's own script runs it
# in node, if there is one.
mkdir "$out/wasm"
if GOOS=js "$hago" build examples/concurrent-channels.hgo -o "$out/wasm/main.go" && (cd "$out/wasm" && GOOS=js GOARCH=wasm go build -o prog.wasm main.go); then
  if ! command -v node >/dev/null; then
    echo "ok   examples/concurrent-channels.hgo is built for WebAssembly"
  elif actual=$(cd "$out/wasm" && env -i PATH="$PATH" HOME="$HOME" "$(go env GOROOT)/lib/wasm/go_js_wasm_exec" ./prog.wasm) && [ "$actual" == "$(cat examples/concurrent-channels.out)" ]; then
    echo "ok   examples/concurrent-channels.hgo in WebAssembly"
  else
    echo "FAIL examples/concurrent-channels.hgo in WebAssembly printed:"; echo "${actual:-}"; failures=1
  fi
else
  echo "FAIL examples/concurrent-channels.hgo is not built for WebAssembly"; failures=1
fi

# a module that exports to Go is a package of a Go program, and a WebAssembly
# module, which node runs
mkdir "$out/go-library" && cp examples/go-library/* "$out/go-library/" && mkdir "$out/go-library/shop"
go_library() {
  cd "$out/go-library"
  "$hago" build Shop.hgo -o shop/shop.go && go run -race .
  "$hago" run Shop.hgo
  if command -v node >/dev/null; then
    GOOS=wasip1 GOARCH=wasm "$hago" build Calc.hgo -o calc.wasm && node --no-warnings calc.mjs
  else
    tail -n 2 expected.txt
  fi
}
if actual=$(go_library 2>&1); [ "$actual" == "$(cat examples/go-library/expected.txt)" ]; then
  echo "ok   examples/go-library, a package for Go and a WebAssembly module"
else
  echo "FAIL examples/go-library printed:"; echo "$actual"; failures=1
fi

# a server whose handlers fail, which says why and goes on, and which ends as
# it should when the program is sent SIGTERM
mkdir "$out/http-failures"
if "$hago" build examples/http-failures.hgo -o "$out/http-failures/main.go" && (cd "$out/http-failures" && go build -race -o prog main.go) \
  && actual=$(timeout 60 "$out/http-failures/prog" 2>&1) && [ "$actual" == "$(cat examples/http-failures.txt)" ]; then
  echo "ok   examples/http-failures.hgo, whose handlers fail, and then it is told to end"
else
  echo "FAIL examples/http-failures.hgo printed:"; echo "${actual:-}"; failures=1
fi

# clients that go away do not end a server, whoever writes to them, and what
# a handler leaves behind writes to nobody; what standard error has, in order,
# comes after the rest, as threads write it when they end
mkdir "$out/http-leaving"
if "$hago" build examples/http-leaving.hgo -o "$out/http-leaving/main.go" && (cd "$out/http-leaving" && go build -race -o prog main.go) \
  && actual=$(timeout 60 "$out/http-leaving/prog" 2>"$out/http-leaving/err"; echo "status $?"; LC_ALL=C sort "$out/http-leaving/err") \
  && [ "$actual" == "$(cat examples/http-leaving.txt)" ]; then
  echo "ok   examples/http-leaving.hgo, whose clients go away, under the race detector"
else
  echo "FAIL examples/http-leaving.hgo printed:"; echo "${actual:-}"; failures=1
fi

# a Go older than what Hago needs, one that refuses everything, is told of
mkdir "$out/old-go"
printf '#!/bin/sh\n[ "$*" = "env GOVERSION" ] && echo go1.26.3 && exit\necho "package uuid is not in std" >&2\nexit 1\n' >"$out/old-go/go"
chmod +x "$out/old-go/go"
if actual=$(PATH="$out/old-go:$PATH" "$hago" run examples/uuid.hgo 2>&1) || [ "$actual" != $'package uuid is not in std\nhago: this is Go 1.26.3, and Hago needs Go 1.27 or later, from go.dev/dl' ]; then
  echo "FAIL hago run with an older Go gave:"; echo "$actual"; failures=1
else
  echo "ok   hago run says that Go is older than what it needs"
fi

# with the locale of a container, C, a source is UTF-8 all the same; with no Go,
# hago says what is missing; and the Go that is installed beside hago is used
mkdir -p "$out/alone/bin"
cp "$hago" "$out/alone/bin/hago"
printf 'main :: IO ()\nmain = putStrLn "ñandú"\n' >"$out/alone/Ñandú.hgo"
bare() { env -i HOME="$out/alone" PATH="$out/alone/nothing" LC_ALL=C HAGO_CACHE="$out/alone/cache" "$out/alone/bin/hago" "$@" 2>&1; }
without=$(bare run "$out/alone/Ñandú.hgo" || true)
ln -s "$(go env GOROOT)" "$out/alone/go"
if [ "$without" != "hago: there is no go in the PATH: Hago compiles to Go, and needs Go 1.27 or later, from go.dev/dl" ]; then
  echo "FAIL hago run without Go gave:"; echo "$without"; failures=1
elif actual=$(bare run "$out/alone/Ñandú.hgo") && [ "$actual" = "ñandú" ] && bare version | grep -q "^go1.*alone/go/bin"; then
  echo "ok   hago runs in a bare machine, with the Go beside it"
else
  echo "FAIL hago with the Go beside it gave:"; echo "${actual:-}"; bare version || true; failures=1
fi

# separate compilation: what the cache keeps gives the same program
cached() {
  name=$1
  if [ -f "$out/$name/main.go" ] && ! { "$hago" build "examples/$name.hgo" -o "$out/$name/again.go" && cmp -s "$out/$name/main.go" "$out/$name/again.go"; }; then
    echo "FAIL examples/$name.hgo gives different Go with the cache full"
  fi
}
export -f cached
each cached $examples && echo "ok   every example gives the same Go with the cache full"

# hago check: every example, module of the library and the Prelude passes,
# and every rejected program fails with its error, as hago build does
checks() {
  if ! output=$("$hago" check "$1" 2>&1); then
    echo "FAIL hago check $1:"; echo "$output"
  fi
}
check_rejects() {
  expected=$(sed -n 's/^-- expects: //p' "$1")
  if output=$("$hago" check "$1" 2>&1) || ! grep -qF "$expected" <<<"$output"; then
    echo "FAIL hago check $1 gave:"; echo "$output"
  fi
}
export -f checks check_rejects
checked=1
each checks $(find examples lib packages -name '*.hgo' | sort) prelude/Prelude.hgo || checked=0
each check_rejects rejected/*.hgo || checked=0
[ $checked == 1 ] && echo "ok   hago check passes every example and module, and fails every rejected program"

# the program and the test of AGENTS.md, as they stand there
HAGO="$hago" tools/agents.sh || failures=1

# the library's reference in docs/library is what hago doc makes now
"$hago" doc -o "$out/docs"
if diff -r "$out/docs" docs/library >/dev/null; then
  echo "ok   docs/library is up to date"
else
  echo "FAIL docs/library is not what hago doc makes; run it:"; diff -r "$out/docs" docs/library | head -20 || true; failures=1
fi

# one function, one definition: a name that two modules give with the same type
# is ambiguous for whoever imports both, so one takes it from the other
repeated=$(awk 'FNR == 1 { code = 0 }
  /^```/ { code = !code; next }
  code && /^[a-z_(][^ ]* ::/ { if ($0 in seen) print seen[$0] " and " FILENAME ": " $0; seen[$0] = FILENAME }' "$out"/docs/*.md)
if [ -z "$repeated" ]; then
  echo "ok   no function is defined in two modules of the library"
else
  echo "FAIL defined twice in the library:"; echo "${repeated//"$out/docs/"/}"; failures=1
fi

# hago fmt on a copy of every .hgo file but rejected/'s. It checks itself that
# the syntax tree and the comments stay the same, and fails otherwise; here,
# that running it again changes nothing
mkdir -p "$out/fmt"
formatted() {
  f=$1
  copy="$out/fmt/$(echo "$f" | tr / _)"
  cp "$f" "$copy"
  if ! output=$("$hago" fmt "$copy" 2>&1); then
    echo "FAIL hago fmt $f:"; echo "$output"
  elif ! "$hago" fmt --check "$copy" >/dev/null; then
    echo "FAIL hago fmt $f is not the same when run again"
  fi
  # a comment with no code after it stays where it is
  printf '\n-- the end\n' >> "$copy"
  timeout 20 "$hago" fmt --check "$copy" >/dev/null || echo "FAIL hago fmt $f with a comment at its end"
}
export -f formatted
each formatted $(find examples lib prelude packages -name '*.hgo' | sort) \
  && echo "ok   hago fmt keeps every file's syntax tree and comments, and gives the same file again"

# and the repository's own files are as hago fmt lays them out
if unformatted=$("$hago" fmt --check $(find examples lib prelude packages -name '*.hgo' | sort) 2>&1); then
  echo "ok   every .hgo file is formatted"
else
  echo "FAIL not formatted (run hago fmt on them):"; echo "$unformatted"; failures=1
fi

# a session at the prompt: the lines after "hago> " and "hago| " are typed,
# and those after "stdin> " are what an action reads; the transcript must
# come out the same
replayed() {
  t=$1
  if actual=$(sed -n 's/^\(hago[>|]\|stdin>\) //p' "$t" | "$hago" repl 2>&1) && [ "$actual" == "$(cat "$t")" ]; then
    echo "ok   $t"
  else
    echo "FAIL $t gave:"; diff <(echo "$actual") "$t" || true
  fi
}
export -f replayed
each replayed repl/*.txt || true

# modules looked for next to the program, then in -i's directories, then in
# HAGO_PATH's; hago run builds in the Go module of the go.mod above the
# program, whose own Go package it uses, and refuses that program without one
if actual=$(HAGO_PATH=search-path/second "$hago" run -i search-path/first search-path/Main.hgo 2>&1) && [ "$actual" == "$(cat search-path/Main.out)" ] \
  && HAGO_PATH=search-path/second "$hago" check -i search-path/first search-path/Main.hgo; then
  echo "ok   search-path/Main.hgo, with -i and HAGO_PATH, in its Go module"
else
  echo "FAIL search-path/Main.hgo printed:"; echo "$actual"; failures=1
fi
# and writes nothing in the module, even if it is killed: one it cannot write
cp -R search-path "$out/read-only" && chmod -R a-w "$out/read-only"
if actual=$("$hago" run -i "$out/read-only/first" -i "$out/read-only/second" "$out/read-only/Main.hgo" 2>&1) && [ "$actual" == "$(cat search-path/Main.out)" ]; then
  echo "ok   hago run writes nothing in the program's Go module"
else
  echo "FAIL hago run in a Go module that cannot be written printed:"; echo "$actual"; failures=1
fi
chmod -R u+w "$out/read-only"
cp -R search-path "$out/no-go-mod" && rm "$out/no-go-mod/go.mod"
if output=$("$hago" run -i "$out/no-go-mod/first" -i "$out/no-go-mod/second" "$out/no-go-mod/Main.hgo" 2>&1) || ! grep -qF "so it needs a go.mod" <<<"$output"; then
  echo "FAIL search-path/Main.hgo without a go.mod gave:"; echo "$output"; failures=1
else
  echo "ok   search-path/Main.hgo without a go.mod is refused"
fi
if output=$("$hago" check search-path/Main.hgo 2>&1) || ! grep -qF "cannot find module Shared (looked for search-path/Shared.hgo)" <<<"$output"; then
  echo "FAIL search-path/Main.hgo without -i gave:"; echo "$output"; failures=1
else
  echo "ok   search-path/Main.hgo without -i cannot find its modules"
fi

# the orphan instances of a program's modules are warned of on standard error,
# when it is run and when its module is checked, and those of a package's are not
if actual=$("$hago" run orphans/Main.hgo 2>&1) && [ "$actual" == "$(cat orphans/Main.out)" ] \
  && [ "$("$hago" check orphans/Instances.hgo 2>&1 && "$hago" run orphans/Main.hgo 2>/dev/null)" == "$actual" ]; then
  echo "ok   orphans/Main.hgo is warned of its module's orphan instances"
else
  echo "FAIL orphans/Main.hgo gave:"; diff <(echo "$actual") orphans/Main.out || true; failures=1
fi
mkdir "$out/orphans" && cp -R packages/app packages/shapes "$out/orphans"
cp orphans/Day.hgo orphans/Pretty.hgo orphans/Instances.hgo "$out/orphans/shapes" && cp orphans/Main.hgo "$out/orphans/app"
if output=$(GOPROXY=off "$hago" check "$out/orphans/app/Main.hgo" 2>&1) && [ -z "$output" ]; then
  echo "ok   the orphan instances of a package are not warned of in the programs that use it"
else
  echo "FAIL a package with orphan instances gave:"; echo "$output"; failures=1
fi

# hago build says when it cannot write the Go
if output=$("$hago" build examples/loops.hgo -o "$out/nowhere/main.go" 2>&1) || [ "$output" != "cannot write $out/nowhere/main.go: there is no directory $out/nowhere" ]; then
  echo "FAIL hago build -o in a directory that is not there gave:"; echo "$output"; failures=1
else
  echo "ok   hago build says when it cannot write the Go"
fi

# files inside the program (foreign import go embed): a package's module has
# its own, next to it, wherever the program is; one that changes, comes or
# goes is seen with every module's interface in the cache; and the program
# does not need them once built
files="$out/files"
mkdir -p "$files/app" "$files/pages/Site/pages"
printf 'module hago.test/pages\n\ngo 1.27.0\n' >"$files/pages/go.mod"
printf 'module hago.test/app\n\ngo 1.27.0\n\nrequire hago.test/pages v0.0.0\n\nreplace hago.test/pages => ../pages\n' >"$files/app/go.mod"
printf 'package pages\n' >"$files/pages/doc.go"
printf 'module Site.Pages where\n\nforeign import go embed "pages/home.txt" home :: String\nforeign import go embed "pages" pages :: [(String, String)]\n' >"$files/pages/Site/Pages.hgo"
printf 'module Main where\n\nimport Site.Pages\n\nmain :: IO ()\nmain = print home >> print pages\n' >"$files/app/Main.hgo"
embedded() {
  (
    export GOPROXY=off
    page="$files/pages/Site/pages"
    echo one >"$page/home.txt" && "$hago" build "$files/app/Main.hgo" -o "$files/main.go" 2>/dev/null
    echo two >"$page/home.txt" && echo new >"$page/about.txt" && "$hago" run "$files/app/Main.hgo"
    rm "$page/home.txt" && ! "$hago" check "$files/app/Main.hgo" 2>&1 | sed -n '1s|^[^:]*/||p'
    cd "$files" && go run main.go
  )
}
if actual=$(embedded) && [ "$actual" == '"two\n"
[("pages/about.txt","new\n"),("pages/home.txt","two\n")]
Pages.hgo:3:25: in home: there is no file pages/home.txt in the directory of Pages.hgo
"one\n"
[("pages/home.txt","one\n")]' ]; then
  echo "ok   a package's embedded files, read again when they change"
else
  echo "FAIL a package's embedded files gave:"; echo "$actual"; failures=1
fi

# hago run gives go build the default.pgo next to the program, of which one
# that is not a profile is an error
mkdir "$out/pgo" && cp examples/loops.hgo "$out/pgo/Main.hgo" && echo "not a profile" >"$out/pgo/default.pgo"
if output=$("$hago" run "$out/pgo/Main.hgo" 2>&1) || ! grep -qF "$out/pgo/default.pgo" <<<"$output"; then
  echo "FAIL hago run with a default.pgo that is not a profile gave:"; echo "$output"; failures=1
else
  echo "ok   hago run builds with the default.pgo next to the program"
fi

# hago build makes an executable when the name does not end in .go, with the
# profile hago makes of the program, which this version of go has to take: it
# is larger than the one go build makes of the same Go, with calls copied
size() { wc -c <"$1"; }
if output=$("$hago" build examples/map-in-place.hgo -o "$out/in-place" 2>&1) && [ -z "$output" ] && cmp -s <("$out/in-place") examples/map-in-place.out \
  && "$hago" build examples/map-in-place.hgo -o "$out/in-place.go" && go build -ldflags="-s -w" -o "$out/in-place-plain" "$out/in-place.go" \
  && [ "$(size "$out/in-place")" -gt "$(size "$out/in-place-plain")" ]; then
  echo "ok   hago build makes an executable, with calls copied as its profile says"
else
  echo "FAIL hago build -o an executable gave:"; echo "$output"; failures=1
fi

# packages: the program's go.mod requires one, which a replace directive
# points at a directory, as go get would at a version in Go's module cache
# (and GOPROXY=off keeps go off the network); the package's modules and its
# Go code are found there
if actual=$(GOPROXY=off "$hago" run packages/app/Main.hgo 2>&1) && [ "$actual" == "$(cat packages/app/Main.out)" ]; then
  echo "ok   packages/app/Main.hgo, with the package its go.mod requires"
else
  echo "FAIL packages/app/Main.hgo printed:"; echo "$actual"; failures=1
fi
# what hago_packages.go lists, hago run writes, and go mod tidy keeps; a
# package without a Go file (pure) it removes, which hago says then and after
pkgs="$out/packages"
mkdir -p "$pkgs/pure" "$pkgs/app/internal/own" && cp -R packages/app packages/shapes "$pkgs" && rm "$pkgs/app/hago_packages.go"
printf 'module hago.test/pure\n\ngo 1.27.0\n' >"$pkgs/pure/go.mod"
printf 'module Pure where\n\nthree :: Int\nthree = 3\n' >"$pkgs/pure/Pure.hgo"
printf 'package own\n\nfunc Four() int { return 4 }\n' >"$pkgs/app/internal/own/own.go"
cat >"$pkgs/app/Own.hgo" <<'END'
module Main where

import Pure
import Shapes.Point

foreign import go "hago.test/app/internal/own.Four" four :: IO Int

main :: IO ()
main = four >>= \n -> print (n + three)
END
tidied() {
  (
    export GOPROXY=off
    cd "$pkgs/app"
    "$hago" run Main.hgo 2>&1 && cmp hago_packages.go "$OLDPWD/packages/app/hago_packages.go" \
      && go mod tidy && cmp go.mod "$OLDPWD/packages/app/go.mod" && "$hago" run Main.hgo 2>&1 \
      && go mod edit -require hago.test/pure@v0.0.0 -replace hago.test/pure=../pure && "$hago" run Own.hgo 2>&1 \
      && go mod tidy && ! "$hago" run Own.hgo 2>&1 && go get hago.test/pure 2>/dev/null && "$hago" run Own.hgo 2>&1
  )
}
if actual=$(tidied) && [ "$actual" == "$(cat packages/tidy.out)" ]; then
  echo "ok   go mod tidy keeps what hago_packages.go lists, and hago says what it cannot keep"
else
  echo "FAIL packages/ with go mod tidy gave:"; diff <(echo "$actual") packages/tidy.out || true; failures=1
fi

# the prompt builds in the Go module of the file loaded, wherever it is run,
# without writing in it (here it cannot)
chmod a-w "$pkgs/app"
before=$(ls -A "$pkgs/app")
if actual=$(sed -n 's/^hago> //p' packages/repl.txt | (cd "$pkgs" && GOPROXY=off "$hago" repl app/Own.hgo 2>&1)) && [ "$actual" == "$(cat packages/repl.txt)" ] && [ "$(ls -A "$pkgs/app")" == "$before" ]; then
  echo "ok   hago repl runs the Go code of a package and of the program's module"
else
  echo "FAIL packages/repl.txt gave:"; diff <(echo "$actual") packages/repl.txt || true; failures=1
fi
chmod u+w "$pkgs/app"

# two packages with the same module are an error that names both
mkdir "$out/conflict" && cp -R packages/app packages/shapes "$out/conflict" && cp -R packages/shapes "$out/conflict/other"
printf 'module hago.test/other\n\ngo 1.27.0\n' >"$out/conflict/other/go.mod"
printf '\nrequire hago.test/other v0.0.0\n\nreplace hago.test/other => ../other\n' >>"$out/conflict/app/go.mod"
if output=$(GOPROXY=off "$hago" check "$out/conflict/app/Main.hgo" 2>&1) || ! grep -qF "cannot tell which module Shapes to use" <<<"$output" \
  || ! grep -qF "hago.test/other v0.0.0, in" <<<"$output" || ! grep -qF "hago.test/shapes v0.0.0, in" <<<"$output"; then
  echo "FAIL two packages with the module Shapes gave:"; echo "$output"; failures=1
else
  echo "ok   two packages with the module Shapes are an error that names both"
fi

# hago diff: packages/diff/'s versions of a package as the tags of a git
# repository, and the last one in its working tree; and two directories
repo="$out/diff/repo"
mkdir -p "$repo/stack"
g() { git -C "$repo" -c user.name=hago -c user.email=hago@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
g init -q
for v in v1.0.0 v1.1.0 v2.0.0; do
  rm -rf "${repo:?}/stack/"*
  cp -R "packages/diff/$v/." "$repo/stack"
  [ $v == v2.0.0 ] || { g add -A && g commit -qm "$v" && g tag "$v"; }
done
minor=$(cd "$repo/stack" && GOPROXY=off "$hago" diff v1.0.0 v1.1.0 2>&1) || true
major=$(cd "$repo/stack/Data" && GOPROXY=off "$hago" diff v1.1.0 2>&1) || true
patch=$(GOPROXY=off "$hago" diff packages/diff/v2.0.0 packages/diff/v2.0.0 2>&1) || true
if [ "$minor" == "$(cat packages/diff/minor.out)" ] && [ "$major" == "$(cat packages/diff/major.out)" ] && [ "$patch" == "Nothing in the API changed: a patch." ]; then
  echo "ok   hago diff between two tags, a tag and the working tree, and two directories"
else
  echo "FAIL hago diff gave:"; diff <(echo "$minor") packages/diff/minor.out || true; diff <(echo "$major") packages/diff/major.out || true; echo "$patch"; failures=1
fi

# hago diff --calls: the calls of a project in two directories, some of which
# an old client cannot make any more; and, as git tags, from a version that
# breaks nothing, with a record renamed
calls=$(GOPROXY=off "$hago" diff --calls packages/calls/v1 packages/calls/v2 2>&1) && broke=0 || broke=$?
repo="$out/diff/calls"
mkdir -p "$repo"
g init -q
cp -R packages/calls/v2/. "$repo"
g add -A && g commit -qm one && g tag v1
sed -i.bak 's/^data Api f = Api$/data Requests f = Requests/; s/^  , count  ::/  , total :: f () Int\n&/' "$repo/server/Api.hgo" && rm "$repo/server/Api.hgo.bak"
same=$(cd "$repo/server" && GOPROXY=off "$hago" diff --calls v1 2>&1) || same="$same (exit $?)"
if [ "$broke" == 1 ] && [ "$calls" == "$(cat packages/calls/calls.out)" ] && [ "$same" == "server/Api.hgo, Requests:
  fine    total is new

A client of v1, as a page left open, works with this server." ]; then
  echo "ok   hago diff --calls says which calls stop working for an old client"
else
  echo "FAIL hago diff --calls (exit $broke) gave:"; diff <(echo "$calls") packages/calls/calls.out || true; echo "$same"; failures=1
fi

# hago test: hago-test/'s files, which fail in each way a test can, without
# hiding the others or leaving anything there; a failure's "repeat it:" gives
# the same failure; and the tests of a package, which pass
tests="$out/hago-test"
cp -R hago-test "$tests"
before=$(cd "$tests" && find . | sort)
status=0
actual=$(cd "$tests" && "$hago" test -seed 1 2>&1) || status=$?
if [ $status == 1 ] && [ "$actual" == "$(cat hago-test/all.out)" ] && [ "$(cd "$tests" && find . | sort)" == "$before" ]; then
  echo "ok   hago-test/, whose failures hago test keeps apart"
else
  echo "FAIL hago-test/ exited with $status and gave:"; diff <(echo "$actual") hago-test/all.out || true; failures=1
fi
repeated=$(sed -n "s/^ *repeat it: hago \(.*last.*\)/\1/p" hago-test/all.out)
if output=$(cd "$tests" && eval "\"\$hago\" $repeated" 2>&1) || [ "$output" != "$(grep -A3 "^FAIL QueueTest.last'" hago-test/all.out)"$'\n1 of 1 failed' ]; then
  echo "FAIL hago $repeated gave:"; echo "$output"; failures=1
else
  echo "ok   hago test repeats a failure as it says"
fi
# hago bench: what hago-bench/ has to measure, with its times and figures left
# out; what asks for memory and what does not; and what cannot be measured
status=0
actual=$(cd hago-bench && "$hago" bench 2>&1 | sed -E 's/[0-9.]+ (ns|µs|ms|s) +±[0-9]+% */TIME /; s/[0-9.]+ (B|KB|MB) in [0-9]+ allocations?/MEMORY/'; exit "${PIPESTATUS[0]}") || status=$?
if [ $status == 1 ] && [ "$actual" == "$(cat hago-bench/all.out)" ]; then
  echo "ok   hago-bench/, what hago bench measures and what it says it cannot"
else
  echo "FAIL hago-bench/ exited with $status and gave:"; diff <(echo "$actual") hago-bench/all.out || true; failures=1
fi
# one that dies with more to say than a pipe holds: it waited for somebody to read it
if output=$(cd "$tests" && GOTRACEBACK=all timeout 60 "$hago" test -run EndsTest.overflows EndsTest.hgo 2>&1) || ! [[ $output == *"with status 2"* ]]; then
  echo "FAIL hago test of a program that dies with a long trace gave:"; echo "$output" | head -20; failures=1
else
  echo "ok   hago test ends with a program that dies with a long trace"
fi
if output=$(GOPROXY=off "$hago" test -tests 20 -run 'side|circle' packages/shapes 2>&1) && [ "$output" == $'ok   ShapesTest.sides    20 tests\nok   ShapesTest.circle   1 test\n2 passed' ]; then
  echo "ok   hago test packages/shapes"
else
  echo "FAIL hago test packages/shapes gave:"; echo "$output"; failures=1
fi
if output=$("$hago" test examples/TasksTest.hgo 2>&1); then
  echo "ok   hago test examples/TasksTest.hgo, the tests of a server without a network"
else
  echo "FAIL hago test examples/TasksTest.hgo gave:"; echo "$output"; failures=1
fi
# the skill for agents: its project passes, SKILL.md has each of its files as they are, and AGENTS.md
# is beside it, for who installs the skill as a plugin, without the repository
if output=$(cd .claude/skills/hago/project && "$hago" verify 2>&1) && cmp AGENTS.md .claude/skills/hago/AGENTS.md && python3 - <<'PY'
import re, sys
s = open(".claude/skills/hago/SKILL.md").read()
blocks = dict(re.findall(r"### (\S+\.hgo)\n\n```haskell\n(.*?)```", s, re.S))
names = ["Main.hgo", "Command.hgo", "Loans.hgo", "LoansTest.hgo"]
sys.exit(0 if all(blocks.get(n) == open(".claude/skills/hago/project/" + n).read() for n in names) else 1)
PY
then
  echo "ok   .claude/skills/hago: its project passes hago verify, and SKILL.md and AGENTS.md have what they copy"
else
  echo "FAIL .claude/skills/hago: hago verify in its project, or SKILL.md or its AGENTS.md differs from what it copies:"; echo "$output"; failures=1
fi
if output=$("$hago" test examples/HashMapTest.hgo 2>&1) && [[ $output == *"9 passed"* ]]; then
  echo "ok   hago test examples/HashMapTest.hgo, Data.HashMap.Strict against Data.Map"
else
  echo "FAIL hago test examples/HashMapTest.hgo gave:"; echo "$output"; failures=1
fi
if output=$("$hago" test examples/ModifiersTest.hgo 2>&1) && [[ $output == *"6 passed"* ]]; then
  echo "ok   hago test examples/ModifiersTest.hgo, Positive, NonNegative, NonZero, NonEmptyList and .||."
else
  echo "FAIL hago test examples/ModifiersTest.hgo gave:"; echo "$output"; failures=1
fi
if output=$("$hago" test examples/ModelTest.hgo 2>&1) && [[ $output == *"7 passed"* ]]; then
  echo "ok   hago test examples/ModelTest.hgo, models explored whole"
else
  echo "FAIL hago test examples/ModelTest.hgo gave:"; echo "$output"; failures=1
fi
if output=$("$hago" test examples/JournalTest.hgo 2>&1) && [[ $output == *"2 passed"* ]]; then
  echo "ok   hago test examples/JournalTest.hgo, a disk in memory that gets full"
else
  echo "FAIL hago test examples/JournalTest.hgo gave:"; echo "$output"; failures=1
fi

# hago lsp: a session of an editor, and the VS Code extension, in node if there is one
if output=$(timeout 120 python3 editors/test/session.py "$hago" 2>&1); then
  echo "ok   hago lsp: $output"
else
  echo "FAIL hago lsp, in editors/test/session.py:"; echo "$output"; failures=1
fi
if ! command -v node >/dev/null; then
  echo "     without node, editors/vscode is not tried"
elif mkdir -p "$out/vscode" && output=$(timeout 120 node editors/test/extension.js "$hago" "$(realpath "$out/vscode")" 2>&1); then
  echo "ok   editors/vscode: $output"
else
  echo "FAIL editors/vscode, in editors/test/extension.js:"; echo "$output"; failures=1
fi

# hago verify: verify/broken's errors, of every file at once and each once;
# and verify/good is laid out, checked, tested and built, saying little
cp -R verify "$out/verify"
status=0
actual=$(cd "$out/verify/broken" && "$hago" verify 2>&1) || status=$?
if [ $status == 1 ] && [ "$actual" == "$(cat verify/broken.out)" ]; then
  echo "ok   hago verify says what is wrong in every file at once"
else
  echo "FAIL hago verify in verify/broken exited with $status and gave:"; diff <(echo "$actual") verify/broken.out || true; failures=1
fi
if actual=$(cd "$out/verify/good" && "$hago" verify -o count 2>&1 && ./count && "$hago" verify Count.hgo 2>&1) && [ "$actual" == $'laid out Count.hgo\nchecked 3 files\n2 passed\nbuilt count\n42\nchecked 1 file\nno tests' ]; then
  echo "ok   hago verify lays out, checks, tests and builds"
else
  echo "FAIL hago verify in verify/good gave:"; echo "$actual"; failures=1
fi

# an executable is kept while all that it is made from is the same: its
# modules, the files it embeds, and what the environment says
mkdir -p "$out/kept"
kept() {
  output=$(cd "$out/kept" && HAGO_CACHE="$out/kept/cache" "$@" 2>&1) || true
  echo "$output, $(find "$out/kept/cache/programs" -type f | wc -l) kept"
}
printf 'module Main where\n\nimport Word\n\nforeign import go embed "text.txt" text :: String\n\nmain :: IO ()\nmain = putStrLn (word ++ text)\n' > "$out/kept/Main.hgo"
printf 'module Word where\n\nword :: String\nword = "one "\n' > "$out/kept/Word.hgo"
printf 'a' > "$out/kept/text.txt"
actual=$(kept "$hago" run Main.hgo; kept "$hago" run Main.hgo
  sed -i.bak 's/one/two/' "$out/kept/Word.hgo"; kept "$hago" run Main.hgo
  printf 'b' > "$out/kept/text.txt"; kept "$hago" run Main.hgo
  kept env HAGO_OPTIMISE=0 "$hago" run Main.hgo
  mv "$out/kept/Word.hgo.bak" "$out/kept/Word.hgo"; printf 'a' > "$out/kept/text.txt"; kept "$hago" run Main.hgo)
if [ "$actual" == $'one a, 1 kept\none a, 1 kept\ntwo a, 2 kept\ntwo b, 3 kept\ntwo b, 4 kept\none a, 4 kept' ]; then
  echo "ok   an executable is kept while nothing it is made from changes"
else
  echo "FAIL the executables kept:"; echo "$actual"; failures=1
fi

# a change inside a function leaves alone what the cache has of the modules
# above; one of what a module gives, if only by a type that nobody wrote, has
# them checked again, also those that import it through another
mkdir -p "$out/above"
above() {
  output=$(cd "$out/above" && HAGO_CACHE="$out/above/cache" "$hago" run Main.hgo 2>&1 | head -1) || true
  echo "$output, Main $(find "$out/above/cache" -name 'Main-*.hgi' | wc -l) Middle $(find "$out/above/cache" -name 'Middle-*.hgi' | wc -l)"
}
printf 'module Main where\n\nimport Middle\n\nmain :: IO ()\nmain = print (size box + 1)\n' > "$out/above/Main.hgo"
printf 'module Middle (box, size) where\n\nimport Base\n\nbox :: Box\nbox = Box 3\n' > "$out/above/Middle.hgo"
printf 'module Base where\n\ndata Box = Box Int\n\nsize (Box n) = n * 2\n' > "$out/above/Base.hgo"
actual=$(above
  sed -i.bak 's/n \* 2/n * 5/' "$out/above/Base.hgo"; above
  sed -i.bak 's/n \* 5/show n/' "$out/above/Base.hgo"; above
  sed -i.bak 's/show n/n * 7/' "$out/above/Base.hgo"; above)
if [ "$actual" == $'7, Main 1 Middle 1\n16, Main 1 Middle 1\nMain.hgo:6:26: in main: no instance for Num String, Main 1 Middle 2\n22, Main 1 Middle 2' ]; then
  echo "ok   a module is checked again when what it imports gives something else, and only then"
else
  echo "FAIL the modules above one that changes:"; echo "$actual"; failures=1
fi

# what the cache has of a module, cut short, with a byte that is another, or
# empty, is as if it were not there
for damage in 'head -c 300 "$f" > "$f.new"' '{ head -c 200 "$f"; printf "\377\376"; tail -c +203 "$f"; } > "$f.new"' ': > "$f.new"'; do
  find "$out/above/cache" -name '*.hgi' | while read -r f; do eval "$damage"; mv "$f.new" "$f"; done
  rm -rf "$out/above/cache/programs"
  above
done > "$out/above/damaged"
if [ "$(cut -d, -f1 "$out/above/damaged" | tr '\n' ' ')" == "22 22 22 " ]; then
  echo "ok   what is damaged in the cache is made again"
else
  echo "FAIL with a damaged cache:"; cat "$out/above/damaged"; failures=1
fi

# hago api: a module of the library, one of the program, a name with its
# module and one without, one that its module takes from the Prelude, and one
# that is nowhere
status=0
actual=$(cd verify/good && "$hago" api Data.Tuple Count Data.Function.on swapMVar Data.Char.isDigit Nowhere 2>&1) || status=$?
if [ $status == 1 ] && [ "$actual" == "$(cat verify/api.out)" ]; then
  echo "ok   hago api says what modules export and where names are"
else
  echo "FAIL hago api exited with $status and gave:"; diff <(echo "$actual") verify/api.out || true; failures=1
fi

rejected() {
  f=$1
  expected=$(sed -n 's/^-- expects: //p' "$f")
  if output=$("$hago" build "$f" -o "$out/rejected-$(basename "$f" .hgo).go" 2>&1); then
    echo "FAIL $f compiled, and it shouldn't"
  elif grep -qF "$expected" <<<"$output"; then
    echo "ok   $f is rejected: $expected"
  else
    echo "FAIL $f is rejected, but not for the expected reason:"; echo "$output"
  fi
}
export -f rejected
each rejected rejected/*.hgo || true

# every example compiled without optimising (HAGO_OPTIMISE=0) prints the
# same, or fails: optimising may leave out a computation that fails, or a
# stack that overflows, but never changes a value or adds a failure
unoptimised() {
  name=$1
  dir="$out/O0-$name"
  mkdir -p "$dir"
  HAGO_OPTIMISE=0 "$hago" build "examples/$name.hgo" -o "$dir/main.go" >/dev/null 2>"$dir/err" || { echo "FAIL examples/$name.hgo doesn't compile without optimising:"; head -5 "$dir/err"; return; }
  (cd "$dir" && go build -o prog main.go) >"$dir/err" 2>&1 || { echo "FAIL examples/$name.hgo without optimising is Go that Go refuses:"; head -5 "$dir/err"; return; }
  if actual=$(cd "$dir" && timeout 60 ./prog 2>&1) && [ "$actual" != "$(cat "examples/$name.out")" ]; then
    echo "FAIL examples/$name.hgo prints something else without optimising:"; diff <(echo "$actual") "examples/$name.out" | head -10
  fi
}
export -f unoptimised
each unoptimised $examples && echo "ok   the examples print the same without optimising"

[ "$fuzz" == no ] || { random_programs; random_calls; }

exit $failures
