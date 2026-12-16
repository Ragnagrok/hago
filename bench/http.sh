#!/usr/bin/env bash
# Requests per second of a server of Network.HTTP.Server and of the same one
# in Go, over the loopback with 64 connections: the median of RUNS (5) runs of
# two seconds, interleaved. The Go one is measured with the collector as Go has it and
# with GOGC=800, which is about what a Hago program sets for itself when it
# keeps little memory.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
pids=()
trap 'kill "${pids[@]}" 2>/dev/null; wait; rm -rf "$work"' EXIT
hago=${1:-$(cabal list-bin -v0 exe:hago)}
mkdir "$work/hago"
"$hago" build bench/http-server.hgo -o "$work/hago/main.go"
(cd "$work/hago" && go build -o ../hago-server main.go)
go build -o "$work/go-server" bench/http-server.go
go build -o "$work/load" bench/http-load.go
"$work/hago-server" 127.0.0.1:18081 & pids+=($!)
"$work/go-server" 127.0.0.1:18082 & pids+=($!)
GOGC=800 "$work/go-server" 127.0.0.1:18083 & pids+=($!)
sleep 1
for path in /hello "/tasks?from=7"; do
  for _ in $(seq "${RUNS:-5}"); do
    for port in 18081 18082 18083; do "$work/load" 127.0.0.1:$port "$path" 64 2 >>"$work/$port"; done
  done
  for port in 18081 18082 18083; do
    case $port in 18081) name=Hago ;; 18082) name=Go ;; *) name="Go, GOGC=800" ;; esac
    printf '%-14s %-13s %s requests/s\n' "$path" "$name" "$(sort -n "$work/$port" | sed -n "$(((${RUNS:-5} + 1) / 2))p")"
    rm "$work/$port"
  done
done
