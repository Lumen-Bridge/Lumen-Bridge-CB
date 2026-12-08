#!/usr/bin/env bash
#
# Starts a release build in Lumen-Bridge-App.
#
# Usage:
#   tools/release.sh v2.5.0-FC4
#
# The tag must already exist in Lumen-Bridge-CB and match pubspec.yaml,
# VERSION and lib/app_version.dart. APK, EXE, Linux and checksums are built
# and published by the App repository workflow.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${1:-}"
if [ -z "$TAG" ] || [ "$TAG" = "-h" ] || [ "$TAG" = "--help" ]; then
  sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
  [ -n "$TAG" ] || exit 2
  exit 0
fi

python3 "$ROOT/tools/release_version.py" validate "$TAG" >/dev/null
python3 "$ROOT/tools/release_version.py" check "$TAG"

if ! git -C "$ROOT" rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  echo "warning: tag $TAG is not created locally; create and push it first" >&2
fi

gh workflow run release.yml \
  -R Lumen-Bridge/Lumen-Bridge-App \
  -f "tag=$TAG"

echo "Started Lumen-Bridge-App release for $TAG"
echo "Watch: https://github.com/Lumen-Bridge/Lumen-Bridge-App/actions"
