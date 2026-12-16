#!/bin/bash
# Build Python 3 for the built-in shell from the verified BeeWare support package.
#
#   scripts/build-python.sh           build, or do nothing when the output is up to date
#   scripts/build-python.sh --force   build again even when it is up to date
#
# Needs the ios_system framework from scripts/build-native.sh (the shim links against it), a
# Python 3.14 on the Mac to precompile the standard library, and Xcode.
#
# Output: Packages/IOSSystem/Python/<sdk>/ (git-ignored) for iphoneos and iphonesimulator, each
#   Frameworks/   Python, python3_ios (the shim), pythonA…pythonE (stubs, see below) and one
#                 framework per extension module, each with a PrivacyInfo.xcprivacy
#   python/       the standard library, precompiled, as the app bundle's python/ folder
# scripts/python/install-python.sh copies the tree of the SDK being built into the app.
# Packages/IOSSystem/NATIVE.md describes the components and the choices below.
#
# What happens:
#   - the BeeWare Python-Apple-support package is downloaded and checked against the SHA-256
#     pinned below (BeeWare does not sign it); a mismatch stops the build;
#   - the standard library loses its tests, IDLE, Tk, turtle and ensurepip, ctypes (no
#     native calls from Python) and concurrent.interpreters; extension modules for tests,
#     ctypes, resource limits, remote debugging and sub-interpreter control are dropped;
#   - each extension module becomes a framework, as App Store review requires: the .so turns
#     into Frameworks/<module>.framework/<module> and a .fwork file takes its place;
#   - the standard library is compiled to unchecked-hash .pyc files: the bundle is read-only
#     and signed, so nothing needs to be cached at run time;
#   - the standard modules the bundle lacks (sys.stdlib_module_names minus what it ships)
#     are listed in _duskcode_absent.py: the runner makes them import as missing, so a file
#     of that name on sys.path never stands in for one;
#   - python3_ios.c becomes python3_ios.framework, exporting python3_main,
#     python3_ios_interrupt, python3_ios_abandoned, python3_ios_abandoned_alive and
#     python3_ios_running; ios_system runs a second concurrent Python command from
#     pythonA.framework, a third from pythonB, … (a-Shell's layout), so five stubs re-export
#     the shim under those names;
#   - every binary is scanned for required-reason APIs and its manifest declares what the scan
#     finds; the build fails when the scan fails or finds a category without a known reason.
#
# Environment:
#   DUSK_PYTHON_WORK   work directory (default: $TMPDIR/duskcode-python); never the repo
#   DUSK_NATIVE_SIGN   optional codesign identity, as for build-native.sh
set -euo pipefail

# --- Pinned inputs -------------------------------------------------------------------------

MIN_IOS=17.0
PY_VERSION=3.14.11
PY_MINOR=3.14
PY_SUPPORT_BUILD=b15
PY_URL=https://github.com/beeware/Python-Apple-support/releases/download/$PY_MINOR-$PY_SUPPORT_BUILD/Python-$PY_MINOR-iOS-support.$PY_SUPPORT_BUILD.tar.gz
PY_SHA256=543c275cf92687e6a89d11e30ffe864ce2cddfd66329103d692dc7aec2fb1a47

# Standard library parts that are not shipped: tests, GUI and turtle (no Tk on iOS), the pip
# installer (pip is not offered, NATIVE.md), and the packages of dropped extension modules:
# ctypes, and concurrent.interpreters with InterpreterPoolExecutor (_interpreters). Paths are
# relative to lib/python3.14; lib-dynload is made again from the support package's slices.
STDLIB_EXCLUDES="test idlelib tkinter turtledemo turtle.py ensurepip ctypes __phello__ lib-dynload
site-packages concurrent/interpreters concurrent/futures/interpreter.py"
# Extension modules that are not shipped: CPython's test modules, ctypes (calls any C function
# of the process, the Keychain included), resource (setrlimit would starve the app of file
# descriptors), _remote_debugging (reads the memory of a process), and the three modules of
# PEP 734: _interpreters runs code in any interpreter of the process, the main one included,
# and creates interpreters without the shim's limits. The shim's audit hook refuses them too.
DROPPED_MODULES="_ctypes _ctypes_test _testbuffer _testcapi _testclinic _testclinic_limited
_testimportmultiple _testinternalcapi _testlimitedcapi _testmultiphase _testsinglephase
_xxtestfuzz xxlimited xxlimited_35 xxsubtype resource _remote_debugging _interpreters
_interpchannels _interpqueues"

