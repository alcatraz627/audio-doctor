#!/bin/bash
# Build the desktop widget into an app bundle, or draw it to pictures.
#
#   Widget/build-widget.sh <path to .app>
#   Widget/build-widget.sh --preview <folder>
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "${ROOT}/sdk.sh"
source "${ROOT}/Vendor/ClaudeMacWidget/build.sh"

W_MODULE=AudioDoctorWidget
W_ID=dev.audio-doctor.menubar.widget
W_NAME="Audio Doctor"
W_VERSION="$(cat "${ROOT}/VERSION")"
W_WORK="${ROOT}/.build"
W_ICON="${ROOT}/.build/AppIcon.icns"
W_READS=("/Library/Application Support/Audio Doctor/widget/" "/Library/Application Support/sys-monitor/shared/")
W_INTENTS=("NextOutput|Next output" "NextMic|Next microphone" "PauseHealing|Pause healing" "ResumeHealing|Resume healing")
W_SOURCES=(
    "${ROOT}/Widget/AudioWidget.swift"
    "${ROOT}/Sources/audio-doctor/Model/SoundState.swift"
    "${ROOT}/Vendor/ClaudeMacWidget/WidgetParts.swift"
    "${ROOT}/Vendor/ClaudeMacKit/AppCost.swift"
)

if [[ "${1:-}" == "--preview" ]]; then
    widget_preview "${2:?a folder}" "${ROOT}/Widget/Preview.swift"
else
    widget_build "${1:?the path to an .app}"
fi
