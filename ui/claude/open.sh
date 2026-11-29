#!/bin/sh
# Serve the Claude proposal on http://127.0.0.1:4717/ and open it.
cd "$(dirname "$0")" || exit 1
(python3 -m http.server 4717 --bind 127.0.0.1 >/dev/null 2>&1 &)
sleep 1
open http://127.0.0.1:4717/
