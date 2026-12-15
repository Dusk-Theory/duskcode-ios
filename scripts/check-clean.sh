#!/bin/sh
# Fail on leftovers that must not come back: agent owner headers in Swift files, image sets
# no Swift file names, and string catalog problems (scripts/check-strings.py).
set -eu
cd "$(dirname "$0")/.."
status=0

# "Owner[:]" so that `grep -r` for the header does not find this script.
if grep -rn --include='*.swift' --exclude-dir=.build 'Owner[:]' App Packages; then
    echo "check-clean: remove the agent owner headers above" >&2
    status=1
fi

# Images are looked up by name (`Image("mark")`, `Glyph("arrow_up")`), so each set's name
# must appear as a string literal in the app.
for set in $(find App/Resources -type d -name '*.imageset' | sort); do
    name=$(basename "$set" .imageset)
    if ! grep -rqF --include='*.swift' "\"$name\"" App; then
        echo "check-clean: $set is not used by any Swift file" >&2
        status=1
    fi
done

python3 -I scripts/check-strings.py || status=1
exit $status
