#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
build=$(mktemp -d)
trap 'rm -rf -- "$build"' EXIT
fpc -Fu"$root/src" -Fu"$root/externals/pasdblstrutils/src" -Fi"$root/src" -FU"$build" -FE"$build" "$root/tools/gusllsp.dpr"
node "$root/tests/lsp/protocol.mjs" "$build/gusllsp"
