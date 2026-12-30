#!/usr/bin/env bash
# Tries this system's installer with an archive of a release that is not made
# yet: tools/tryinstall.sh hago-linux-amd64.tar.gz. It serves the file as the release
# would, installs in HAGO_HOME, a new directory, with no Go in the PATH, and compiles a
# program with what was installed.
set -euo pipefail
archive=$(realpath "$1")
here=$(cd "$(dirname "$0")/.." && pwd)
: "${HAGO_HOME:?a new directory to install in}"
[ ! -e "$HAGO_HOME" ] || { echo "$HAGO_HOME is there already" >&2; exit 1; }
dir=$(mktemp -d)
trap 'kill "$server" 2>/dev/null || true; rm -rf "$dir"' EXIT
mkdir -p "$dir/served/download/try" "$dir/bin"
cp "$archive" "$dir/served/download/try/"
(cd "$dir/served/download/try" && { sha256sum hago-* 2>/dev/null || shasum -a 256 hago-*; } | sed 's/ \*/  /' >checksums.txt)
port=${PORT:-18765}
python=$(command -v python3 || command -v python)
"$python" -m http.server "$port" --bind 127.0.0.1 --directory "$dir/served" >/dev/null 2>&1 &
server=$!
for _ in $(seq 50); do curl -fs "http://127.0.0.1:$port/" >/dev/null && break; sleep 0.2; done
export HAGO_FROM=http://127.0.0.1:$port HAGO_VERSION=try

# the PATH without Go: a directory that has one, which may be /usr/bin, is taken
# with links to all else
IFS=: read -ra all <<<"$PATH"
path= n=0
for d in "${all[@]}"; do
  if [ -e "$d/go.exe" ]; then continue; fi
  if [ -e "$d/go" ]; then
    n=$((n + 1)); mkdir "$dir/bin/$n"
    find "$d/" -mindepth 1 -maxdepth 1 ! -name go ! -name gofmt -exec ln -s {} "$dir/bin/$n/" ';'
    d=$dir/bin/$n
  fi
  path=$path${path:+:}$d
done

case $(uname -s) in
  Linux | Darwin) PATH=$path sh "$here/install.sh" ;;
  *) PATH=$path powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$here/install.ps1")" ;;
esac
installed=$(ls "$HAGO_HOME"/bin/hago*)
PATH=$path "$here/tools/smoke.sh" "$installed"
