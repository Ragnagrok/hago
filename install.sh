#!/bin/sh
# Installs Hago, or its newest version over the one there is:
#
#   curl -fsSL https://hago.ragnagrok.com/install.sh | sh
#
# It goes in ~/.hago, or in HAGO_HOME: bin/hago, and go/ with a Go of its own if
# there is none in the PATH, or one older than 1.27. Nothing else is touched but
# ~/.local/bin, which gets a link if it is in the PATH. To take it out, delete both.
# HAGO_VERSION=v0.1.0 installs that version.
set -eu

home=${HAGO_HOME:-$HOME/.hago}
version=${HAGO_VERSION:-latest}
from=${HAGO_FROM:-https://github.com/Ragnagrok/hago/releases}

fail() { echo "hago: $*" >&2; exit 1; }
fetch() { curl -fsSL --retry 3 -o "$2" "$1" || fail "could not download $1"; }
sum() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

main() {
  case $(uname -s) in
    Linux) os=linux ;;
    Darwin) os=darwin ;;
    *) fail "there is no binary for $(uname -s): see github.com/Ragnagrok/hago to build it" ;;
  esac
  case $(uname -m) in
    x86_64 | amd64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) fail "there is no binary for $(uname -m): see github.com/Ragnagrok/hago to build it" ;;
  esac
  command -v curl >/dev/null || fail "curl is needed"

  mkdir -p "$home/bin"
  # beside where it goes, so that putting it in its place is one step
  work=$(mktemp -d "$home/new.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  trap 'exit 1' INT TERM

  if [ "$version" = latest ]; then at=$from/latest/download; else at=$from/download/$version; fi
  file=hago-$os-$arch.tar.gz
  echo "Downloading $file"
  fetch "$at/$file" "$work/$file"
  fetch "$at/checksums.txt" "$work/checksums.txt"
  wanted=$(grep " $file\$" "$work/checksums.txt" | cut -d' ' -f1)
  [ -n "$wanted" ] && [ "$(sum "$work/$file")" = "$wanted" ] || fail "$file is not what the release says it is"
  tar -xzf "$work/$file" -C "$work"
  mv -f "$work/hago" "$home/bin/hago"

  if good_go; then
    # one that an earlier installation left, and is not needed now, would go
    # first. Another go/, as the one of GOPATH, is not of this script
    if [ -f "$home/go/of-hago" ]; then rm -rf "$home/go"; fi
  elif ! [ -x "$home/go/bin/go" ]; then
    go=$(curl -fsSL "https://go.dev/VERSION?m=text" | head -n 1)
    file=$go.$os-$arch.tar.gz
    echo "Downloading $go, as there is no Go 1.27 or later in the PATH"
    fetch "https://dl.google.com/go/$file" "$work/$file"
    fetch "https://dl.google.com/go/$file.sha256" "$work/go.sha256"
    [ "$(sum "$work/$file")" = "$(cut -d' ' -f1 "$work/go.sha256")" ] || fail "$file is not what go.dev says it is"
    tar -xzf "$work/$file" -C "$work"
    [ ! -e "$home/go" ] || fail "$home/go is in the way of a Go for hago: install Go 1.27, or choose another HAGO_HOME"
    touch "$work/go/of-hago"
    mv "$work/go" "$home/go"
  fi

  "$home/bin/hago" version
  case :$PATH: in
    *":$home/bin:"*) ;;
    *":$HOME/.local/bin:"*)
      mkdir -p "$HOME/.local/bin"
      if [ -e "$HOME/.local/bin/hago" ] && ! [ -L "$HOME/.local/bin/hago" ]; then
        echo "There is another hago in $HOME/.local/bin, which was left as it is; this one is $home/bin/hago"
      else
        ln -sf "$home/bin/hago" "$HOME/.local/bin/hago"
      fi ;;
    *)
      echo
      echo "To have hago in the PATH, add this to your shell's configuration:"
      echo "  export PATH=\"$home/bin:\$PATH\"" ;;
  esac
}

# whether the Go of the PATH, if there is one, is 1.27 or later
good_go() {
  minor=$(go env GOVERSION 2>/dev/null | sed -n 's/^go1\.\([0-9]*\).*/\1/p')
  [ -n "$minor" ] && [ "$minor" -ge 27 ]
}

# all of it is read before anything is done, if the download is cut
main