# The reason each framework declares for a required-reason API category it uses. The manifest
# of a framework lists exactly the categories that the scan (used_categories) finds in its
# binary; a category without a reason here stops the build. Python reads file metadata
# (os.stat) and free disk space (os.statvfs, shutil.disk_usage), and time.monotonic() counts
# from boot (mach_absolute_time); _ssl and _hashlib stat OpenSSL's files.
reason_for() {
    case $1 in
        FileTimestamp) echo C617.1 ;;
        DiskSpace) echo 85F4.1 ;;
        SystemBootTime) echo 35F9.1 ;;
        *) die "no reason for NSPrivacyAccessedAPICategory$1 ($2)" ;;
    esac
}

PLATFORMS="iphoneos iphonesimulator"
STUBS="pythonA pythonB pythonC pythonD pythonE"

# --- Setup -----------------------------------------------------------------------------------

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
SRC=$ROOT/scripts/python
OUT=$ROOT/Packages/IOSSystem/Python
NATIVE_OUT=$ROOT/Packages/IOSSystem/Frameworks
WORK=${DUSK_PYTHON_WORK:-${TMPDIR:-/tmp}/duskcode-python}
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd -P)

log() { printf '==> %s\n' "$*" >&2; }
die() {
    printf 'build-python: %s\n' "$*" >&2
    exit 1
}

