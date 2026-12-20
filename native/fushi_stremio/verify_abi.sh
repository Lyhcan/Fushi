#!/usr/bin/env bash
set -euo pipefail
symbols=$("${2:-nm}" -D --defined-only "$1")
for sym in fs_open fs_call fs_free fs_cancel fs_close; do
  grep -Eq "[[:space:]]$sym$" <<<"$symbols"
done
wc -c "$1"
