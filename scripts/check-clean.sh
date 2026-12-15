#!/bin/bash
# Fail on leftovers that must not come back: agent owner headers in Swift files, image sets
# no Swift file names, string catalog problems (scripts/check-strings.py), and files or
# folders past the size rules of docs/structure.md (scripts/structure-map.sh), a stale map in
# that document, and imports against the dependency direction.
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
scripts/structure-map.sh > /dev/null || status=1

# The map in docs/structure.md is the output of `structure-map.sh --doc`, block by block.
doc_map=$(awk '/^## Карта/ { on = 1 } on && /^```text$/ { inside = 1; next } inside && /^```$/ { inside = 0; print ""; next } inside' docs/structure.md | sed '$d')
real_map=$(scripts/structure-map.sh --doc) || status=1
if [ "$doc_map" != "$real_map" ]; then
    echo "check-clean: the map in docs/structure.md differs from scripts/structure-map.sh --doc:" >&2
    diff <(printf '%s\n' "$doc_map") <(printf '%s\n' "$real_map") >&2 || true
    status=1
fi

# Dependencies point one way: the package (DuskCore and DuskShell, sources and tests) imports
# no UI framework and no shell frameworks, and only the built-in shell imports IOSSystem.
if grep -rnE --include='*.swift' '^(@testable )?import (UIKit|SwiftUI|IOSSystem)\b' \
    Packages/DuskCore/Sources/DuskCore Packages/DuskCore/Sources/DuskShell Packages/DuskCore/Tests; then
    echo "check-clean: DuskCore and DuskShell must not import UIKit, SwiftUI or IOSSystem" >&2
    status=1
fi
if grep -rlE --include='*.swift' '^import IOSSystem\b' App | grep -vx 'App/Shell/IOSSystemShell.swift'; then
    echo "check-clean: only App/Shell/IOSSystemShell.swift may import IOSSystem" >&2
    status=1
fi
exit $status
