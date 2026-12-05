#!/bin/zsh
# Re-signs the embedded llama.framework (llama.cpp, the S1-mini runtime) with
# our identity. Required for the same two reasons as Sparkle's: library
# validation rejects a framework that is not signed by our team (llama.cpp
# ships ad-hoc signed), and notarization wants hardened runtime on every binary.
# The framework is a single dylib with no nested executables.
#
# Usage: sign-llama-framework.sh <app-bundle> <identity> [--timestamp]
set -euo pipefail

APP="$1"
IDENTITY="$2"
TS="${3:-}"

FW="$APP/Contents/Frameworks/llama.framework"
if [[ ! -d "$FW" ]]; then
    echo "error: $FW not found. make-app.sh embeds it before signing" >&2
    exit 1
fi
FLAGS=(--force --options runtime --sign "$IDENTITY")
[[ "$TS" == "--timestamp" ]] && FLAGS+=(--timestamp)
codesign "${FLAGS[@]}" "$FW"
