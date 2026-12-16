#!/bin/bash
# Build the native frameworks of the built-in shell from verified sources.
#
#   scripts/build-native.sh           build, or do nothing when the output is up to date
#   scripts/build-native.sh --force   build again even when it is up to date
#   scripts/build-native.sh --only openssh,curl
#                                     rebuild only these components (iossystem, dash, ashell,
#                                     openssl, libssh2, curl, tar, openssh, lua, vim) and replace their
#                                     frameworks; needs a full build in the same work
#                                     directory first, and the next plain run builds all
#
# Output: Packages/IOSSystem/Frameworks/*.xcframework (git-ignored), each with an iOS device
# slice (arm64) and a simulator slice (arm64, x86_64), and a PrivacyInfo.xcprivacy in every
# framework; Packages/IOSSystem/Frameworks/share, the vim runtime and the terminfo database
# that the app bundles. Packages/IOSSystem/NATIVE.md lists the components, their sources and their
# known vulnerabilities.
#
# What happens:
#   - sources are downloaded over HTTPS into the work directory and checked against the
#     SHA-256 pinned below and, where upstream signs them, against the pinned PGP key in
#     scripts/native/keys; any mismatch stops the build;
#   - OpenSSL, libssh2, libcurl and libarchive are built as static libraries; OpenSSL and
#     libssh2 become the openssl and libssh2 frameworks, the curl tool and bsdtar become the
#     curl_ios and tar frameworks that ios_system loads by name (commandDictionary.plist);
#   - ios_system and its files, shell (with the wasm3 interpreter), text and awk frameworks
#     are built from a pinned ios_system commit, and dash (dash..dashE) from a pinned dash_iOS
#     commit against it, each with the patches in scripts/native/patches;
#   - a-Shell's other command frameworks (network_ios, lg2, jq, make, mandoc, bc, unrar,
#     perl) are the release binaries a-Shell pins, with a privacy manifest added and, where
#     upstream has none, an arm64 simulator slice made from the device slice;
#   - the OpenSSH clients (ssh, scp, sftp, ssh-keygen), luac, vim and xxd become one
#     framework each, entered through scripts/native/ios_program.c: every run starts from
#     fresh data, and nothing can start a local program (scripts/native/ios_program.h);
#   - the Lua interpreter becomes the lua framework (scripts/native/lua): no shell, no
#     popen, no dynamic C modules;
#   - vim reaches its terminal through the command's streams (scripts/native/vim) and comes
#     with a trimmed runtime and the terminfo entries of common terminals;
#   - the curl tool's object files are checked for mutable state that is not thread-local;
#   - the curl tool reads no default .curlrc, only a file given with -K/--config;
#   - every framework binary is scanned for required-reason APIs, and the build fails when
#     its manifest does not declare one it uses or the scan itself fails.
#
# Environment:
#   DUSK_NATIVE_WORK   work directory (default: $TMPDIR/duskcode-native); never the repo
#   DUSK_NATIVE_SIGN   optional codesign identity; signs each xcframework (see NATIVE.md)
#
# Needs Xcode, CMake, Perl and GnuPG (`brew install cmake gnupg`).
set -euo pipefail

# --- Pinned inputs -------------------------------------------------------------------------

MIN_IOS=17.0

OPENSSL_VERSION=3.5.10
OPENSSL_URL=https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz
OPENSSL_SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
OPENSSL_KEY=openssl.asc
OPENSSL_FPR=B146647E45A7B33947AB226B2A2C87D161692D40

# libssh2 1.11.1 is the latest release and carries known CVEs that are fixed only on
# master, so the build uses a pinned master commit (NATIVE.md). The snapshot is not
# PGP-signed; the commit is signed on GitHub and the archive hash is pinned.
LIBSSH2_COMMIT=62acd79952013163f79871eaa83271a135468b08
LIBSSH2_VERSION=1.11.2
LIBSSH2_URL=https://github.com/libssh2/libssh2/archive/$LIBSSH2_COMMIT.tar.gz
LIBSSH2_SHA256=7c2848735a1ef479d1489c887c419595ae200f3a027fbc343d59a45fd3baab04

CURL_VERSION=8.24.0
CURL_URL=https://curl.se/download/curl-$CURL_VERSION.tar.xz
CURL_SHA256=fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174
CURL_KEY=curl-daniel-stenberg.asc
CURL_FPR=27EDEAF22F3ABCEB50DB9A125CC908FDB71E12C2

LIBARCHIVE_VERSION=3.8.11
LIBARCHIVE_URL=https://github.com/libarchive/libarchive/releases/download/v$LIBARCHIVE_VERSION/libarchive-$LIBARCHIVE_VERSION.tar.xz
LIBARCHIVE_SHA256=a3dc0872b1b39da34dc18ef1b944f0f11ffd37425d70ae04be679279f1cf43d2
LIBARCHIVE_KEY=libarchive-martin-matuska.asc
LIBARCHIVE_FPR=659C84C0E23EA1FA97E0B58CC040B508D63D2B36

OPENSSH_VERSION=10.6p2
OPENSSH_URL=https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-$OPENSSH_VERSION.tar.gz
OPENSSH_SHA256=9ae44872090cf2f06b3cf9ff147e7f16f309671340763ed2f99248398ae29d5b
OPENSSH_KEY=openssh-damien-miller.asc
OPENSSH_FPR=7168B983815A5EEF59A4ADFD2A3F414E736060BA

# Lua does not sign its releases; lua.org publishes the SHA-256 of each archive, and the
# sources in this one are identical to the v5.4.9 tag of github.com/lua/lua.
LUA_VERSION=5.4.9
LUA_URL=https://www.lua.org/ftp/lua-$LUA_VERSION.tar.gz
LUA_SHA256=2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6

# vim and xxd from the signed upstream tag (GitHub reports the signature of tag object
# 08e0c193d1c9 as verified); GitHub's archive of the tag is pinned by hash. The tag's commit
# time is the build date that vim reports, so the build is reproducible.
VIM_VERSION=9.2.1523
VIM_URL=https://github.com/vim/vim/archive/refs/tags/v$VIM_VERSION.tar.gz
VIM_SHA256=2a207975b99147ef7f0d40bf149cea582d10359b8caf9551dde3889760e048cf
VIM_SOURCE_DATE_EPOCH=1797283871 # 2026-12-14T21:31:11Z, commit 70af076f9522

# The terminal descriptions that vim reads (TERMINFO), compiled from ncurses' terminfo.src.
NCURSES_VERSION=6.6
NCURSES_URL=https://ftp.gnu.org/gnu/ncurses/ncurses-$NCURSES_VERSION.tar.gz
NCURSES_SHA256=355b4cbbed880b0381a04c46617b7656e362585d52e9cf84a67e2009b749ff11
NCURSES_KEY=ncurses-thomas-dickey.asc
NCURSES_FPR=19882D92DDA4C400C22C0D56CC2AF4472167BE03
TERMINALS="xterm-256color xterm xterm-color screen-256color screen tmux-256color tmux vt100 vt220 ansi linux dumb"

# ios_system and its command frameworks from source: the current main branch, which a-Shell
# ships (its xcfs/frameworks.json pins a preview build of it) and which dash_iOS builds
# against. The 3.0.6 release is three years older and lacks the API dash needs to pass its
# environment on. wasm3 is ios_system's submodule (the wasm3 command of the shell
# framework); dash_iOS's helper scripts come from automake. GitHub's archives of a commit are
# pinned by hash; none of these is signed upstream.
IOS_SYSTEM_COMMIT=14db4f1ad30a6ef80ef0131aaaea5b58b1e67bd4 # main, 2026-12-15
IOS_SYSTEM_URL=https://codeload.github.com/holzschu/ios_system/tar.gz/$IOS_SYSTEM_COMMIT
IOS_SYSTEM_SHA256=508d10f6c064d0ef9d801590a95f836dd31939c4f9292b2b69ddd3d918c123bc
WASM3_COMMIT=0e791b31dd4335cc8928bec6a74a9c39edcdefad # ios_system's submodule
WASM3_URL=https://codeload.github.com/holzschu/wasm3/tar.gz/$WASM3_COMMIT
WASM3_SHA256=d10f8ab177f4968d05fe180f8968e83e231e7e3cb476308b26c53c3e27ec5eca
IOS_SYSTEM="ios_system files shell text awk"
DASH_COMMIT=9da628f21ab26c32dd2f9cb795f467bcbe0cd048 # master, 2026-12-14
DASH_URL=https://codeload.github.com/holzschu/dash_iOS/tar.gz/$DASH_COMMIT
DASH_SHA256=757cd617518198861591717c055f5a8bcf672fb84854a4ac266d756c15ad9a5f
AUTOMAKE_URL=https://ftp.gnu.org/gnu/automake/automake-1.19.tar.xz
AUTOMAKE_SHA256=e3e2c2e3abf37898138db5b6c1d1dc35c9160c5978be7947d2c741705251d445
# ios_system runs a second dash running at the same time from dashA, and so on.
DASH="dash dashA dashB dashC dashD dashE"

# a-Shell's command frameworks (github.com/holzschu/a-shell, xcfs/frameworks.json): the
# commands a-Shell ships next to its shell. Each is the release binary that a-Shell's
# manifest pins, with the same SHA-256; every one imports only symbols that our ios_system
# (and, for lg2, our libssh2) exports, which check_component verifies. Several releases have
# no arm64 simulator slice: the simulator slice is then the device slice relabelled for the
# simulator (prepare_ashell).
ASHELL="network_ios bc_ios lg2 jq make mandoc unrar perl"
ashell_url() {
    local aux=https://github.com/holzschu/ios_system/releases/download/Auxiliary
    case $1 in
        make | mandoc | unrar) echo "$aux/$1.xcframework.zip" ;;
        network_ios) echo https://github.com/holzschu/network_ios/releases/download/v0.2/network_ios.xcframework.zip ;;
        bc_ios) echo https://github.com/holzschu/bc/releases/download/v1.0/bc_ios.xcframework.zip ;;
        lg2) echo https://github.com/holzschu/libgit2/releases/download/ios_1.0/lg2.xcframework.zip ;;
        jq) echo https://github.com/fprimex/jq/releases/download/ios/jq.xcframework.zip ;;
        perl) echo https://github.com/holzschu/perl5/releases/download/iOS_1.0/perl.xcframework.zip ;;
        *) die "no URL for $1" ;;
    esac
}
ashell_sha256() {
    case $1 in
        network_ios) echo 18e96112ae86ec39390487d850e7732d88e446f9f233b2792d633933d4606d46 ;;
        bc_ios) echo e3d72c562f726614e273efb06f6e63ccd23f9e38b14c468cf9febd4302df5fdd ;;
        lg2) echo 7d205a771be8d120a80d2f7281135dfffd21a3713c86eb4f1957638f6b4b365e ;;
        jq) echo d3c4486e5ed788995b0ad9586465d3407e463d90f4e91b843846cabfe21f297f ;;
        make) echo 6f9dca82bfdee1be8ad0ec1e52870bee6b3e309ac29f0995a6d5a41003c26d4f ;;
        mandoc) echo 86428238cb357ece2da6b813fe493dfcee1f4efc91ec535d73b3e581d9b8e21b ;;
        unrar) echo b1c2318db3b89a668abd66f69036ec9c3c5d474b2d75a0b1ffbaf2ac47b02782 ;;
        perl) echo 98a680b9cd2411e1133a55eaac7f7429b0d3d184a25b9a7b9c4c047dbe0626d4 ;;
        *) die "no pinned hash for $1" ;;
    esac
}
# The entry point commandDictionary.plist names in each, checked after the download.
ashell_entry() {
    case $1 in
        lg2 | jq | make | mandoc | unrar | perl) echo main ;;
        network_ios) echo ping_main ;;
        bc_ios) echo bcdc_main ;;
    esac
}

