#!/usr/bin/env bash
#
# Refreshes Github/Repo with a clean source tree and commits it.
# The original repository is not touched.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT/Github/Repo"
mkdir -p "$DEST"
if [ ! -d "$DEST/.git" ]; then
  git -C "$DEST" init -b main >/dev/null
fi

# Keep the staging repository's .git, replace everything else.
find "$DEST" -mindepth 1 -maxdepth 1 ! -name '.git' -exec rm -rf {} +
tar -C "$ROOT" \
  --exclude='./.git' \
  --exclude='./.dart_tool' \
  --exclude='./build' \
  --exclude='./dist' \
  --exclude='./Github' \
  --exclude='./.idea' \
  --exclude='./.gradle' \
  --exclude='./android/.kotlin' \
  --exclude='./android/.gradle' \
  --exclude='*.iml' \
  --exclude='./.flutter-plugins-dependencies' \
  --exclude='./android/key.properties' \
  --exclude='./android/local.properties' \
  --exclude='*.jks' \
  --exclude='*.keystore' \
  -cf - . | tar -C "$DEST" -xf -

git -C "$DEST" add -A
if git -C "$DEST" diff --cached --quiet; then
  echo "Github/Repo is already up to date."
else
  git -C "$DEST" \
    -c user.name="Colib-LMChat" \
    -c user.email="colib-lmchat@users.noreply.github.com" \
    commit -m "Colib-LMChat $(cat "$ROOT/VERSION" 2>/dev/null || echo release)"
  echo "Committed the current tree to Github/Repo."
fi

echo "Next:"
echo "  cd Github/Repo"
echo "  git remote add origin git@github.com:Lumen-Bridge/Lumen-Bridge-CB.git"
echo "  git push -u origin main"
