#!/usr/bin/env bash
# Fails unless all manifests, the bots package and the changelog carry the given version.
set -euo pipefail
version="$1"
status=0
for file in resources/\[rs\]/*/fxmanifest.lua; do
  grep -qF "version '$version'" "$file" || { echo "$file is not at $version"; status=1; }
done
grep -qF "\"version\": \"$version\"" bots/package.json || { echo "bots/package.json is not at $version"; status=1; }
grep -qF "## $version" CHANGELOG.md || { echo "CHANGELOG.md has no section for $version"; status=1; }
exit "$status"
