#!/usr/bin/env bash
# Copies the shared web app (web/) into the public deployment repository.
#
# The public repository `war-cabinet-app` holds only the static web app, the
# synthetic tests, its Pages workflow and the README — no credentials, no
# campaign data, no intelligence records.
#
# Usage: tools/publish_web.sh /path/to/war-cabinet-app-clone
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="${1:?usage: tools/publish_web.sh <path to the public war-cabinet-app clone>}"
if [ ! -f "$TARGET/index.html" ]; then
  echo "Target does not look like the war-cabinet-app clone: $TARGET" >&2
  exit 1
fi
cp "$ROOT/web/index.html" "$ROOT/web/app.css" "$ROOT/web/app.js" "$ROOT/web/engine.js" "$ROOT/web/native.js" \
   "$ROOT/web/sw.js" "$ROOT/web/manifest.webmanifest" "$ROOT/web/unit-catalogue.txt" "$ROOT/web/version.json" \
   "$ROOT/web/package.json" "$TARGET/"
mkdir -p "$TARGET/icons" "$TARGET/tests"
cp "$ROOT/web/icons/icon.svg" "$TARGET/icons/"
cp "$ROOT/web/tests/run.mjs" "$TARGET/tests/run.mjs"
echo "Copied web/ to $TARGET."
echo "Next steps:"
echo "  1. If this is a new release, bump web/version.json and the VERSION line in web/sw.js together."
echo "  2. Commit and push the public repository:"
echo "     cd \"$TARGET\" && git add -A && git commit -m \"Update War Cabinet web app\" && git push"
echo "The Pages workflow verifies node tests/run.mjs and deploys on the push;"
echo "publishing a GitHub release v<version> on the public repo deploys again."
