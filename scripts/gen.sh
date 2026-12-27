#!/usr/bin/env bash
# Make Viche.xcodeproj from project.yml (needs xcodegen: brew install xcodegen).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || { echo "viche: xcodegen is missing (brew install xcodegen)" >&2; exit 1; }
xcodegen generate --quiet
