#!/bin/bash
# Fetch the parts of a-Shell (github.com/holzschu/a-shell, BSD-3-Clause) that the built-in
# shell bundles besides its frameworks (scripts/build-native.sh, component ashell):
#
#   Packages/IOSSystem/AShell/build/Perl   perl's library, as a-Shell ships it (PERL5LIB),
#                                          without documentation, TeX Live, CPAN and the
#                                          Unicode test and source tables
#   Packages/IOSSystem/AShell/build/man    the manual pages of the commands the app lists
#   Packages/IOSSystem/AShell/build/mk     bmake's system makefiles (sys.mk; MAKESYSPATH)
#
# The scripts a-Shell keeps in Resources/bin (pkg, ssh-copy-id, perl's tools) are committed
# in Packages/IOSSystem/AShell/bin, so a change to them shows in review. The app's build
# phase scripts/ashell/install-ashell.sh copies all of it into the app.
#
# The source is one pinned commit of a-Shell, fetched with git: the commit id pins every
# file's content (git checks each object against its id). Any other commit stops the build.
#
#   scripts/build-ashell.sh           fetch, or do nothing when the output is up to date
#   scripts/build-ashell.sh --force   fetch again
set -euo pipefail

ASHELL_REPO=https://github.com/holzschu/a-shell.git
ASHELL_COMMIT=deb8ab856bed3a4d26fc7461de40718b631582cb # master, 2026-12-15

# The pages a-Shell has for the commands of commandDictionary.plist and its scripts.
MAN_PAGES="man1/apropos.1 man1/awk.1 man1/basename.1 man1/cat.1 man1/chflags.1 man1/chmod.1
man1/cksum.1 man1/compress.1 man1/cp.1 man1/curl.1 man1/dash.1 man1/date.1 man1/dig.1
man1/dirname.1 man1/du.1 man1/echo.1 man1/ed.1 man1/egrep.1 man1/env.1 man1/fgrep.1
man1/find.1 man1/grep.1 man1/gunzip.1 man1/gzip.1 man1/head.1 man1/host.1 man1/jq.1
man1/less.1 man1/link.1 man1/ln.1 man1/ls.1 man1/make.1 man1/man.1 man1/man.options.1
man1/mandoc.1 man1/md5.1 man1/mkdir.1 man1/more.1 man1/mv.1 man1/nc.1 man1/nslookup.1
man1/printenv.1 man1/pwd.1 man1/readlink.1 man1/realpath.1 man1/rm.1 man1/rmdir.1
man1/sed.1 man1/sort.1 man1/ssh-copy-id.1 man1/stat.1 man1/sum.1 man1/tail.1 man1/tee.1
man1/telnet.1 man1/touch.1 man1/tr.1 man1/true.1 man1/uname.1 man1/uncompress.1
man1/uniq.1 man1/unlink.1 man1/wc.1 man1/whatis.1 man1/whoami.1 man1/xargs.1
man5/man.conf.5 man5/mandoc.db.5 man5/tar.5 man7/eqn.7 man7/man.7 man7/mandoc_char.7
man7/mdoc.7 man7/roff.7 man7/tbl.7 man8/ifconfig.8 man8/mandocdb.8 man8/ping.8 man8/ping6.8"

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
OUT=$ROOT/Packages/IOSSystem/AShell/build
STAMP="$ASHELL_COMMIT $(shasum -a 256 "$0" | cut -d' ' -f1)"

log() { printf '==> %s\n' "$*" >&2; }
die() {
    printf 'build-ashell: %s\n' "$*" >&2
    exit 1
}

if [ "${1:-}" != --force ] && [ -f "$OUT/.stamp" ] && [ "$(cat "$OUT/.stamp")" = "$STAMP" ]; then
    log "a-Shell resources are up to date ($OUT)"
    exit 0
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/duskcode-ashell.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
log "Fetching a-Shell $ASHELL_COMMIT"
git -C "$WORK" init -q repo
repo=$WORK/repo
git -C "$repo" remote add origin "$ASHELL_REPO"
# Every object fetched, also the blobs the checkout fetches later, is checked.
git -C "$repo" config fetch.fsckObjects true
git -C "$repo" -c protocol.version=2 fetch -q --depth 1 --filter=blob:none origin "$ASHELL_COMMIT"
[ "$(git -C "$repo" rev-parse 'FETCH_HEAD^{commit}')" = "$ASHELL_COMMIT" ] || die "fetched another commit"
git -C "$repo" sparse-checkout set --no-cone '/Resources/Perl/' '/Resources/usr/share/mk/' \
    $(printf '/man/%s\n' $MAN_PAGES)
git -C "$repo" -c advice.detachedHead=false checkout -q "$ASHELL_COMMIT"

rm -rf "$OUT.tmp"
mkdir -p "$OUT.tmp/man"
cp -R "$repo/Resources/Perl" "$OUT.tmp/Perl"
cp -R "$repo/Resources/usr/share/mk" "$OUT.tmp/mk"
(
    cd "$OUT.tmp/Perl"
    find . -name '*.pod' -delete
    rm -rf pod TeXLive CPAN CPAN.pm unicore/TestProp.pl unicore/auxiliary unicore/NamesList.txt
    find . -type d -empty -delete
)
for page in $MAN_PAGES; do
    [ -f "$repo/man/$page" ] || die "missing man/$page"
    mkdir -p "$OUT.tmp/man/$(dirname "$page")"
    cp "$repo/man/$page" "$OUT.tmp/man/$page"
done
[ -f "$OUT.tmp/Perl/strict.pm" ] && [ -f "$OUT.tmp/Perl/Config.pm" ] || die "perl's library is incomplete"
[ -f "$OUT.tmp/mk/sys.mk" ] || die "bmake's sys.mk is missing"
rm -rf "$OUT"
mv "$OUT.tmp" "$OUT"
echo "$STAMP" >"$OUT/.stamp"
log "a-Shell resources are in $OUT ($(du -sh "$OUT" | cut -f1))"
