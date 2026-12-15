#!/bin/bash
# Xcode build phase of the DuskCode target (project.yml): copies Python, built by
# scripts/build-python.sh for the SDK being built, into the app and signs its frameworks.
#
#   <App>.app/python/lib/python3.14/   the standard library (lib-dynload holds .fwork files)
#   <App>.app/Frameworks/*.framework   Python, the python3_ios shim and its pythonA…E stubs,
#                                      one framework per extension module
#
# Runs after the app's own frameworks are embedded and before the app is signed, like the
# install_python step of BeeWare's Xcode template.
set -euo pipefail

src=$SRCROOT/Packages/IOSSystem/Python/$PLATFORM_NAME
if [ ! -d "$src/Frameworks" ] || [ ! -d "$src/python" ]; then
    echo "error: Python for $PLATFORM_NAME is missing: run scripts/build-python.sh" >&2
    exit 1
fi
app=$TARGET_BUILD_DIR/$WRAPPER_NAME

rsync -a --delete "$src/python/" "$app/python/"
mkdir -p "$app/Frameworks"
for framework in "$src"/Frameworks/*.framework; do
    name=$(basename "$framework")
    rsync -a --delete "$framework/" "$app/Frameworks/$name/"
    if [ "${CODE_SIGNING_ALLOWED:-NO}" = YES ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
        # shellcheck disable=SC2086 # OTHER_CODE_SIGN_FLAGS is a list of flags
        /usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" ${OTHER_CODE_SIGN_FLAGS:-} \
            --timestamp=none --preserve-metadata=identifier,entitlements,flags \
            --generate-entitlement-der "$app/Frameworks/$name"
    fi
done
