#!/usr/bin/env bash
# Packages the Windows release build into Sparq-Setup-<version>.exe (issue #217).
# Usage: bash installer/package.sh <version> [iscc path]
# Expects `flutter build windows --release` to have run in app/.
set -euo pipefail
version="${1:?version, e.g. 0.1.0}"
iscc="${2:-iscc}"
here="$(cd "$(dirname "$0")" && pwd)"
bundle="$here/../app/build/windows/x64/runner/Release"
[ -f "$bundle/study_app.exe" ] || { echo "No release build in $bundle" >&2; exit 1; }

# The app and its plugins link the Microsoft C++ runtime. A fresh Windows PC may not have it,
# so the DLLs go next to the exe (app-local deployment, allowed by Microsoft's redistribution terms).
sys="${WINDIR:-C:/Windows}/System32"
for dll in msvcp140.dll vcruntime140.dll vcruntime140_1.dll; do
  cp "$sys/$dll" "$bundle/"
done

# MSYS_NO_PATHCONV: Git Bash would otherwise rewrite the /D options as file paths.
MSYS_NO_PATHCONV=1 "$iscc" "/DAppVersion=$version" "/DSourceDir=$(cygpath -w "$bundle" 2>/dev/null || echo "$bundle")" "$(cygpath -w "$here/sparq.iss" 2>/dev/null || echo "$here/sparq.iss")"
ls -l "$here/Output/Sparq-Setup-$version.exe"
