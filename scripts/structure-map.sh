#!/bin/sh
# Print the source map: every folder with the number of Swift files in it and its largest
# one. Exit 1 when the tree breaks a size rule of docs/structure.md:
#   - an App Swift file over 400 lines,
#   - a Swift file in any package's Sources over 800 lines,
#   - a folder with more than 12 Swift files of its own.
# --doc prints the map as docs/structure.md shows it (folders and file counts only, so
# ordinary edits do not make the document stale); check-clean compares the two.
set -eu
cd "$(dirname "$0")/.."

doc=0
[ "${1:-}" = --doc ] && doc=1

app_lines=400
core_lines=800
folder_files=12
tab=$(printf '\t')
# App and every package's source and test targets, found rather than listed, so a new
# target is checked from its first commit.
roots="App $(find Packages -mindepth 3 -maxdepth 3 -type d \( -path 'Packages/*/Sources/*' -o -path 'Packages/*/Tests/*' \) | LC_ALL=C sort | tr '\n' ' ')"
for root in $roots; do
    [ -d "$root" ] || { echo "structure-map: no folder $root" >&2; exit 1; }
done
[ "$(echo "$roots" | wc -w)" -gt 1 ] || { echo "structure-map: no package targets under Packages/" >&2; exit 1; }

list=$(mktemp)
trap 'rm -f "$list" "$list.bad"' EXIT

# One "<lines>\t<path>" per Swift file.
for root in $roots; do
    find "$root" -name .build -prune -o -type f -name '*.swift' -print
done | LC_ALL=C sort | while IFS= read -r file; do
    printf '%s\t%s\n' "$(wc -l < "$file" | tr -d ' ')" "$file"
done > "$list"

# The tree under one root: "  Name/   <files>  <largest file> (<lines>)". A folder that holds
# only folders shows 0 files.
print_map() {
    awk -F '\t' -v root="$1" '
        index($2, root "/") == 1 {
            rel = substr($2, length(root) + 2)
            n = split(rel, part, "/")
            dir = ""
            for (i = 1; i < n; i++) dir = dir (i > 1 ? "/" : "") part[i]
            files[dir]++
            if ($1 + 0 > lines[dir] + 0) { lines[dir] = $1; largest[dir] = part[n] }
            for (d = dir; d != ""; d = parent(d)) seen[d] = 1
            seen[""] = 1
        }
        function parent(d,    i) {
            for (i = length(d); i > 0 && substr(d, i, 1) != "/"; i--) {}
            return i > 0 ? substr(d, 1, i - 1) : ""
        }
        END {
            # Sort key: "/" as \001, so a folder comes right before its subfolders.
            for (d in seen) {
                key = d; gsub("/", "\001", key)
                printf "%s\t%s\t%d\t%s\t%s\n", key, d, files[d], largest[d], lines[d]
            }
        }
    ' "$list" | LC_ALL=C sort -t "$tab" -k1,1 | awk -F '\t' -v root="$1" -v doc="$doc" '
        {
            depth = $2 == "" ? 0 : split($2, part, "/")
            name = (depth == 0 ? root : part[depth]) "/"
            label = sprintf("%" (2 * depth) "s%s", "", name)
            if (doc || $3 == 0) printf "%-40s %3d\n", label, $3
            else printf "%-40s %3d  %s (%d)\n", label, $3, $4, $5
        }
    '
}

first=1
for root in $roots; do
    [ "$first" = 1 ] || echo
    first=0
    print_map "$root"
done

awk -F '\t' -v app="$app_lines" -v core="$core_lines" -v most="$folder_files" '
    {
        if (index($2, "App/") == 1 && $1 + 0 > app)
            printf "structure-map: %s has %d lines, an App file may have %d\n", $2, $1, app
        if ($2 ~ /^Packages\/[^\/]+\/Sources\// && $1 + 0 > core)
            printf "structure-map: %s has %d lines, a core file may have %d\n", $2, $1, core
        dir = $2; sub("/[^/]*$", "", dir)
        files[dir]++
    }
    END {
        for (d in files) if (files[d] > most)
            printf "structure-map: %s holds %d Swift files, a folder may hold %d\n", d, files[d], most
    }
' "$list" > "$list.bad"

if [ -s "$list.bad" ]; then
    cat "$list.bad" >&2
    exit 1
fi
