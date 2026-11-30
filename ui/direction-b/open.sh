#!/bin/sh
# Start the Deck Lab workspace (Racket engine bridge) on http://127.0.0.1:4720/ and open it.
cd "$(dirname "$0")" || exit 1
if ! curl -s -o /dev/null http://127.0.0.1:4720/; then
  (python3 server.py >/dev/null 2>&1 &)
  for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null http://127.0.0.1:4720/ && break; sleep 0.5; done
fi
open http://127.0.0.1:4720/
