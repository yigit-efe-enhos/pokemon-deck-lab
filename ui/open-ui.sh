#!/bin/sh
# Shared by the workspace and Direction B launchers; PYTHON names one executable.
ui_dir=$1
if [ -n "${PYTHON:-}" ]; then
    set -- "$PYTHON"
else
    set -- python3 /usr/bin/python3 python
fi

for interpreter do
    if PORT=0 "$interpreter" -c '
import runpy, sys
if sys.version_info < (3, 8):
    sys.exit(1)
runpy.run_path(sys.argv[1])
' "$ui_dir/server.py" >/dev/null 2>&1; then
        exec "$interpreter" "$ui_dir/../launch.py" "$ui_dir"
    fi
done
echo "Deck Lab could not run server.py with ${PYTHON:-the available Python interpreters}. Set PYTHON to the path of a working Python 3.8+ executable and run this launcher again." >&2
exit 1
