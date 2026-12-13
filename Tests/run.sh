#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
root="$PWD"
tmp=$(mktemp -d)
trap 'if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || true; fi; rm -rf "$tmp"' EXIT
(cd ../ollupi && go build -o "$tmp/fixture" "$root/Tests/gateway.go")
"$tmp/fixture" &
pid=$!
sleep 0.5
kill -0 "$pid"
cd OllupiProtocol
OLLUPI_FIXTURE=1 swift test