case $WORK/ in
    "$ROOT"/*) die "DUSK_PYTHON_WORK must be outside the repository" ;;
esac

FORCE=0
for arg in "$@"; do
    case $arg in
        --force) FORCE=1 ;;
        *) die "unknown argument: $arg (use --force)" ;;
    esac
done

for tool in xcrun xcodebuild shasum curl lipo plutil install_name_tool codesign nm strings; do
    command -v "$tool" >/dev/null || die "$tool not found"
done
HOST_PYTHON=$(command -v "python$PY_MINOR" || command -v python3 || true)
[ -n "$HOST_PYTHON" ] && [ "$("$HOST_PYTHON" -I -c 'import sys; print("%d.%d" % sys.version_info[:2])')" = "$PY_MINOR" ] ||
    die "Python $PY_MINOR is needed on the Mac to precompile the standard library (brew install python@$PY_MINOR)"
[ -d "$NATIVE_OUT/ios_system.xcframework" ] || die "run scripts/build-native.sh first (needs ios_system)"

inputs_hash() {
    local files xcode
    files=$(cd "$ROOT" && find scripts/build-python.sh scripts/python -type f | LC_ALL=C sort |
        xargs shasum -a 256) || return 1
    xcode=$(xcodebuild -version) && [ -n "$xcode" ] || return 1
    printf '%s\n%s\nhost: %s\nios_system: %s\nsign: %s\n' "$files" "$xcode" \
        "$("$HOST_PYTHON" -I -c 'import sys; print(sys.version)')" \
        "$(shasum -a 256 "$NATIVE_OUT/ios_system.xcframework/ios-arm64/ios_system.framework/ios_system" | cut -d' ' -f1)" \
        "${DUSK_NATIVE_SIGN:-}" | shasum -a 256 | cut -d' ' -f1
}

STAMP=$(inputs_hash) || die "cannot read the toolchain versions"
if [ "$FORCE" = 0 ] && [ -f "$OUT/.stamp" ] && [ "$(cat "$OUT/.stamp")" = "$STAMP" ] &&
    [ -d "$OUT/iphoneos" ] && [ -d "$OUT/iphonesimulator" ]; then
    log "Python is up to date ($OUT)"
    exit 0
fi

mkdir -p "$WORK/downloads"
BUILD=$WORK/build
rm -rf "$BUILD"
mkdir -p "$BUILD"

# --- Verified download -------------------------------------------------------------------------

sha256_of() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch() { # fetch URL SHA256 -> path of the verified file
    local url=$1 sha=$2 file got
    file=$WORK/downloads/$(basename "$url")
    if [ -f "$file" ] && [ "$(sha256_of "$file")" = "$sha" ]; then
        echo "$file"
        return
    fi
    log "Downloading $url"
    rm -f "$file" "$file.part"
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --tlsv1.2 --retry 3 --output "$file.part" "$url"
    got=$(sha256_of "$file.part")
    if [ "$got" != "$sha" ]; then
        rm -f "$file.part"
        die "SHA-256 mismatch for $url: expected $sha, got $got"
    fi
    mv "$file.part" "$file"
    echo "$file"
}

# --- Frameworks --------------------------------------------------------------------------------

# privacy_manifest FILE "Category:reason,reason ..." (the format of build-native.sh)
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

# make_framework SDK DIR NAME VERSION BINARY: a shallow iOS framework around BINARY
make_framework() {
    local sdk=$1 dir=$2 name=$3 version=$4 binary=$5 platform id
    case $sdk in
        iphoneos) platform=iPhoneOS ;;
        iphonesimulator) platform=iPhoneSimulator ;;
    esac
    # install-python.sh removes stale frameworks from the app by this prefix.
    id=dev.duskcode.native.python.$(echo "$name" | tr '_.' '--')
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
	<string>$id</string>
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
    local categories category spec=""
    categories=$(used_categories "$dir/$name") || die "cannot scan $name for required-reason APIs"
    for category in $categories; do
        spec+="$category:$(reason_for "$category" "$name") "
    done
    privacy_manifest "$dir/PrivacyInfo.xcprivacy" "$spec"
}

slice_of() {
    case $1 in
        iphoneos) echo ios-arm64 ;;
        iphonesimulator) echo ios-arm64_x86_64-simulator ;;
    esac
}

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

# --- Steps -------------------------------------------------------------------------------------

# install_stdlib SUPPORT TREE: the pure-Python standard library, without the excluded parts
install_stdlib() {
    local support=$1 tree=$2 lib excludes=() name
    lib=$tree/python/lib/python$PY_MINOR
    mkdir -p "$lib"
    for name in $STDLIB_EXCLUDES; do excludes+=(--exclude "/$name"); done
    rsync -a "${excludes[@]}" --exclude '__pycache__' "$support/lib/python$PY_MINOR/" "$lib/"
    cp "$SRC/_duskcode_runner.py" "$lib/_duskcode_runner.py"
    [ -f "$lib/os.py" ] && [ ! -e "$lib/test" ] || die "unexpected standard library layout"
}

is_dropped() { # is_dropped MODULE: listed in DROPPED_MODULES
    local name
    for name in $DROPPED_MODULES; do [ "$name" = "$1" ] && return 0; done
    return 1
}

# install_platform_files SUPPORT SDK TREE: sysconfig data and the extension modules (one
# binary for every arch of the SDK)
install_platform_files() {
    local support=$1 sdk=$2 tree=$3 slice lib arch first so name module
    slice=$support/$(slice_of "$sdk")
    lib=$tree/python/lib/python$PY_MINOR
    mkdir -p "$lib/lib-dynload"
    for arch in $(archs_of "$sdk"); do
        find "$slice/lib-$arch/python$PY_MINOR" -maxdepth 1 -type f -exec cp {} "$lib/" \;
    done
    first=$(archs_of "$sdk" | cut -d' ' -f1)
    for so in "$slice/lib-$first/python$PY_MINOR/lib-dynload"/*.so; do
        name=$(basename "$so")
        module=${name%%.*}
        is_dropped "$module" && continue
        local slices=()
        for arch in $(archs_of "$sdk"); do
            slices+=("$slice/lib-$arch/python$PY_MINOR/lib-dynload/$name")
        done
        lipo -create "${slices[@]}" -output "$lib/lib-dynload/$name"
    done
}

# frameworks_for_extensions SDK TREE: each lib-dynload/*.so becomes a framework, with a .fwork
# file in its place (the path of the binary in the bundle) and a .origin file next to the
# binary (the path of the .fwork file), as CPython's AppleFrameworkLoader expects.
frameworks_for_extensions() {
    local sdk=$1 tree=$2 lib so name module framework relative
    lib=$tree/python/lib/python$PY_MINOR
    for so in "$lib/lib-dynload"/*.so; do
        name=$(basename "$so")
        module=${name%%.*}
        framework=$tree/Frameworks/$module.framework
        install_name_tool -id "@rpath/$module.framework/$module" "$so" 2>/dev/null
        make_framework "$sdk" "$framework" "$module" "$PY_VERSION" "$so"
        relative=python/lib/python$PY_MINOR/lib-dynload/${name%.so}.fwork
        echo "Frameworks/$module.framework/$module" >"$tree/$relative"
        echo "$relative" >"$framework/$module.origin"
        rm "$so"
    done
}

# compile_shim SUPPORT SDK TREE: python3_ios.framework and the pythonA…E stubs
compile_shim() {
    local support=$1 sdk=$2 tree=$3 slice arch sysroot native out slices=() stub
    slice=$support/$(slice_of "$sdk")
    sysroot=$(xcrun --sdk "$sdk" --show-sdk-path)
    native=$NATIVE_OUT/ios_system.xcframework/$(slice_of "$sdk")
    out=$BUILD/shim-$sdk
    mkdir -p "$out"
    for arch in $(archs_of "$sdk"); do
        xcrun --sdk "$sdk" clang -target "$(triple "$sdk" "$arch")" -isysroot "$sysroot" \
            -std=c11 -O2 -Wall -Wextra -Werror -Wno-unused-parameter -fvisibility=hidden \
            -I"$slice/Python.framework/Headers" -F"$native" -F"$tree/Frameworks" \
            -dynamiclib -install_name @rpath/python3_ios.framework/python3_ios \
            -Wl,-exported_symbol,_python3_main -Wl,-exported_symbol,_python3_ios_interrupt \
            -Wl,-exported_symbol,_python3_ios_abandoned -Wl,-exported_symbol,_python3_ios_abandoned_alive \
            -Wl,-exported_symbol,_python3_ios_running \
            -framework Python -framework ios_system \
            -o "$out/python3_ios.$arch" "$SRC/python3_ios.c" 2>"$out/$arch.log" ||
            die "shim failed to build ($sdk $arch), see $out/$arch.log"
        strip -x "$out/python3_ios.$arch"
        slices+=("$out/python3_ios.$arch")
    done
    lipo -create "${slices[@]}" -output "$out/python3_ios"
    make_framework "$sdk" "$tree/Frameworks/python3_ios.framework" python3_ios "$PY_VERSION" "$out/python3_ios"

    : >"$out/empty.c"
    for stub in $STUBS; do
        slices=()
        for arch in $(archs_of "$sdk"); do
            xcrun --sdk "$sdk" clang -target "$(triple "$sdk" "$arch")" -isysroot "$sysroot" \
                -dynamiclib -install_name "@rpath/$stub.framework/$stub" \
                -F"$tree/Frameworks" -Wl,-reexport_framework,python3_ios \
                -o "$out/$stub.$arch" "$out/empty.c" || die "stub $stub failed to build"
            slices+=("$out/$stub.$arch")
        done
        lipo -create "${slices[@]}" -output "$out/$stub"
        make_framework "$sdk" "$tree/Frameworks/$stub.framework" "$stub" "$PY_VERSION" "$out/$stub"
    done
}

# absent_modules TREE: lib/python3.X/_duskcode_absent.py, the standard modules (by
# sys.stdlib_module_names of the Mac's Python of the same minor version) that the tree has
# neither as a file, a package, an extension module nor a module built into Python.framework.
absent_modules() {
    local tree=$1 lib builtin
    lib=$tree/python/lib/python$PY_MINOR
    builtin=$(nm -gU -arch all "$tree/Frameworks/Python.framework/Python" | sed -n 's/.* _PyInit_\(.*\)$/\1/p' | sort -u) ||
        die "cannot read the built-in modules of Python.framework"
    BUILTIN="$builtin" "$HOST_PYTHON" -I - "$lib" <<'PY' || die "cannot list the absent standard modules"
import os, sys
lib = sys.argv[1]
shipped = set(os.environ["BUILTIN"].split())
for name in os.listdir(lib):
    path = os.path.join(lib, name)
    if name.endswith(".py"):
        shipped.add(name[:-3])
    elif os.path.isfile(os.path.join(path, "__init__.py")):
        shipped.add(name)
for name in os.listdir(os.path.join(lib, "lib-dynload")):
    shipped.add(name.split(".")[0])
absent = sorted(sys.stdlib_module_names - shipped)
with open(os.path.join(lib, "_duskcode_absent.py"), "w") as out:
    out.write('"""Standard modules this build lacks; generated by scripts/build-python.sh."""\n\n')
    out.write("NAMES = frozenset({\n" + "".join(f"    {name!r},\n" for name in absent) + "})\n")
PY
}

# --- Checks ------------------------------------------------------------------------------------

# Required-reason API categories a binary uses: the scan of build-native.sh (keep the two in
# step). Prints one category per line; fails when the binary cannot be read.
used_categories() {
    local bin=$1 undef text
    # shellcheck disable=SC2016 # a literal $ in the symbol suffix
    undef=$(nm -u -arch all "$bin" 2>/dev/null | sed 's/\$INODE64$//' | sort -u) || return 1
    text=$(strings -a "$bin") || return 1
    sym() { grep -Eq "^_($1)\$" <<<"$undef"; }
    selector() { grep -Eqx "$1" <<<"$text"; }
    if sym 'stat|fstat|lstat|fstatat|getattrlist|getattrlistbulk|fgetattrlist|getattrlistat' ||
        sym 'NSFileCreationDate|NSFileModificationDate|NSURLCreationDateKey|NSURLContentModificationDateKey' ||
        selector 'fileModificationDate|attributesOfItemAtPath:error:'; then
        echo FileTimestamp
    fi
    if sym 'statfs|statvfs|fstatfs|fstatvfs|getattrlist|fgetattrlist|getattrlistat' ||
        sym 'NSFileSystemFreeSize|NSFileSystemSize|NSURLVolume(Available|Total)Capacity[A-Za-z]*Key' ||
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

check_tree() { # check_tree SDK TREE
    local sdk=$1 tree=$2 archs
    archs=$(archs_of "$sdk" | tr ' ' '\n' | sort | tr '\n' ' ')
    [ "$(lipo -archs "$tree/Frameworks/_ssl.framework/_ssl" | tr ' ' '\n' | sort | tr '\n' ' ')" = "$archs" ] ||
        die "extension modules are not built for $archs ($sdk)"
    nm -gU "$tree/Frameworks/python3_ios.framework/python3_ios" | grep -q ' _python3_main$' ||
        die "python3_ios does not export python3_main ($sdk)"
    grep -aq "$PY_VERSION" "$tree/Frameworks/Python.framework/Python" || die "Python is not $PY_VERSION ($sdk)"
    local name lib=$tree/python/lib/python$PY_MINOR
    local inits
    inits=$(nm -gU -arch all "$tree/Frameworks/Python.framework/Python") || die "cannot read Python.framework ($sdk)"
    for name in $DROPPED_MODULES; do
        [ ! -e "$tree/Frameworks/$name.framework" ] && [ -z "$(find "$lib/lib-dynload" -name "$name.*")" ] ||
            die "the dropped module $name is still there ($sdk)"
        ! grep -q " _PyInit_$name\$" <<<"$inits" || die "the dropped module $name is built into Python ($sdk)"
    done
    for name in pwd grp readline _ctypes; do
        grep -q "^    '$name',\$" "$lib/_duskcode_absent.py" || die "$name is not listed as absent ($sdk)"
    done
    for name in os json _json; do
        ! grep -q "^    '$name',\$" "$lib/_duskcode_absent.py" || die "the shipped $name is listed as absent ($sdk)"
    done
    for name in $STDLIB_EXCLUDES; do
        [ "$name" = lib-dynload ] && continue # made again, holding only .fwork files
        [ ! -e "$lib/$name" ] || die "the excluded $name is still in the standard library ($sdk)"
    done
    [ -z "$(find "$tree/python" -name '*.so')" ] || die "a bare .so is left in the standard library ($sdk)"
    [ -f "$tree/python/lib/python$PY_MINOR/__pycache__/os.cpython-${PY_MINOR/./}.pyc" ] ||
        die "the standard library is not precompiled ($sdk)"
}

# --- Main --------------------------------------------------------------------------------------

log "Work directory: $WORK"
archive=$(fetch "$PY_URL" "$PY_SHA256")
mkdir -p "$BUILD/support"
tar -xzf "$archive" -C "$BUILD/support"
SUPPORT=$BUILD/support/Python.xcframework
[ -f "$SUPPORT/Info.plist" ] || die "unexpected layout in $(basename "$archive")"
grep -q "Python version: $PY_VERSION" "$BUILD/support/VERSIONS" || die "the support package is not Python $PY_VERSION"

STAGING=$BUILD/out
for sdk in $PLATFORMS; do
    log "Python $PY_VERSION ($sdk)"
    tree=$STAGING/$sdk
    mkdir -p "$tree/Frameworks"
    # Without its headers: they are only needed to build the shim.
    make_framework "$sdk" "$tree/Frameworks/Python.framework" Python "$PY_VERSION" \
        "$SUPPORT/$(slice_of "$sdk")/Python.framework/Python"
    install_stdlib "$SUPPORT" "$tree"
    install_platform_files "$SUPPORT" "$sdk" "$tree"
    frameworks_for_extensions "$sdk" "$tree"
    compile_shim "$SUPPORT" "$sdk" "$tree"
    absent_modules "$tree"
    "$HOST_PYTHON" -I -m compileall -q -j 0 --invalidation-mode unchecked-hash \
        -x '/lib-dynload/' "$tree/python/lib/python$PY_MINOR" >"$BUILD/compileall-$sdk.log" 2>&1 ||
        die "the standard library does not compile, see $BUILD/compileall-$sdk.log"
    check_tree "$sdk" "$tree"
    if [ -n "${DUSK_NATIVE_SIGN:-}" ]; then
        for framework in "$tree"/Frameworks/*.framework; do
            codesign --timestamp --force --sign "$DUSK_NATIVE_SIGN" "$framework" ||
                die "codesign failed: $framework"
        done
    fi
done

rm -rf "$OUT"
mkdir -p "$(dirname "$OUT")"
mv "$STAGING" "$OUT"
echo "$STAMP" >"$OUT/.stamp"
log "Python is in $OUT"
