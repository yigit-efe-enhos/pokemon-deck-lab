#!/bin/sh
ui_dir=$(CDPATH= cd -P "$(dirname "$0")" && pwd) || exit 1
exec sh "$ui_dir/../open-ui.sh" "$ui_dir"