# Required-reason API categories each framework declares, as "Category:reason,reason".
# The scan in check_privacy fails the build when a binary uses a category not listed here.
privacy_reasons() {
    case $1 in
        ios_system) echo "UserDefaults:CA92.1 FileTimestamp:C617.1" ;;
        files | shell | text) echo "FileTimestamp:C617.1 DiskSpace:85F4.1" ;;
        awk) echo "" ;;
        openssl) echo "FileTimestamp:C617.1" ;;
        libssh2) echo "" ;;
        curl_ios) echo "FileTimestamp:C617.1" ;;
        tar) echo "FileTimestamp:C617.1" ;;
        ssh | scp | sftp | ssh_keygen) echo "FileTimestamp:C617.1" ;;
        lua | luac) echo "" ;;
        vim) echo "FileTimestamp:C617.1" ;;
        xxd) echo "" ;;
        dash* | network_ios | bc_ios | jq | make | mandoc) echo "FileTimestamp:C617.1" ;;
        lg2 | perl) echo "FileTimestamp:C617.1 SystemBootTime:35F9.1" ;;
        unrar) echo "FileTimestamp:C617.1 DiskSpace:85F4.1" ;;
        *) die "no privacy reasons for $1" ;;
    esac
}

FRAMEWORKS="$IOS_SYSTEM $DASH openssl libssh2 curl_ios tar ssh scp sftp ssh_keygen lua luac vim xxd $ASHELL"
PLATFORMS="iphoneos iphonesimulator"

# --- Setup -----------------------------------------------------------------------------------

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
NATIVE=$ROOT/scripts/native
OUT=$ROOT/Packages/IOSSystem/Frameworks
WORK=${DUSK_NATIVE_WORK:-${TMPDIR:-/tmp}/duskcode-native}
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd -P)
JOBS=$(sysctl -n hw.ncpu)
export ZERO_AR_DATE=1 # archives without timestamps

log() { printf '==> %s\n' "$*" >&2; }
die() {
    printf 'build-native: %s\n' "$*" >&2
    exit 1
}

