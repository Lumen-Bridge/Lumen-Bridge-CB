#!/usr/bin/env bash
#
# Builds release artifacts locally and fills Github/release/<tag>/.
#
# Usage:
#   tools/release.sh v2.5.0-FC1 [--android] [--linux] [--windows]
#
# Android builds the signed fork APK and also downloads the official
# lm-chat-universal.apk from creator-mine/lm-chat unchanged. Linux and Windows
# are built from this fork.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
case "${1:-}" in
  -h|--help)
    sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac
TAG="${1:-}"
if [ -z "$TAG" ]; then
  echo "usage: $0 <tag> [--android] [--linux] [--windows]" >&2
  exit 2
fi
shift || true

WANT_ANDROID=0
WANT_LINUX=0
WANT_WINDOWS=0
while [ $# -gt 0 ]; do
  case "$1" in
    --android) WANT_ANDROID=1 ;;
    --linux) WANT_LINUX=1 ;;
    --windows) WANT_WINDOWS=1 ;;
    -h|--help)
      sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

if [ "$WANT_ANDROID$WANT_LINUX$WANT_WINDOWS" = "000" ]; then
  WANT_ANDROID=1
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) WANT_WINDOWS=1 ;;
    *) WANT_LINUX=1 ;;
  esac
fi

python3 "$ROOT/tools/release_version.py" validate "$TAG" >/dev/null
python3 "$ROOT/tools/release_version.py" check "$TAG"
VERSION="$(python3 "$ROOT/tools/release_version.py" parse "$TAG" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"
OUT="$ROOT/Github/release/$TAG"
mkdir -p "$OUT"
rm -f "$OUT"/SHA256SUMS "$OUT"/update.json

if [ -f "$ROOT/release-notes/$TAG.md" ]; then
  cp "$ROOT/release-notes/$TAG.md" "$OUT/release-notes.md"
fi

if [ "$WANT_ANDROID" = 1 ]; then
  FLUTTER="${FLUTTER_BIN:-}"
  if [ -z "$FLUTTER" ]; then
    for candidate in \
      "$HOME/opencode/.tooling/flutter/bin/flutter" \
      "$HOME/tools/flutter/bin/flutter" \
      "$(command -v flutter 2>/dev/null || true)"; do
      if [ -n "$candidate" ] && [ -x "$candidate" ]; then
        FLUTTER="$candidate"
        break
      fi
    done
  fi
  if [ -z "$FLUTTER" ]; then
    echo "flutter not found; set FLUTTER_BIN or add flutter to PATH" >&2
    exit 1
  fi
  echo "Building the fork APK…"
  ( cd "$ROOT" && "$FLUTTER" pub get && "$FLUTTER" build apk --release )
  rm -f "$OUT"/lm-chat-fork-*.apk
  cp "$ROOT/build/app/outputs/flutter-apk/app-release.apk" \
    "$OUT/lm-chat-fork-${VERSION}.apk"

  echo "Downloading the official APK…"
  release="$(curl -fsSL \
    https://api.github.com/repos/creator-mine/lm-chat/releases/latest)"
  url="$(printf '%s' "$release" \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next(a["browser_download_url"] for a in d["assets"] if a["name"] == "lm-chat-universal.apk"))')"
  rm -f "$OUT/lm-chat-universal.apk"
  curl -fsSL "$url" -o "$OUT/lm-chat-universal.apk"
fi

if [ "$WANT_LINUX" = 1 ] || [ "$WANT_WINDOWS" = 1 ]; then
  FLUTTER="${FLUTTER_BIN:-}"
  if [ -z "$FLUTTER" ]; then
    for candidate in \
      "$HOME/opencode/.tooling/flutter/bin/flutter" \
      "$HOME/tools/flutter/bin/flutter" \
      "$(command -v flutter 2>/dev/null || true)"; do
      if [ -n "$candidate" ] && [ -x "$candidate" ]; then
        FLUTTER="$candidate"
        break
      fi
    done
  fi
  if [ -z "$FLUTTER" ]; then
    echo "flutter not found; set FLUTTER_BIN or add flutter to PATH" >&2
    exit 1
  fi
  if [ -d "$HOME/tools/clang-root/usr/bin" ]; then
    export PATH="$HOME/tools/clang-root/usr/bin:$PATH"
    export LD_LIBRARY_PATH="$HOME/tools/clang-root/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  fi
  cd "$ROOT"
  "$FLUTTER" pub get
fi

if [ "$WANT_LINUX" = 1 ]; then
  echo "Building Linux bundle…"
  "$FLUTTER" build linux --release
  rm -f "$OUT"/lm-chat-*-linux-x64.tar.gz
  tar -czf "$OUT/lm-chat-${VERSION}-linux-x64.tar.gz" \
    -C build/linux/x64/release/bundle .
fi

if [ "$WANT_WINDOWS" = 1 ]; then
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
      echo "Building the Windows installer…"
      pwsh -NoProfile -File tools/build_windows_installer.ps1
      rm -f "$OUT"/lm-chat-setup-*.exe
      cp dist/lm-chat-setup-*.exe "$OUT/"
      ;;
    *)
      echo "Windows builds must run on Windows." >&2
      exit 1
      ;;
  esac
fi

python3 "$ROOT/tools/release_version.py" manifest "$TAG" \
  --assets-dir "$OUT" --out-dir "$OUT"

echo
echo "Release files: $OUT"
ls -lh "$OUT"
echo
echo "Create the release:"
echo "  https://github.com/ShorkAlartim/Colib-LMChat/releases/new?tag=$TAG"
