#!/bin/sh
# PYTHON names one executable when a specific interpreter is needed.
ui_dir=$(CDPATH= cd -P "$(dirname "$0")" && pwd) || exit 1
if [ -n "${PYTHON:-}" ]; then
    set -- "$PYTHON"
else
    set -- python3 /usr/bin/python3 python
fi

can_run_server() {
    PORT=0 "$1" -c '
import runpy, sys
if sys.version_info < (3, 8):
    sys.exit(1)
runpy.run_path(sys.argv[1])
' "$ui_dir/server.py"
}

for interpreter do
    # A broken interpreter can also cause the shell itself to print a signal diagnostic.
    if can_run_server "$interpreter" >/dev/null 2>&1; then
        exec "$interpreter" "$ui_dir/../launch.py" "$ui_dir"
    fi
done
echo "Deck Lab could not run server.py with ${PYTHON:-the available Python interpreters}. Set PYTHON to the path of a working Python 3.8+ executable and run this launcher again." >&2
exit 1
