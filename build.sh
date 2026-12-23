#!/bin/bash
# Build Audio Doctor.app from the SwiftPM workspace.
#
# SPM emits a bare executable; a menu-bar app needs a real .app bundle so the
# Info.plist (LSUIElement, Bluetooth usage string) is honoured. This wraps the
# binary into one and signs it (Vendor/ClaudeMacWidget/sign.sh says how).
#
# Usage:
#   ./build.sh              release build -> ./Audio Doctor.app
#   ./build.sh --install    also copy to ~/Applications (what Spotlight and login use)
#   ./build.sh --run        build and open the repo copy
#   ./build.sh --dev [args] debug build as a separate app (own bundle id and
#                           settings), launched with [args], auto-quits after
#                           AUDIODOC_DEV_AUTOQUIT seconds (default 600)
#   ./build.sh --dev-stop   quit the dev instance
#   ./build.sh --test       run the self-test

set -euo pipefail
cd "$(dirname "$0")"
source ./sdk.sh   # an SDK the command line tools can build SwiftUI with
source Vendor/ClaudeMacWidget/sign.sh   # app_sign, so macOS keeps the permissions it was given

# Vendor/ClaudeMacKit is a copy of the kit. When the kit sits beside this repo,
# say so if the copy has drifted. A warning only: a fresh clone has no kit.
if [[ -x ../claude-mac-kit/scripts/kit-sync.sh ]]; then
    ../claude-mac-kit/scripts/kit-sync.sh --check "$(pwd)" >/dev/null ||
        echo "[build] WARN: Vendor/ClaudeMacKit differs from ../claude-mac-kit; run ../claude-mac-kit/scripts/kit-sync.sh"
fi

APP="Audio Doctor.app"
EXEC="audio-doctor"
INSTALL_DIR="${HOME}/Applications/${APP}"
DEV_DIR=".build/dev/Audio Doctor Dev.app"
DEV_EXEC="audio-doctor-dev"
VERSION="$(cat VERSION)"

stamp() {   # <Info.plist>: VERSION is the one place the version is written
    plutil -replace CFBundleShortVersionString -string "${VERSION}" "$1"
    plutil -replace CFBundleVersion -string "${VERSION}" "$1"
}

# The app draws its own icon (IconArt.swift); render it and pack it as .icns.
bundle_icon() {
    local bin="$1" bundle="$2"
    rm -rf .build/AppIcon.iconset
    "${bin}" --render-icon .build/AppIcon.iconset
    iconutil -c icns -o .build/AppIcon.icns .build/AppIcon.iconset
    mkdir -p "${bundle}/Contents/Resources"
    cp -f .build/AppIcon.icns "${bundle}/Contents/Resources/AppIcon.icns"
}

mode="${1:-}"
case "$mode" in
    --test)
        swift build -c debug -q
        exec ".build/debug/${EXEC}" --self-test
        ;;
    --dev-stop)
        pkill -x "${DEV_EXEC}" && echo "[build] dev instance stopped" || echo "[build] no dev instance running"
        exit 0
        ;;
    --dev)
        shift
        swift build -c debug -q
        rm -rf "${DEV_DIR}"
        mkdir -p "${DEV_DIR}/Contents/MacOS"
        cp -f ".build/debug/${EXEC}" "${DEV_DIR}/Contents/MacOS/${DEV_EXEC}"
        sed -e 's#dev\.audio-doctor\.menubar#dev.audio-doctor.menubar.dev#' \
            -e "s#<string>${EXEC}</string>#<string>${DEV_EXEC}</string>#" \
            -e 's#<string>Audio Doctor</string>#<string>Audio Doctor Dev</string>#g' \
            Resources/Info.plist > "${DEV_DIR}/Contents/Info.plist"
        stamp "${DEV_DIR}/Contents/Info.plist"
        bundle_icon ".build/debug/${EXEC}" "${DEV_DIR}"
        cp -f CHANGELOG.md "${DEV_DIR}/Contents/Resources/CHANGELOG.md"
        app_sign "${DEV_DIR}"
        pkill -x "${DEV_EXEC}" 2>/dev/null || true
        sleep 0.3
        open -n "${DEV_DIR}" --args --auto-quit "${AUDIODOC_DEV_AUTOQUIT:-600}" "$@"
        echo "[build] dev instance up (auto-quits); stop with ./build.sh --dev-stop"
        exit 0
        ;;
esac

swift build -c release -q
mkdir -p "${APP}/Contents/MacOS"
cp -f ".build/release/${EXEC}" "${APP}/Contents/MacOS/${EXEC}"
cp -f Resources/Info.plist "${APP}/Contents/Info.plist"
stamp "${APP}/Contents/Info.plist"
mkdir -p "${APP}/Contents/Resources"
cp -f CHANGELOG.md "${APP}/Contents/Resources/CHANGELOG.md"
bundle_icon ".build/release/${EXEC}" "${APP}"
app_sign "${APP}"
echo "[build] OK -> ${APP}"

if [[ "$mode" == "--install" ]]; then
    pkill -x "${EXEC}" 2>/dev/null || true
    sleep 0.3
    mkdir -p "$(dirname "${INSTALL_DIR}")"
    rsync -a --delete "${APP}/" "${INSTALL_DIR}/"
    # The widget goes into the installed copy only: two bundles with the same
    # widget would both register it. The app runs without it if it fails.
    Widget/build-widget.sh "${INSTALL_DIR}" || echo "[build] WARN: widget not built; app installed without it"
    app_sign "${INSTALL_DIR}"
    open "${INSTALL_DIR}"
    echo "[build] installed and launched: ${INSTALL_DIR}"
elif [[ "$mode" == "--run" ]]; then
    pkill -x "${EXEC}" 2>/dev/null || true
    sleep 0.3
    open "${APP}"
fi
