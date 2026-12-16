#!/bin/bash
# Xcode build phase of the DuskCode target (project.yml): lays out a-Shell's files in the app
# where a-Shell has them, so that its scripts and `pkg` packages find them through $APPDIR.
#
#   <App>.app/bin/    a-Shell's scripts (Packages/IOSSystem/AShell/bin: pkg, ssh-copy-id,
#                     perl's tools), the app's own (scripts/ashell/bin: sshpass) and an
#                     empty file per command of commandDictionary.plist:
#                     dash looks commands up in PATH, and ios_system runs the command named
#                     like an empty file it is given
#   <App>.app/Perl/   perl's library (PERL5LIB), from scripts/build-ashell.sh
#   <App>.app/man/    the manual pages (MANPATH), from scripts/build-ashell.sh
#   <App>.app/share/mk/  bmake's system makefiles (MAKESYSPATH), from scripts/build-ashell.sh
set -euo pipefail

ashell=$SRCROOT/Packages/IOSSystem/AShell
if [ ! -f "$ashell/build/.stamp" ]; then
    echo "error: a-Shell's resources are missing: run scripts/build-ashell.sh" >&2
    exit 1
fi
app=$TARGET_BUILD_DIR/$WRAPPER_NAME

rm -rf "$app/bin"
mkdir -p "$app/bin"
/usr/libexec/PlistBuddy -c Print "$SRCROOT/App/Resources/commandDictionary.plist" |
    sed -n 's/^    \([^ =]*\) = Array {$/\1/p' |
    while read -r name; do
        case $name in
            */* | .* | '') echo "error: unexpected command name '$name'" >&2 && exit 1 ;;
        esac
        : >"$app/bin/$name"
    done
for script in "$ashell"/bin/* "$SRCROOT"/scripts/ashell/bin/*; do
    install -m 755 "$script" "$app/bin/"
done
rsync -a --delete "$ashell/build/Perl/" "$app/Perl/"
rsync -a --delete "$ashell/build/man/" "$app/man/"
rsync -a --delete "$ashell/build/mk/" "$app/share/mk/"