case $WORK/ in
    "$ROOT"/*) die "DUSK_NATIVE_WORK must be outside the repository" ;;
esac

COMPONENTS="iossystem dash ashell openssl libssh2 curl tar openssh lua vim"

# The frameworks a component builds.
component_frameworks() {
    case $1 in
        iossystem) echo "$IOS_SYSTEM" ;;
        dash) echo "$DASH" ;;
        ashell) echo "$ASHELL" ;;
        openssl) echo openssl ;;
        libssh2) echo libssh2 ;;
        curl) echo curl_ios ;;
        tar) echo tar ;;
        openssh) echo ssh scp sftp ssh_keygen ;;
        lua) echo lua luac ;;
        vim) echo vim xxd ;;
        *) die "unknown component: $1 (one of: $COMPONENTS)" ;;
    esac
}

FORCE=0
ONLY=""
while [ $# -gt 0 ]; do
    case $1 in
        --force) FORCE=1 ;;
        --only)
            [ $# -ge 2 ] || die "--only needs a list of components"
            ONLY=$(echo "$2" | tr ',' ' ')
            shift
            ;;
        *) die "unknown argument: $1 (use --force or --only LIST)" ;;
    esac
    shift
done
for component in $ONLY; do
    component_frameworks "$component" >/dev/null
done

for tool in xcrun xcodebuild cmake perl gpg shasum curl make lipo plutil tic patch; do
    command -v "$tool" >/dev/null || die "$tool not found"
done

# The output is up to date when it was built by this script and these helper files, with
# the same Xcode, SDKs and signing identity, and every framework is still there.
# Each input is read into a variable first: inside a pipeline a failing xcodebuild or xcrun
# would not change the status, and a stamp of missing versions would match the next one.
inputs_hash() {
    local files xcode sdks="" sdk version build
    files=$(cd "$ROOT" && find scripts/build-native.sh scripts/native -type f | LC_ALL=C sort |
        xargs shasum -a 256) || return 1
    xcode=$(xcodebuild -version) && [ -n "$xcode" ] || return 1
    for sdk in $PLATFORMS; do
        version=$(xcrun --sdk "$sdk" --show-sdk-version) && [ -n "$version" ] || return 1
        build=$(xcrun --sdk "$sdk" --show-sdk-build-version) && [ -n "$build" ] || return 1
        sdks+="$sdk $version $build"$'\n'
    done
    printf '%s\n%s\n%ssign: %s\n' "$files" "$xcode" "$sdks" "${DUSK_NATIVE_SIGN:-}" |
        shasum -a 256 | cut -d' ' -f1
}

up_to_date() {
    local name
    [ -f "$OUT/.stamp" ] && [ "$(cat "$OUT/.stamp")" = "$STAMP" ] || return 1
    for name in $FRAMEWORKS; do
        [ -d "$OUT/$name.xcframework" ] || return 1
    done
    [ -d "$OUT/share/vim" ] && [ -d "$OUT/share/terminfo" ]
}

STAMP=$(inputs_hash) || die "cannot read the toolchain versions"
if [ "$FORCE" = 0 ] && [ -z "$ONLY" ] && up_to_date; then
    log "Frameworks are up to date ($OUT)"
    exit 0
fi

mkdir -p "$WORK/downloads"
BUILD=$WORK/build
if [ -z "$ONLY" ]; then
    rm -rf "$BUILD"
elif [ ! -f "$BUILD/.complete" ]; then
    die "--only needs a full build in $WORK first"
fi
mkdir -p "$BUILD"

# --- Verified downloads ----------------------------------------------------------------------

sha256_of() { shasum -a 256 "$1" | cut -d' ' -f1; }

# fetch URL SHA256 -> path of the verified file
fetch() {
    local url=$1 sha=$2 file
    file=$WORK/downloads/$(basename "$url")
    if [ -f "$file" ] && [ "$(sha256_of "$file")" = "$sha" ]; then
        echo "$file"
        return
    fi
    log "Downloading $url"
    rm -f "$file" "$file.part"
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --tlsv1.2 --retry 3 --output "$file.part" "$url"
    local got
    got=$(sha256_of "$file.part")
    if [ "$got" != "$sha" ]; then
        rm -f "$file.part"
        die "SHA-256 mismatch for $url: expected $sha, got $got"
    fi
    mv "$file.part" "$file"
    echo "$file"
}

# verify_signature FILE SIG_URL KEYFILE PRIMARY_FINGERPRINT
verify_signature() {
    local file=$1 sig_url=$2 key=$NATIVE/keys/$3 fpr=$4 sig home status
    sig=$file.asc
    rm -f "$sig"
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --tlsv1.2 --retry 3 --output "$sig" "$sig_url"
    home=$(mktemp -d "$WORK/gnupg.XXXXXX")
    chmod 700 "$home"
    GNUPGHOME=$home gpg --batch --quiet --import "$key" 2>/dev/null
    status=$(GNUPGHOME=$home gpg --batch --status-fd 1 --verify "$sig" "$file" 2>/dev/null || true)
    rm -rf "$home"
    # VALIDSIG <signing key> ... <primary key fingerprint>: the last field must be the pin.
    if ! grep -q "^\[GNUPG:\] VALIDSIG .* $fpr\$" <<<"$status"; then
        die "PGP signature of $(basename "$file") is not valid for key $fpr"
    fi
    log "Signature OK: $(basename "$file") (key $fpr)"
}

# unpack ARCHIVE DIR -> DIR holds the archive's single top-level directory, freshly unpacked
unpack() {
    local archive=$1 dir=$2 top
    rm -rf "$dir" "$dir.tmp"
    mkdir -p "$dir.tmp"
    tar -xf "$archive" -C "$dir.tmp"
    top=$(find "$dir.tmp" -mindepth 1 -maxdepth 1)
    [ "$(printf '%s\n' "$top" | wc -l | tr -d ' ')" = 1 ] && [ -d "$top" ] ||
        die "unexpected layout in $(basename "$archive")"
    mv "$top" "$dir"
    rm -rf "$dir.tmp"
}

# --- Toolchain helpers -----------------------------------------------------------------------

sdk_path() { xcrun --sdk "$1" --show-sdk-path; }

archs_of() {
    case $1 in
        iphoneos) echo arm64 ;;
        iphonesimulator) echo "arm64 x86_64" ;;
    esac
}

triple() {
    case $1 in
        iphoneos) echo "$2-apple-ios$MIN_IOS" ;;
        iphonesimulator) echo "$2-apple-ios$MIN_IOS-simulator" ;;
    esac
}

cc() { # cc SDK ARCH ARGS...
    local sdk=$1 arch=$2
    shift 2
    xcrun --sdk "$sdk" clang -target "$(triple "$sdk" "$arch")" -isysroot "$(sdk_path "$sdk")" "$@"
}

# cmake_ios SRC BUILD SDK ARCH ARGS...: configure, build and install into $BUILD/stage/SDK-ARCH
cmake_ios() {
    local src=$1 bld=$2 sdk=$3 arch=$4
    shift 4
    cmake -S "$src" -B "$bld" -G "Unix Makefiles" -Wno-dev \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_SYSROOT="$sdk" \
        -DCMAKE_OSX_ARCHITECTURES="$arch" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_IOS" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$BUILD/stage/$sdk-$arch" \
        -DCMAKE_C_FLAGS="-ffile-prefix-map=$WORK=." \
        "$@" >"$bld.configure.log" 2>&1 || die "configure failed, see $bld.configure.log"
    cmake --build "$bld" --parallel "$JOBS" >"$bld.build.log" 2>&1 ||
        die "build failed, see $bld.build.log"
}

# --- Frameworks ------------------------------------------------------------------------------

# privacy_manifest FILE "Category:reason,reason ..."
privacy_manifest() {
    local file=$1 spec=$2 entry category reasons reason
    {
        cat <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>NSPrivacyTracking</key>
	<false/>
	<key>NSPrivacyTrackingDomains</key>
	<array/>
	<key>NSPrivacyCollectedDataTypes</key>
	<array/>
	<key>NSPrivacyAccessedAPITypes</key>
	<array>
EOF
        for entry in $spec; do
            category=${entry%%:*}
            reasons=${entry#*:}
            printf '\t\t<dict>\n\t\t\t<key>NSPrivacyAccessedAPIType</key>\n'
            printf '\t\t\t<string>NSPrivacyAccessedAPICategory%s</string>\n' "$category"
            printf '\t\t\t<key>NSPrivacyAccessedAPITypeReasons</key>\n\t\t\t<array>\n'
            for reason in $(echo "$reasons" | tr ',' ' '); do
                printf '\t\t\t\t<string>%s</string>\n' "$reason"
            done
            printf '\t\t\t</array>\n\t\t</dict>\n'
        done
        printf '\t</array>\n</dict>\n</plist>\n'
    } >"$file"
    plutil -lint -s "$file" || die "invalid privacy manifest $file"
}

# framework_dir SDK NAME
framework_dir() { echo "$BUILD/frameworks/$1/$2.framework"; }

# make_framework SDK NAME VERSION BINARY: a shallow iOS framework around BINARY
make_framework() {
    local sdk=$1 name=$2 version=$3 binary=$4 dir platform
    dir=$(framework_dir "$sdk" "$name")
    case $sdk in
        iphoneos) platform=iPhoneOS ;;
        iphonesimulator) platform=iPhoneSimulator ;;
    esac
    rm -rf "$dir"
    mkdir -p "$dir"
    cp "$binary" "$dir/$name"
    cat >"$dir/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>$name</string>
	<key>CFBundleIdentifier</key>
	<string>dev.duskcode.native.$(echo "$name" | tr '_' '-')</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$name</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>$version</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>$platform</string>
	</array>
	<key>MinimumOSVersion</key>
	<string>$MIN_IOS</string>
</dict>
</plist>
EOF
    plutil -lint -s "$dir/Info.plist" || die "invalid Info.plist for $name"
    privacy_manifest "$dir/PrivacyInfo.xcprivacy" "$(privacy_reasons "$name")"
}

# link_dylib SDK NAME OUTPUT ARGS...: links one dylib per arch and merges them into OUTPUT.
# In ARGS, @ARCH@ becomes the arch, and "@objs:FILE" the object files listed in FILE.
link_dylib() {
    local sdk=$1 name=$2 output=$3 arch arg objs slices=()
    shift 3
    for arch in $(archs_of "$sdk"); do
        local args=()
        for arg in "$@"; do
            arg=${arg//@ARCH@/$arch}
            case $arg in
                @objs:*)
                    IFS=$'\n' read -r -d '' -a objs <"${arg#@objs:}" || true
                    args+=("${objs[@]}")
                    ;;
                *) args+=("$arg") ;;
            esac
        done
        cc "$sdk" "$arch" -dynamiclib -o "$output.$arch" \
            -install_name "@rpath/$name.framework/$name" \
            -Wl,-headerpad_max_install_names \
            -F "$BUILD/frameworks/$sdk" "${args[@]}" 2>"$output.$arch.log" ||
            die "link failed: $name ($sdk $arch), see $output.$arch.log"
        strip -x "$output.$arch"
        slices+=("$output.$arch")
    done
    lipo -create "${slices[@]}" -output "$output"
}

# --- Components ------------------------------------------------------------------------------

# apply_patches SRC PREFIX: the patches scripts/native/patches/PREFIX-*.patch, in name order.
apply_patches() {
    local src=$1 patch
    for patch in "$NATIVE"/patches/"$2"-*.patch; do
        [ -f "$patch" ] || die "no patches named $2-*.patch"
        (cd "$src" && patch -p1 --forward --quiet <"$patch") || die "patch failed: $(basename "$patch")"
    done
}

# ios_system and its command frameworks, built with Xcode, one slice per SDK and arch.
build_ios_system() {
    local src sdk arch out name dir first slices
    src=$BUILD/src/ios_system
    unpack "$(fetch "$IOS_SYSTEM_URL" "$IOS_SYSTEM_SHA256")" "$src"
    unpack "$(fetch "$WASM3_URL" "$WASM3_SHA256")" "$BUILD/src/wasm3"
    rmdir "$src/wasm3" || die "ios_system's wasm3 submodule folder is not empty"
    mv "$BUILD/src/wasm3" "$src/wasm3"
    apply_patches "$src" "ios_system-${IOS_SYSTEM_COMMIT:0:7}"
    for sdk in $PLATFORMS; do
        for arch in $(archs_of "$sdk"); do
            log "ios_system ${IOS_SYSTEM_COMMIT:0:7} ($sdk $arch)"
            out=$BUILD/ios_system-$sdk-$arch
            rm -rf "${out:?}"
            # shellcheck disable=SC2046 # one -target per framework
            xcodebuild -project "$src/ios_system.xcodeproj" $(printf -- '-target %s ' $IOS_SYSTEM) \
                -configuration Release -sdk "$sdk" -arch "$arch" -jobs "$JOBS" \
                CODE_SIGNING_ALLOWED=NO IPHONEOS_DEPLOYMENT_TARGET="$MIN_IOS" \
                DEBUG_INFORMATION_FORMAT=dwarf \
                CONFIGURATION_BUILD_DIR="$out/products" OBJROOT="$out/objects" SYMROOT="$out/symbols" \
                >"$out.log" 2>&1 || die "ios_system build failed, see $out.log"
        done
        first=$(archs_of "$sdk" | cut -d' ' -f1)
        for name in $IOS_SYSTEM; do
            dir=$(framework_dir "$sdk" "$name")
            rm -rf "${dir:?}"
            mkdir -p "$(dirname "$dir")"
            cp -R "$BUILD/ios_system-$sdk-$first/products/$name.framework" "$dir"
            rm -rf "${dir:?}/_CodeSignature"
            slices=()
            for arch in $(archs_of "$sdk"); do
                slices+=("$BUILD/ios_system-$sdk-$arch/products/$name.framework/$name")
            done
            lipo -create "${slices[@]}" -output "$dir/$name"
            strip -x "$dir/$name"
            privacy_manifest "$dir/PrivacyInfo.xcprivacy" "$(privacy_reasons "$name")"
        done
    done
}

# dash from dash_iOS as one framework per instance, built against the ios_system of this
# build and without libedit: the app's terminal edits the line, and dash runs `-c LINE`.
build_dash() {
    local src sdk arch bld flags settings name slices helper
    src=$BUILD/src/dash
    unpack "$(fetch "$DASH_URL" "$DASH_SHA256")" "$src"
    unpack "$(fetch "$AUTOMAKE_URL" "$AUTOMAKE_SHA256")" "$BUILD/src/automake"
    # The archive's helper scripts are links into its author's automake.
    for helper in compile depcomp install-sh missing; do
        rm -f "${src:?}/$helper"
        cp "$BUILD/src/automake/lib/$helper" "$src/$helper"
    done
    apply_patches "$src" "dash-${DASH_COMMIT:0:7}"
    # Use the generated Autotools files as they are, without regenerating them.
    find "$src" -type f -exec touch -t 202001010000 {} +
    for sdk in $PLATFORMS; do
        slices=()
        for arch in $(archs_of "$sdk"); do
            log "dash ${DASH_COMMIT:0:7} ($sdk $arch)"
            bld=$BUILD/dash-$sdk-$arch
            rm -rf "${bld:?}"
            mkdir -p "$bld"
            flags="-target $(triple "$sdk" "$arch") -isysroot $(sdk_path "$sdk")"
            settings="$flags -DJOBS=0 -Dstat64=stat -Dlstat64=lstat -Dfstat64=fstat"
            settings+=" -DUSE_GLIBC_STDIO=1 -DFLUSHERR=1 -I$src -ffile-prefix-map=$WORK=."
            (cd "$bld" && ac_cv_func_strchrnul=no "$src/configure" \
                --build="$(uname -m)-apple-darwin" --host="$arch-apple-darwin" cross_compiling=yes \
                CC=clang CC_FOR_BUILD="clang -isysroot $(sdk_path macosx) -DJOBS=0" \
                CFLAGS="-std=gnu17 -O2 $settings" CPPFLAGS="$settings" \
                LDFLAGS="$flags -dynamiclib -F$BUILD/frameworks/$sdk -framework ios_system -Wl,-headerpad_max_install_names") \
                >"$bld.configure.log" 2>&1 || die "dash configure failed, see $bld.configure.log"
            make -C "$bld" -j "$JOBS" >"$bld.build.log" 2>&1 || die "dash build failed, see $bld.build.log"
            slices+=("$bld/src/dash")
        done
        lipo -create "${slices[@]}" -output "$BUILD/dash-$sdk.dylib"
        strip -x "$BUILD/dash-$sdk.dylib"
        for name in $DASH; do
            make_framework "$sdk" "$name" "0.5.12" "$BUILD/dash-$sdk.dylib"
            install_name_tool -id "@rpath/$name.framework/$name" "$(framework_dir "$sdk" "$name")/$name" ||
                die "install_name_tool failed: $name"
        done
    done
}

# The simulator slice of an a-Shell framework: upstream's arm64 simulator slice when it has
# one, else the device binary relabelled for the simulator (`vtool`: platform iossim, same
# minimum OS). The simulator runs arm64 code of the device ABI; this slice is for testing
# only, the device slice is upstream's file unchanged. An upstream x86_64 slice is kept.
ashell_simulator_binary() { # ashell_simulator_binary XCFRAMEWORK NAME OUTPUT
    local x=$1 name=$2 out=$3 slice device sim slices=() minos
    device=$x/ios-arm64/$name.framework/$name
    for slice in ios-arm64_x86_64-simulator ios-arm64-simulator; do
        sim=$x/$slice/$name.framework/$name
        if [ -f "$sim" ] && lipo -archs "$sim" | grep -qw arm64; then
            cp "$sim" "$out"
            return
        fi
    done
    minos=$(otool -l "$device" | awk '/LC_BUILD_VERSION/ { b = 1 } b && $1 == "minos" { print $2; exit }')
    [ -n "$minos" ] || die "$name: no LC_BUILD_VERSION in the device slice"
    xcrun vtool -arch arm64 -set-build-version iossim "$minos" "$minos" -replace \
        -output "$out.arm64" "$device" 2>/dev/null || die "$name: cannot relabel the device slice"
    slices+=("$out.arm64")
    sim=$x/ios-x86_64-simulator/$name.framework/$name
    [ -f "$sim" ] && slices+=("$sim")
    lipo -create "${slices[@]}" -output "$out"
    rm -f "$out.arm64"
}

prepare_ashell() {
    local name zip x sdk dir
    for name in $ASHELL; do
        zip=$(fetch "$(ashell_url "$name")" "$(ashell_sha256 "$name")")
        x=$BUILD/ashell/$name
        rm -rf "$x"
        mkdir -p "$x"
        unzip -q "$zip" -d "$x"
        x=$x/$name.xcframework
        [ -f "$x/ios-arm64/$name.framework/$name" ] || die "missing ios-arm64 slice in $name.xcframework"
        for sdk in $PLATFORMS; do
            dir=$(framework_dir "$sdk" "$name")
            rm -rf "$dir"
            mkdir -p "$(dirname "$dir")"
            cp -R "$x/ios-arm64/$name.framework" "$dir"
            if [ "$sdk" = iphonesimulator ]; then
                ashell_simulator_binary "$x" "$name" "$dir/$name"
                plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$dir/Info.plist"
            fi
            rm -rf "$dir/_CodeSignature"
            privacy_manifest "$dir/PrivacyInfo.xcprivacy" "$(privacy_reasons "$name")"
        done
    done
}

build_openssl() {
    local archive src sdk arch bld stage target minflag
    archive=$(fetch "$OPENSSL_URL" "$OPENSSL_SHA256")
    verify_signature "$archive" "$OPENSSL_URL.asc" "$OPENSSL_KEY" "$OPENSSL_FPR"
    src=$BUILD/src/openssl
    unpack "$archive" "$src"
    for sdk in $PLATFORMS; do
        for arch in $(archs_of "$sdk"); do
            log "OpenSSL $OPENSSL_VERSION ($sdk $arch)"
            bld=$BUILD/openssl-$sdk-$arch
            stage=$BUILD/stage/$sdk-$arch
            case $sdk-$arch in
                iphoneos-arm64) target=ios64-xcrun minflag=-mios-version-min=$MIN_IOS ;;
                iphonesimulator-arm64) target=iossimulator-arm64-xcrun minflag=-mios-simulator-version-min=$MIN_IOS ;;
                iphonesimulator-x86_64) target=iossimulator-x86_64-xcrun minflag=-mios-simulator-version-min=$MIN_IOS ;;
            esac
            mkdir -p "$bld"
            # Static libraries only; no engines, no loadable modules, no automatic config
            # file: nothing outside the app bundle can add code or settings at run time.
            (cd "$bld" && perl "$src/Configure" "$target" \
                no-shared no-tests no-apps no-docs no-engine no-dso no-module no-autoload-config \
                --prefix="$stage" --openssldir=/var/empty --libdir=lib \
                "$minflag" "-ffile-prefix-map=$WORK=." \
                >"$bld.configure.log" 2>&1) || die "configure failed, see $bld.configure.log"
            (cd "$bld" && make -j"$JOBS" build_libs >"$bld.build.log" 2>&1 &&
                make install_dev >>"$bld.build.log" 2>&1) || die "build failed, see $bld.build.log"
        done
        # One framework holds libssl and libcrypto, as in the openssl-apple build that
        # ios_system links against.
        link_dylib "$sdk" openssl "$BUILD/openssl-$sdk.dylib" \
            -compatibility_version 3.5.0 -current_version "$OPENSSL_VERSION" \
            -Wl,-all_load "$BUILD/stage/$sdk-@ARCH@/lib/libssl.a" "$BUILD/stage/$sdk-@ARCH@/lib/libcrypto.a"
        make_framework "$sdk" openssl "$OPENSSL_VERSION" "$BUILD/openssl-$sdk.dylib"
    done
}

build_libssh2() {
    local archive src sdk arch bld stage sdkroot
    archive=$(fetch "$LIBSSH2_URL" "$LIBSSH2_SHA256")
    src=$BUILD/src/libssh2
    unpack "$archive" "$src"
    for sdk in $PLATFORMS; do
        sdkroot=$(sdk_path "$sdk")
        for arch in $(archs_of "$sdk"); do
            log "libssh2 $LIBSSH2_VERSION-dev ${LIBSSH2_COMMIT:0:12} ($sdk $arch)"
            bld=$BUILD/libssh2-$sdk-$arch
            stage=$BUILD/stage/$sdk-$arch
            cmake_ios "$src" "$bld" "$sdk" "$arch" \
                -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON \
                -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DLIBSSH2_BUILD_DOCS=OFF \
                -DLIBSSH2_USE_PKGCONFIG=OFF -DLIBSSH2_USE_CMAKECONFIG=OFF \
                -DCRYPTO_BACKEND=OpenSSL \
                -DOPENSSL_INCLUDE_DIR="$stage/include" \
                -DOPENSSL_SSL_LIBRARY="$stage/lib/libssl.a" \
                -DOPENSSL_CRYPTO_LIBRARY="$stage/lib/libcrypto.a" \
                -DENABLE_ZLIB_COMPRESSION=ON \
                -DZLIB_INCLUDE_DIR="$sdkroot/usr/include" -DZLIB_LIBRARY="$sdkroot/usr/lib/libz.tbd"
            cmake --install "$bld" >>"$bld.build.log" 2>&1 || die "install failed, see $bld.build.log"
        done
        link_dylib "$sdk" libssh2 "$BUILD/libssh2-$sdk.dylib" \
            -compatibility_version 1.0.0 -current_version "$LIBSSH2_VERSION" \
            -Wl,-all_load "$BUILD/stage/$sdk-@ARCH@/lib/libssh2.a" \
            -framework openssl -lz '-Wl,-exported_symbol,_libssh2_*'
        make_framework "$sdk" libssh2 "$LIBSSH2_VERSION" "$BUILD/libssh2-$sdk.dylib"
    done
}

# Prints the curl tool's C files (relative to src/) as listed in src/Makefile.inc.
curl_tool_sources() {
    local inc=$1/src/Makefile.inc
    for var in CURL_CFILES TOOLX_CFILES; do
        awk -v var="$var" '
            $1 == var && $2 == "=" { on = 1; next }
            on && /^[[:space:]]*$/ { exit }
            on { gsub(/\\/, ""); for (i = 1; i <= NF; i++) if ($i ~ /\.c$/) print $i }
        ' "$inc"
    done
    echo tool_hugehelp.c # generated, shipped in the release tarball
}

build_curl() {
    local archive src sdk arch bld stage sdkroot obj file
    archive=$(fetch "$CURL_URL" "$CURL_SHA256")
    verify_signature "$archive" "$CURL_URL.asc" "$CURL_KEY" "$CURL_FPR"
    src=$BUILD/src/curl
    unpack "$archive" "$src"
    local patch
    for patch in tool-threadlocal no-default-config; do
        (cd "$src" && patch -p1 --quiet <"$NATIVE/patches/curl-$CURL_VERSION-$patch.patch") ||
            die "curl patch does not apply: $patch"
    done
    for sdk in $PLATFORMS; do
        sdkroot=$(sdk_path "$sdk")
        for arch in $(archs_of "$sdk"); do
            log "curl $CURL_VERSION ($sdk $arch)"
            bld=$BUILD/curl-$sdk-$arch
            stage=$BUILD/stage/$sdk-$arch
            # libcurl with OpenSSL for TLS and the iOS trust store (Apple SecTrust) for
            # certificates: no CA bundle, no OpenSSL config file.
            cmake_ios "$src" "$bld" "$sdk" "$arch" \
                -DCMAKE_PROJECT_INCLUDE="$NATIVE/ios-stdio.cmake" \
                -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_CURL_EXE=OFF \
                -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF -DBUILD_LIBCURL_DOCS=OFF \
                -DBUILD_MISC_DOCS=OFF -DENABLE_CURL_MANUAL=OFF -DCURL_DISABLE_INSTALL=ON \
                -DCURL_ENABLE_EXPORT_TARGET=OFF -DCURL_USE_PKGCONFIG=OFF -DCURL_USE_CMAKECONFIG=OFF \
                -DCURL_USE_OPENSSL=ON -DOPENSSL_USE_STATIC_LIBS=ON \
                -DOPENSSL_INCLUDE_DIR="$stage/include" \
                -DOPENSSL_SSL_LIBRARY="$stage/lib/libssl.a" \
                -DOPENSSL_CRYPTO_LIBRARY="$stage/lib/libcrypto.a" \
                -DUSE_APPLE_SECTRUST=ON -DCURL_CA_BUNDLE=none -DCURL_CA_PATH=none \
                -DCURL_DISABLE_OPENSSL_AUTO_LOAD_CONFIG=ON \
                -DCURL_USE_LIBSSH2=ON \
                -DLIBSSH2_INCLUDE_DIR="$stage/include" -DLIBSSH2_LIBRARY="$stage/lib/libssh2.a" \
                -DCURL_ZLIB=ON -DZLIB_INCLUDE_DIR="$sdkroot/usr/include" \
                -DZLIB_LIBRARY="$sdkroot/usr/lib/libz.tbd" \
                -DCURL_USE_LIBPSL=OFF -DUSE_LIBIDN2=OFF -DUSE_NGHTTP2=OFF \
                -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF -DCURL_USE_GSSAPI=OFF \
                -DCURL_DISABLE_LDAP=ON -DENABLE_THREADED_RESOLVER=ON
            # The curl tool, as a function curl_main() that ios_system calls.
            obj=$bld/tool
            mkdir -p "$obj/toolx"
            : >"$bld.objs"
            for file in $(curl_tool_sources "$src"); do
                # The entry point keeps default visibility so that the dylib can export it.
                local extra=(-fvisibility=hidden)
                [ "$file" = tool_main.c ] && extra=(-fvisibility=default -Dmain=curl_main)
                cc "$sdk" "$arch" -c -O2 "${extra[@]}" "-ffile-prefix-map=$WORK=." \
                    -DHAVE_CONFIG_H -DCURL_STATICLIB -DUSE_MANUAL \
                    -I"$bld/lib" -I"$src/include" -I"$src/lib" -I"$src/src" \
                    -include "$NATIVE/ios_command.h" \
                    -o "$obj/${file%.c}.o" "$src/src/$file" 2>>"$bld.tool.log" ||
                    die "compile failed: $file, see $bld.tool.log"
                echo "$obj/${file%.c}.o" >>"$bld.objs"
            done
            check_thread_local "$bld.objs"
        done
        link_dylib "$sdk" curl_ios "$BUILD/curl_ios-$sdk.dylib" \
            -compatibility_version 1.0.0 -current_version "$CURL_VERSION" \
            "@objs:$BUILD/curl-$sdk-@ARCH@.objs" "$BUILD/curl-$sdk-@ARCH@/lib/libcurl.a" \
            -framework openssl -framework libssh2 -framework ios_system \
            -framework Security -framework CoreFoundation -lz \
            -Wl,-exported_symbol,_curl_main
        make_framework "$sdk" curl_ios "$CURL_VERSION" "$BUILD/curl_ios-$sdk.dylib"
    done
}

build_tar() {
    local archive src sdk arch bld sdkroot obj file
    archive=$(fetch "$LIBARCHIVE_URL" "$LIBARCHIVE_SHA256")
    verify_signature "$archive" "$LIBARCHIVE_URL.asc" "$LIBARCHIVE_KEY" "$LIBARCHIVE_FPR"
    src=$BUILD/src/libarchive
    unpack "$archive" "$src"
    (cd "$src" && patch -p1 --quiet <"$NATIVE/patches/libarchive-$LIBARCHIVE_VERSION-ios-stdio.patch") ||
        die "libarchive patch does not apply"
    for sdk in $PLATFORMS; do
        sdkroot=$(sdk_path "$sdk")
        for arch in $(archs_of "$sdk"); do
            log "libarchive $LIBARCHIVE_VERSION ($sdk $arch)"
            bld=$BUILD/libarchive-$sdk-$arch
            # Formats and filters from the SDK's own libraries. No fork/spawn: external
            # filter programs cannot run in the app sandbox, so they are not built in.
            # No statfs/statvfs (a required-reason disk space API): libarchive then uses
            # its generic file system probe, which only loses I/O size tuning.
            cmake_ios "$src" "$bld" "$sdk" "$arch" \
                -DCMAKE_PROJECT_INCLUDE="$NATIVE/ios-stdio.cmake" \
                -DBUILD_SHARED_LIBS=OFF -DENABLE_INSTALL=OFF -DENABLE_TEST=OFF \
                -DENABLE_TAR=OFF -DENABLE_CPIO=OFF -DENABLE_CAT=OFF -DENABLE_UNZIP=OFF \
                -DENABLE_WERROR=OFF -DENABLE_OPENSSL=OFF -DENABLE_MBEDTLS=OFF -DENABLE_NETTLE=OFF \
                -DENABLE_LIBB2=OFF -DENABLE_LZ4=OFF -DENABLE_LZO=OFF -DENABLE_LZMA=OFF -DENABLE_ZSTD=OFF \
                -DENABLE_EXPAT=OFF -DENABLE_BSDXML=OFF -DENABLE_PCREPOSIX=OFF -DENABLE_PCRE2POSIX=OFF \
                -DENABLE_LIBGCC=OFF -DENABLE_ACL=OFF -DENABLE_XATTR=ON -DENABLE_ICONV=ON \
                -DENABLE_ZLIB=ON -DZLIB_INCLUDE_DIR="$sdkroot/usr/include" \
                -DZLIB_LIBRARY="$sdkroot/usr/lib/libz.tbd" \
                -DENABLE_BZip2=ON -DBZIP2_INCLUDE_DIR="$sdkroot/usr/include" \
                -DBZIP2_LIBRARIES="$sdkroot/usr/lib/libbz2.tbd" \
                -DENABLE_LIBXML2=ON -DLIBXML2_INCLUDE_DIR="$sdkroot/usr/include/libxml2" \
                -DLIBXML2_LIBRARY="$sdkroot/usr/lib/libxml2.tbd" \
                -DHAVE_FORK=0 -DHAVE_VFORK=0 -DHAVE_POSIX_SPAWNP=0 \
                -DHAVE_STATFS=0 -DHAVE_FSTATFS=0 -DHAVE_STATVFS=0 -DHAVE_FSTATVFS=0
            grep -Eq '^#define HAVE_(FORK|VFORK|POSIX_SPAWNP|STATFS|FSTATFS|STATVFS|FSTATVFS) 1' \
                "$bld/config.h" && die "libarchive was configured with process spawning or statfs"
            # bsdtar, as a function tar_main() that ios_system calls.
            obj=$bld/bsdtar
            mkdir -p "$obj"
            : >"$bld.objs"
            for file in tar/bsdtar.c tar/cmdline.c tar/creation_set.c tar/read.c tar/subst.c \
                tar/util.c tar/write.c libarchive_fe/lafe_err.c libarchive_fe/lafe_explicit_bzero.c \
                libarchive_fe/lafe_setmode.c libarchive_fe/line_reader.c libarchive_fe/passphrase.c; do
                # The entry point keeps default visibility so that the dylib can export it.
                local extra=(-fvisibility=hidden)
                [ "$file" = tar/bsdtar.c ] && extra=(-fvisibility=default -Dmain=tar_main)
                cc "$sdk" "$arch" -c -O2 "${extra[@]}" "-ffile-prefix-map=$WORK=." \
                    -DHAVE_CONFIG_H -DLIBARCHIVE_STATIC \
                    -I"$bld" -I"$src/libarchive" -I"$src/libarchive_fe" -I"$src/tar" \
                    -include "$NATIVE/ios_command.h" \
                    -o "$obj/$(basename "${file%.c}").o" "$src/$file" 2>>"$bld.tool.log" ||
                    die "compile failed: $file, see $bld.tool.log"
                echo "$obj/$(basename "${file%.c}").o" >>"$bld.objs"
            done
        done
        link_dylib "$sdk" tar "$BUILD/tar-$sdk.dylib" \
            -compatibility_version 1.0.0 -current_version "$LIBARCHIVE_VERSION" \
            "@objs:$BUILD/libarchive-$sdk-@ARCH@.objs" \
            "$BUILD/libarchive-$sdk-@ARCH@/libarchive/libarchive.a" \
            -framework ios_system -lz -lbz2 -lxml2 -liconv \
            -Wl,-exported_symbol,_tar_main
        make_framework "$sdk" tar "$LIBARCHIVE_VERSION" "$BUILD/tar-$sdk.dylib"
    done
}

# The objects of each OpenSSH client, as listed in the Makefile (SSHOBJS, SCP_OBJS,
# SFTP_OBJS, SSHKEYGEN_OBJS); libssh.a and libopenbsd-compat.a come with every client.
openssh_objects() {
    case $1 in
        ssh) echo ssh.o readconf.o clientloop.o sshtty.o sshconnect.o sshconnect2.o mux.o ssh-pkcs11.o ssh-sk-client.o ;;
        scp) echo scp.o progressmeter.o sftp-common.o sftp-client.o sftp-glob.o ssherr-nolibcrypto.o ;;
        sftp) echo sftp.o sftp-usergroup.o progressmeter.o sftp-common.o sftp-client.o sftp-glob.o ssherr-nolibcrypto.o ;;
        ssh_keygen) echo ssh-keygen.o sshsig.o ssh-pkcs11.o ssh-sk-client.o ;;
    esac
}

# The exported entry point of each client, as commandDictionary.plist names it.
openssh_entry() {
    case $1 in
        ssh) echo ssh_main ;;
        scp) echo scp_main ;;
        sftp) echo sftp_main ;;
        ssh_keygen) echo sshkeygen_main ;;
    esac
}

# ssh, scp, sftp and ssh-keygen, each a framework of its own: ios_program.c gives every run
# fresh data and allows one run of a framework at a time, so scp and sftp can run ssh
# beside them. Built without PAM, Kerberos, libedit, PKCS#11 and security keys; nothing
# can start a local program (ios_program.h, patches/openssh-*-ios.patch).
build_openssh() {
    local archive sdk arch src stage sdkroot compiler host name objs obj
    archive=$(fetch "$OPENSSH_URL" "$OPENSSH_SHA256")
    verify_signature "$archive" "$OPENSSH_URL.asc" "$OPENSSH_KEY" "$OPENSSH_FPR"
    for sdk in $PLATFORMS; do
        sdkroot=$(sdk_path "$sdk")
        for arch in $(archs_of "$sdk"); do
            log "OpenSSH $OPENSSH_VERSION ($sdk $arch)"
            src=$BUILD/openssh-$sdk-$arch
            stage=$BUILD/stage/$sdk-$arch
            unpack "$archive" "$src"
            (cd "$src" && patch -p1 --quiet <"$NATIVE/patches/openssh-$OPENSSH_VERSION-ios.patch") ||
                die "OpenSSH patch does not apply"
            compiler="$(xcrun --sdk "$sdk" -f clang) -target $(triple "$sdk" "$arch") -isysroot $sdkroot"
            host=$arch-apple-darwin
            [ "$arch" = arm64 ] && host=aarch64-apple-darwin
            # Cross-compiling: answers for the checks configure cannot run. iOS has neither
            # closefrom() nor a public __progname (the private ___progname symbol was a
            # reason for an App Store rejection, ios_system #203): closefrom() is a no-op
            # of ios_program.h, and __progname becomes the program's own dusk_progname.
            (cd "$src" && ac_cv_libc_defines___progname=no ac_cv_func_closefrom=yes \
                ac_cv_func_malloc_0_nonnull=yes ac_cv_func_realloc_0_nonnull=yes \
                ac_cv_func_calloc_0_nonnull=yes \
                CC="$compiler" CFLAGS="-O2 -ffile-prefix-map=$WORK=." \
                ./configure --host="$host" --build="$(./config.guess)" \
                --with-ssl-dir="$stage" --with-zlib="$sdkroot/usr" --without-zlib-version-check \
                --without-pam --without-selinux --without-kerberos5 --without-libedit \
                --without-ldns --disable-pkcs11 --disable-security-key --without-security-key-builtin \
                --disable-lastlog --disable-utmp --disable-utmpx --disable-wtmp --disable-wtmpx \
                --without-sandbox --with-privsep-path=/var/empty --sysconfdir=/var/empty/ssh \
                >"$src.configure.log" 2>&1) || die "configure failed, see $src.configure.log"
            # smult_curve25519_ref.c names a function select(), which the force-included
            # headers declare; it does no I/O and builds without them.
            # shellcheck disable=SC2046 # object names, split on purpose
            (cd "$src" && make CC="$compiler" smult_curve25519_ref.o >"$src.build.log" 2>&1 &&
                make -j"$JOBS" SSH_PROGRAM=ssh \
                    CC="$compiler -include $NATIVE/ios_program.h -DDUSK_IOS -DDUSK_TRACK_FDS -D__progname=dusk_progname -Dmain=dusk_program_main" \
                    libssh.a openbsd-compat/libopenbsd-compat.a \
                    $(for name in ssh scp sftp ssh_keygen; do openssh_objects "$name"; done | tr ' ' '\n' | sort -u) \
                    >>"$src.build.log" 2>&1) || die "build failed, see $src.build.log"
            cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                -o "$src/spawn_ssh.o" "$NATIVE/openssh/spawn_ssh.c" || die "compile failed: spawn_ssh.c"
            for name in ssh scp sftp ssh_keygen; do
                cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                    -DDUSK_ENTRY="$(openssh_entry "$name")" -DDUSK_TRACK_FDS \
                    -o "$src/ios_program-$name.o" "$NATIVE/ios_program.c" || die "compile failed: ios_program.c"
                objs=$src/$name.objs
                : >"$objs"
                for obj in $(openssh_objects "$name") "ios_program-$name.o"; do
                    echo "$src/$obj" >>"$objs"
                done
                case $name in scp | sftp) echo "$src/spawn_ssh.o" >>"$objs" ;; esac
            done
        done
        # ssh first: scp and sftp link against it to run it in-process.
        for name in ssh scp sftp ssh_keygen; do
            local extra=()
            case $name in scp | sftp) extra=(-framework ssh) ;; esac
            link_dylib "$sdk" "$name" "$BUILD/$name-$sdk.dylib" \
                -compatibility_version 1.0.0 -current_version 10.6.2 -Wl,-dead_strip \
                "@objs:$BUILD/openssh-$sdk-@ARCH@/$name.objs" \
                "$BUILD/openssh-$sdk-@ARCH@/libssh.a" "$BUILD/openssh-$sdk-@ARCH@/openbsd-compat/libopenbsd-compat.a" \
                ${extra[@]+"${extra[@]}"} -framework openssl -framework ios_system -lz -lresolv \
                "-Wl,-exported_symbol,_$(openssh_entry "$name")"
            make_framework "$sdk" "$name" "$OPENSSH_VERSION" "$BUILD/$name-$sdk.dylib"
        done
    done
}

# lua and luac. The interpreter can run several times at once and keeps no state between
# runs outside its lua_State, so it is entered directly (scripts/native/lua/lua_ios.h);
# luac keeps its options in static variables and is entered through ios_program.c.
build_lua() {
    local archive src sdk arch obj file core
    archive=$(fetch "$LUA_URL" "$LUA_SHA256")
    src=$BUILD/src/lua
    unpack "$archive" "$src"
    core="lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes lparser lstate
        lstring ltable ltm lundump lvm lzio lauxlib lbaselib lcorolib ldblib liolib lmathlib
        loadlib loslib lstrlib ltablib lutf8lib linit"
    for sdk in $PLATFORMS; do
        for arch in $(archs_of "$sdk"); do
            log "Lua $LUA_VERSION ($sdk $arch)"
            obj=$BUILD/lua-$sdk-$arch
            mkdir -p "$obj"
            : >"$obj.core"
            for file in $core; do
                local close=()
                [ "$file" = loslib ] && close=(-DDUSK_LUA_CLOSE)
                cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                    -DLUA_USE_POSIX ${close[@]+"${close[@]}"} -include "$NATIVE/lua/lua_ios.h" \
                    -o "$obj/$file.o" "$src/src/$file.c" 2>>"$obj.log" || die "compile failed: $file.c, see $obj.log"
                echo "$obj/$file.o" >>"$obj.core"
            done
            cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                -DLUA_USE_POSIX -DDUSK_LUA_MAIN -DDUSK_LUA_CLOSE -Dmain=dusk_lua_main \
                -include "$NATIVE/lua/lua_ios.h" \
                -o "$obj/lua.o" "$src/src/lua.c" 2>>"$obj.log" || die "compile failed: lua.c, see $obj.log"
            cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                -I"$src/src" -o "$obj/lua_ios.o" "$NATIVE/lua/lua_ios.c" 2>>"$obj.log" ||
                die "compile failed: lua_ios.c, see $obj.log"
            cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                -DLUA_USE_POSIX -Dmain=dusk_program_main -include "$NATIVE/ios_program.h" \
                -o "$obj/luac.o" "$src/src/luac.c" 2>>"$obj.log" || die "compile failed: luac.c, see $obj.log"
            cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                -DDUSK_ENTRY=luac_main -o "$obj/ios_program-luac.o" "$NATIVE/ios_program.c" ||
                die "compile failed: ios_program.c"
        done
        link_dylib "$sdk" lua "$BUILD/lua-$sdk.dylib" \
            -compatibility_version 5.4.0 -current_version "$LUA_VERSION" -Wl,-dead_strip \
            "@objs:$BUILD/lua-$sdk-@ARCH@.core" "$BUILD/lua-$sdk-@ARCH@/lua.o" "$BUILD/lua-$sdk-@ARCH@/lua_ios.o" \
            -framework ios_system -Wl,-exported_symbol,_lua_main
        make_framework "$sdk" lua "$LUA_VERSION" "$BUILD/lua-$sdk.dylib"
        link_dylib "$sdk" luac "$BUILD/luac-$sdk.dylib" \
            -compatibility_version 5.4.0 -current_version "$LUA_VERSION" -Wl,-dead_strip \
            "@objs:$BUILD/lua-$sdk-@ARCH@.core" "$BUILD/lua-$sdk-@ARCH@/luac.o" \
            "$BUILD/lua-$sdk-@ARCH@/ios_program-luac.o" \
            -framework ios_system -Wl,-exported_symbol,_luac_main
        make_framework "$sdk" luac "$LUA_VERSION" "$BUILD/luac-$sdk.dylib"
    done
}

# vim and xxd, one framework each, entered through ios_program.c like the OpenSSH clients;
# scripts/native/vim/vim_ios.h and the patch give vim the command's terminal instead of the
# app's descriptors 0-2. vim has no interpreters (Lua, Python, ...), no GUI, no channels or
# terminal window, no NLS and no dynamic loading (libcall()).
build_vim() {
    local archive sdk arch src sdkroot compiler host wrap
    archive=$(fetch "$VIM_URL" "$VIM_SHA256")
    for sdk in $PLATFORMS; do
        sdkroot=$(sdk_path "$sdk")
        for arch in $(archs_of "$sdk"); do
            log "vim $VIM_VERSION ($sdk $arch)"
            src=$BUILD/vim-$sdk-$arch
            unpack "$archive" "$src"
            (cd "$src" && patch -p1 --quiet <"$NATIVE/patches/vim-$VIM_VERSION-ios.patch") ||
                die "vim patch does not apply"
            compiler="$(xcrun --sdk "$sdk" -f clang) -target $(triple "$sdk" "$arch") -isysroot $sdkroot"
            host=$arch-apple-darwin
            [ "$arch" = arm64 ] && host=aarch64-apple-darwin
            # :version shows the compiler command; behind a wrapper named clang-ios it shows
            # no paths of this machine.
            wrap=$src/bin
            mkdir -p "$wrap"
            printf '#!/bin/sh\nexec %s -ffile-prefix-map=%s=. -I%s -include %s -DDUSK_IOS -Dmain=dusk_program_main "$@"\n' \
                "$compiler" "$WORK" "$NATIVE/vim/include" "$NATIVE/vim/vim_ios.h" >"$wrap/clang-ios"
            chmod +x "$wrap/clang-ios"
            # Cross-compiling: answers for the checks configure cannot run. No dlopen():
            # nothing loads code at run time. pkg-config is off so that no library of this
            # Mac is found.
            (cd "$src/src" && vim_cv_toupper_broken=no vim_cv_terminfo=yes vim_cv_tgetent=zero \
                vim_cv_memmove_handles_overlap=yes vim_cv_tty_group=world vim_cv_tty_mode=0620 \
                vim_cv_stat_ignores_slash=yes vim_cv_getcwd_broken=no vim_cv_uname_output=Darwin \
                vim_cv_uname_r_output=25.0.0 vim_cv_uname_m_output="$arch" ac_cv_small_wchar_t=no \
                ac_cv_func_dlopen=no ac_cv_lib_dl_dlopen=no ac_cv_header_dlfcn_h=no \
                PKG_CONFIG=/usr/bin/false SOURCE_DATE_EPOCH=$VIM_SOURCE_DATE_EPOCH \
                CC="$compiler" CFLAGS="-O2" \
                ./configure --host="$host" --build="$(uname -m)-apple-darwin" \
                --with-features=huge --with-tlib=ncurses --enable-multibyte \
                --with-modified-by="Duskcode (iOS port)" --with-compiledby=Duskcode \
                --disable-gui --without-x --without-wayland --disable-darwin --disable-smack \
                --disable-selinux --disable-xattr --disable-xsmp --disable-xsmp-interact \
                --disable-netbeans --disable-channel --disable-terminal --disable-canberra \
                --disable-libsodium --disable-gpm --disable-sysmouse --disable-nls \
                --disable-pixman --disable-hardcopy-pango --disable-autoservername --disable-cscope \
                --disable-luainterp --disable-perlinterp --disable-pythoninterp \
                --disable-python3interp --disable-tclinterp --disable-rubyinterp \
                --disable-mzschemeinterp --without-local-dir \
                >"$src.configure.log" 2>&1) || die "configure failed, see $src.configure.log"
            (cd "$src/src" && PATH="$wrap:$PATH" make -j"$JOBS" -f Makefile -f "$NATIVE/vim/objects.mk" \
                CC=clang-ios dusk-objects >"$src.build.log" 2>&1) || die "build failed, see $src.build.log"
            (cd "$src/src" && PATH="$wrap:$PATH" clang-ios -c -O2 -o xxd.o xxd/xxd.c) ||
                die "compile failed: xxd.c"
            # xxd's state is thread-local (the patch): its runs need no snapshot.
            cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                -DDUSK_ENTRY=vim_main -o "$src/ios_program-vim.o" "$NATIVE/ios_program.c" ||
                die "compile failed: ios_program.c"
            cc "$sdk" "$arch" -c -O2 -fvisibility=hidden "-ffile-prefix-map=$WORK=." \
                -DDUSK_ENTRY=xxd_main -DDUSK_THREAD_DATA -o "$src/ios_program-xxd.o" "$NATIVE/ios_program.c" ||
                die "compile failed: ios_program.c"
        done
        link_dylib "$sdk" vim "$BUILD/vim-$sdk.dylib" \
            -compatibility_version 9.2.0 -current_version 9.2.0 -Wl,-dead_strip \
            "@objs:$BUILD/vim-$sdk-@ARCH@/src/objects.list" "$BUILD/vim-$sdk-@ARCH@/ios_program-vim.o" \
            -framework ios_system -lncurses -liconv -lm -Wl,-exported_symbol,_vim_main
        make_framework "$sdk" vim "$VIM_VERSION" "$BUILD/vim-$sdk.dylib"
        link_dylib "$sdk" xxd "$BUILD/xxd-$sdk.dylib" \
            -compatibility_version 9.2.0 -current_version 9.2.0 -Wl,-dead_strip \
            "$BUILD/vim-$sdk-@ARCH@/src/xxd.o" "$BUILD/vim-$sdk-@ARCH@/ios_program-xxd.o" \
            -framework ios_system -Wl,-exported_symbol,_xxd_main
        make_framework "$sdk" xxd "$VIM_VERSION" "$BUILD/xxd-$sdk.dylib"
    done
    vim_runtime "$BUILD/vim-iphoneos-arm64/runtime" "$BUILD/share/vim"
    build_terminfo "$BUILD/share/terminfo"
    write_vim_changes
}

# Vim license II.2.c: every copy of the modified vim comes with all its changes. The app
# ships them as App/Resources/Licenses/license-vim-changes.txt (the licenses page), which this
# keeps equal to the patch, the headers and code built into vim, and the build function.
VIM_CHANGES="patches/vim-$VIM_VERSION-ios.patch vim/vim_ios.h vim/include/curses.h vim/objects.mk
    ios_program.h ios_program.c ios_command.h ios_stdio.h"
write_vim_changes() {
    local target=$ROOT/App/Resources/Licenses/license-vim-changes.txt text file
    text=$(
        printf 'Vim %s as built for Duskcode: every change to the Vim sources and the code
' "$VIM_VERSION"
        printf 'built into the vim framework with them. The changes are under the Vim license;
'
        printf 'the new files are under the MIT license of Duskcode. Upstream sources:
%s
' "$VIM_URL"
        printf '
===== scripts/build-native.sh: build_vim =====

'
        awk '/^build_vim\(\) \{$/ { on = 1 } on { print } on && /^}$/ { exit }' "$ROOT/scripts/build-native.sh"
        for file in $VIM_CHANGES; do
            printf '
===== scripts/native/%s =====

' "$file"
            cat "$NATIVE/$file"
        done
    )
    if [ ! -f "$target" ] || [ "$(cat "$target")" != "$text" ]; then
        printf '%s
' "$text" >"$target"
        log "Updated ${target#"$ROOT"/}: commit it with the change"
    fi
}

# The vim runtime files the app bundles (VIMRUNTIME): syntax, filetype and indent plugins,
# color schemes, the autoload and import scripts they use and the standard plugins. Left
# out: the help files, spell files, tutor, menus and translations (no GUI, no NLS), compiler
# plugins (:make needs a shell), the tests of the syntax files and every executable file.
VIM_RUNTIME_DIRS="autoload colors ftplugin import indent pack plugin syntax"
VIM_RUNTIME_FILES="defaults.vim filetype.vim ftoff.vim ftplugin.vim ftplugof.vim indent.vim
    indoff.vim optwin.vim scripts.vim vimrc_example.vim"
vim_runtime() { # vim_runtime RUNTIME DEST
    local runtime=$1 dest=$2 item
    rm -rf "$dest"
    mkdir -p "$dest"
    for item in $VIM_RUNTIME_DIRS $VIM_RUNTIME_FILES; do
        cp -R "$runtime/$item" "$dest/" || die "vim runtime: $item missing"
    done
    rm -rf "$dest/syntax/testdir" "$dest/syntax/generator"
    find "$dest" \( -type f \( -perm -u+x -o -name '*.info' \) \) -delete
    [ -z "$(find "$dest" ! -type f ! -type d)" ] || die "vim runtime: not only files and folders"
}

# The terminal descriptions for TERMINFO. The system's tic writes the format that the iOS
# libncurses reads; the capabilities it does not know are left out.
build_terminfo() { # build_terminfo DEST
    local dest=$1 archive src terminal
    archive=$(fetch "$NCURSES_URL" "$NCURSES_SHA256")
    verify_signature "$archive" "$NCURSES_URL.sig" "$NCURSES_KEY" "$NCURSES_FPR"
    src=$BUILD/src/ncurses
    unpack "$archive" "$src"
    rm -rf "$dest"
    mkdir -p "$dest"
    /usr/bin/tic -o "$dest" -e "$(echo "$TERMINALS" | tr ' ' ',')" "$src/misc/terminfo.src" \
        >"$BUILD/terminfo.log" 2>&1 || die "tic failed, see $BUILD/terminfo.log"
    for terminal in $TERMINALS; do
        /usr/bin/infocmp -A "$dest" "$terminal" >/dev/null 2>&1 || die "terminfo: no $terminal"
    done
}

# --- Checks ----------------------------------------------------------------------------------

# Required-reason API categories a binary uses, from Apple's list ("Describing use of
# required reason API" and NSPrivacyAccessedAPIType): C functions and Foundation constants
# from its undefined symbols, Objective-C selectors from its strings. Prints one category per
# line; fails when the binary cannot be read, so that a scan error never passes as "none".
used_categories() {
    local bin=$1 undef text
    # shellcheck disable=SC2016 # a literal $ in the symbol suffix
    undef=$(nm -u -arch all "$bin" | sed 's/\$INODE64$//' | sort -u) || return 1
    text=$(strings -a "$bin") || return 1
    [ -n "$undef" ] || return 1 # every framework binary imports something
    sym() { grep -Eq "^_($1)\$" <<<"$undef"; }
    swift() { grep -Eq "$1" <<<"$undef"; }
    selector() { grep -Eqx "$1" <<<"$text"; }
    if sym 'stat|fstat|lstat|fstatat|getattrlist|getattrlistbulk|fgetattrlist|getattrlistat' ||
        sym 'NSFileCreationDate|NSFileModificationDate|NSURLCreationDateKey|NSURLContentModificationDateKey' ||
        swift 'URLResourceValuesV(12creationDate|23contentModificationDate)' ||
        selector 'fileModificationDate|attributesOfItemAtPath:error:'; then
        echo FileTimestamp
    fi
    if sym 'statfs|statvfs|fstatfs|fstatvfs|getattrlist|fgetattrlist|getattrlistat' ||
        sym 'NSFileSystemFreeSize|NSFileSystemSize|NSURLVolume(Available|Total)Capacity[A-Za-z]*Key' ||
        swift 'URLResourceValuesV[0-9]+volume(Available|Total)Capacity' ||
        selector 'attributesOfFileSystemForPath:error:'; then
        echo DiskSpace
    fi
    if sym mach_absolute_time || selector systemUptime; then
        echo SystemBootTime
    fi
    # shellcheck disable=SC2016 # a literal $ in the class symbol
    if sym 'OBJC_CLASS_\$_NSUserDefaults' || selector 'NSUserDefaults'; then
        echo UserDefaults
    fi
    if selector activeInputModes; then
        echo ActiveKeyboards
    fi
}

check_privacy() {
    local name=$1 sdk bin categories category
    for sdk in $PLATFORMS; do
        bin=$(framework_dir "$sdk" "$name")/$name
        categories=$(used_categories "$bin") || die "cannot scan $bin for required-reason APIs"
        for category in $categories; do
            case " $(privacy_reasons "$name") " in
                *" $category:"*) ;;
                *) die "$name uses NSPrivacyAccessedAPICategory$category but does not declare it" ;;
            esac
        done
    done
}

# ios_system runs each command on its own thread, often two at once, and the same process
# runs a command many times. The curl tool's mutable state must therefore be thread-local
# (patches/curl-*-tool-threadlocal.patch). This fails when an object file of the tool still
# has writable data that is not thread-local, so that a curl update cannot bring back a
# shared global unnoticed. The exceptions are tool_libinfo.c's tables of libcurl's protocols
# and features: every run writes the same values to them, and other tables point at them.
check_thread_local() {
    local objs=$1 obj shared
    shared=$(while IFS= read -r obj; do
        # 2>&1: an object without symbols (a Windows-only file) is reported, not an error.
        nm -m "$obj" 2>&1 | awk -v obj="$(basename "$obj")" '
            /\(__DATA,(__data|__bss|__common)\)/ && $NF !~ /^ltmp[0-9]+$/ { print obj ": " $NF }' ||
            echo "$obj: nm failed"
    done <"$objs" | grep -Ev '^tool_libinfo\.o: _(curlinfo|built_in_protos|proto_[a-z]+|proto_count|feature_[a-z0-9_]+|fnames)$' || true)
    [ -z "$shared" ] || die "curl tool state that is not thread-local:
$shared"
}

expect() { # expect DESCRIPTION COMMAND...: fail with DESCRIPTION when COMMAND fails
    local what=$1
    shift
    "$@" >/dev/null 2>&1 || die "check failed: $what"
}

# check_component COMPONENT: the built frameworks are the expected versions and link as
# commandDictionary.plist and the other frameworks expect.
check_component() {
    local sdk dir name
    for sdk in $PLATFORMS; do
        dir=$BUILD/frameworks/$sdk
        case $1 in
            iossystem)
                expect "ios_system exports ios_executable ($sdk)" sh -c "nm -gUj '$dir/ios_system.framework/ios_system' | grep -qx _ios_executable"
                for name in files shell text awk; do
                    expect "$name links ios_system ($sdk)" links "$dir/$name.framework/$name" ios_system
                done
                expect "shell has wasm3 ($sdk)" sh -c "nm -gUj '$dir/shell.framework/shell' | grep -qx _wasm3"
                ;;
            dash)
                for name in $DASH; do
                    expect "$name links ios_system ($sdk)" links "$dir/$name.framework/$name" ios_system
                    expect "$name exports main ($sdk)" sh -c "nm -gUj '$dir/$name.framework/$name' | grep -qx _main"
                    expect "$name needs only symbols ios_system exports ($sdk)" imports_resolve "$dir/$name.framework/$name" ios_system "$dir/ios_system.framework/ios_system"
                    expect "$name does not need strchrnul, new in iOS 18.4 ($sdk)" sh -c "! nm -u '$dir/$name.framework/$name' | grep -qx _strchrnul"
                done
                ;;
            ashell)
                for name in $ASHELL; do
                    expect "$name links ios_system ($sdk)" links "$dir/$name.framework/$name" ios_system
                    expect "$name exports $(ashell_entry "$name") ($sdk)" sh -c "nm -gUj '$dir/$name.framework/$name' | grep -qx '_$(ashell_entry "$name")'"
                    expect "$name needs only symbols our ios_system exports ($sdk)" imports_resolve "$dir/$name.framework/$name" ios_system "$dir/ios_system.framework/ios_system"
                done
                expect "lg2 needs only symbols our libssh2 exports ($sdk)" imports_resolve "$dir/lg2.framework/lg2" libssh2 "$dir/libssh2.framework/libssh2"
                ;;
            openssl)
                expect "OpenSSL $OPENSSL_VERSION ($sdk)" grep -aq "OpenSSL $OPENSSL_VERSION " "$dir/openssl.framework/openssl"
                expect "no OpenSSL 1.x left ($sdk)" sh -c "! grep -aq 'OpenSSL 1\.' '$dir/openssl.framework/openssl'"
                ;;
            libssh2)
                expect "libssh2 version ($sdk)" grep -aq "SSH-2.0-libssh2_$LIBSSH2_VERSION" "$dir/libssh2.framework/libssh2"
                expect "libssh2 links the new OpenSSL ($sdk)" links "$dir/libssh2.framework/libssh2" openssl
                ;;
            curl)
                expect "libcurl $CURL_VERSION ($sdk)" grep -aq "$CURL_VERSION" "$dir/curl_ios.framework/curl_ios"
                expect "curl_ios links openssl, libssh2, ios_system ($sdk)" links "$dir/curl_ios.framework/curl_ios" openssl libssh2 ios_system
                expect "curl_ios exports curl_main ($sdk)" exports "$dir/curl_ios.framework/curl_ios" curl_main
                ;;
            tar)
                expect "libarchive $LIBARCHIVE_VERSION ($sdk)" grep -aq "libarchive $LIBARCHIVE_VERSION" "$dir/tar.framework/tar"
                expect "tar exports tar_main ($sdk)" exports "$dir/tar.framework/tar" tar_main
                ;;
            openssh)
                expect "OpenSSH $OPENSSH_VERSION ($sdk)" grep -aq "OpenSSH_$OPENSSH_VERSION" "$dir/ssh.framework/ssh"
                for name in ssh scp sftp ssh_keygen; do
                    expect "$name links openssl, ios_system ($sdk)" links "$dir/$name.framework/$name" openssl ios_system
                    expect "$name exports $(openssh_entry "$name") only ($sdk)" exports "$dir/$name.framework/$name" "$(openssh_entry "$name")"
                    check_program "$dir/$name.framework/$name"
                done
                expect "scp and sftp run ssh in-process ($sdk)" sh -c "
                    otool -L '$dir/scp.framework/scp' | grep -q '@rpath/ssh.framework/ssh' &&
                    otool -L '$dir/sftp.framework/sftp' | grep -q '@rpath/ssh.framework/ssh'"
                ;;
            lua)
                expect "Lua $LUA_VERSION ($sdk)" grep -aq "Lua $LUA_VERSION" "$dir/lua.framework/lua"
                expect "lua exports lua_main only ($sdk)" exports "$dir/lua.framework/lua" lua_main
                expect "luac exports luac_main only ($sdk)" exports "$dir/luac.framework/luac" luac_main
                expect "lua loads no C modules ($sdk)" sh -c "! nm -u '$dir/lua.framework/lua' | grep -q '_dlopen\$'"
                check_program "$dir/luac.framework/luac"
                ;;
            vim)
                expect "vim $VIM_VERSION ($sdk)" grep -aq "VIM - Vi IMproved 9.2" "$dir/vim.framework/vim"
                expect "vim says it is modified ($sdk)" grep -aq "Duskcode (iOS port)" "$dir/vim.framework/vim"
                for name in vim xxd; do
                    expect "$name links ios_system ($sdk)" links "$dir/$name.framework/$name" ios_system
                    expect "$name exports ${name}_main only ($sdk)" exports "$dir/$name.framework/$name" "${name}_main"
                    expect "$name shows no paths of this Mac ($sdk)" sh -c "! grep -aq -e '$WORK' -e '$ROOT' -e '$HOME' '$dir/$name.framework/$name'"
                done
                check_program "$dir/vim.framework/vim"
                expect "xxd keeps its state per thread ($sdk)" sh -c "otool -l '$dir/xxd.framework/xxd' | grep -q 'sectname __thread_vars'"
                expect "vim loads no code ($sdk)" sh -c "! nm -u '$dir/vim.framework/vim' | grep -q '_dlopen\$'"
                ;;
        esac
    done
    for name in $(component_frameworks "$1"); do
        expect "$name: device slice is arm64" sh -c "lipo -archs '$BUILD/frameworks/iphoneos/$name.framework/$name' | grep -qx arm64"
        if [ "$1" = ashell ]; then
            # Some upstream releases have no x86_64 simulator slice.
            expect "$name: simulator slice has arm64" sh -c "lipo -archs '$BUILD/frameworks/iphonesimulator/$name.framework/$name' | grep -qw arm64"
        else
            expect "$name: simulator slice is arm64 and x86_64" sh -c "lipo -archs '$BUILD/frameworks/iphonesimulator/$name.framework/$name' | grep -qx 'x86_64 arm64'"
        fi
    done
}

# imports_resolve BINARY LIBRARY LIBRARY_BINARY: every symbol BINARY imports from LIBRARY is
# exported by LIBRARY_BINARY (an ABI check of a prebuilt binary against our build).
imports_resolve() {
    local missing
    missing=$(comm -23 <(nm -m -u "$1" | awk -v lib="(from $2)" 'index($0, lib) { print $(NF - 2) }' | sort -u) \
        <(nm -gUj "$3" | sort -u)) || return 1
    [ -z "$missing" ] || { printf 'missing from %s: %s\n' "$2" "$missing" >&2; return 1; }
}

links() { # links BINARY FRAMEWORK...: BINARY loads each @rpath/FRAMEWORK.framework
    local bin=$1 list framework
    shift
    list=$(otool -L "$bin") || return 1
    for framework in "$@"; do
        grep -q "@rpath/$framework.framework/$framework " <<<"$list" || return 1
    done
}

exports() { # exports BINARY SYMBOL: SYMBOL is the only symbol BINARY exports
    [ "$(nm -gUj "$1" | grep '^_' | sort -u)" = "_$2" ]
}

# A program that ios_program.c runs again and again: its data is restored from a snapshot
# taken before the first run, which is sound only when no static initializer ran before it.
check_program() {
    local bin=$1
    expect "$(basename "$bin"): no static initializers" sh -c "
        ! otool -l '$bin' | grep -Eq 'sectname (__mod_init_func|__init_offsets)'"
    expect "$(basename "$bin"): ios_program.c bookkeeping is in its own section" sh -c "
        otool -l '$bin' | grep -q 'sectname __dusk_keep'"
}

# App Store Connect rejected an ios_system build whose binary used the private ___progname
# symbol (ios_system #203): no framework may import or export it.
check_no_progname() {
    local sdk name
    for sdk in $PLATFORMS; do
        for name in $1; do
            expect "$name does not use ___progname ($sdk)" sh -c "
                ! nm -m '$(framework_dir "$sdk" "$name")/$name' | grep -q '___progname'"
        done
    done
}

# --- Main ------------------------------------------------------------------------------------

log "Work directory: $WORK"
selected() { [ -z "$ONLY" ] || case " $ONLY " in *" $1 "*) true ;; *) false ;; esac; }
selected iossystem && build_ios_system
selected dash && build_dash
selected ashell && prepare_ashell
selected openssl && build_openssl
selected libssh2 && build_libssh2
selected curl && build_curl
selected tar && build_tar
selected openssh && build_openssh
selected lua && build_lua
selected vim && build_vim

BUILT=""
for component in $COMPONENTS; do
    selected "$component" || continue
    check_component "$component"
    BUILT+=" $(component_frameworks "$component")"
done
for name in $BUILT; do
    check_privacy "$name"
done
check_no_progname "$BUILT"

STAGING=$BUILD/xcframeworks
rm -rf "$STAGING"
mkdir -p "$STAGING"
# Resources of the app (Frameworks/share): the vim runtime and the terminal descriptions.
if selected vim; then
    cp -R "$BUILD/share" "$STAGING/share"
fi
for name in $BUILT; do
    xcodebuild -create-xcframework \
        -framework "$(framework_dir iphoneos "$name")" \
        -framework "$(framework_dir iphonesimulator "$name")" \
        -output "$STAGING/$name.xcframework" >/dev/null || die "xcframework failed: $name"
    if [ -n "${DUSK_NATIVE_SIGN:-}" ]; then
        codesign --timestamp --sign "$DUSK_NATIVE_SIGN" "$STAGING/$name.xcframework" ||
            die "codesign failed: $name"
    fi
done

if [ -z "$ONLY" ]; then
    rm -rf "$OUT"
    mkdir -p "$(dirname "$OUT")"
    mv "$STAGING" "$OUT"
    echo "$STAMP" >"$OUT/.stamp"
    touch "$BUILD/.complete"
else
    # A partial build: the next plain run builds everything again.
    rm -f "$OUT/.stamp"
    mkdir -p "$OUT"
    for name in $BUILT; do
        rm -rf "${OUT:?}/$name.xcframework"
        mv "$STAGING/$name.xcframework" "$OUT/"
    done
    if [ -d "$STAGING/share" ]; then
        rm -rf "${OUT:?}/share"
        mv "$STAGING/share" "$OUT/share"
    fi
fi
log "Frameworks are in $OUT"
