#!/bin/bash
# Installs Eris, or updates it:
#   curl -fsSL https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/install.sh | bash
set -euo pipefail

repo=x4ynul/Eris-AI-voice-assistant
data="$HOME/Library/Application Support/Eris"
models=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0

say() { printf '\033[1;36m%s\033[0m\n' "$1"; }
fail() { printf '\033[1;31m%s\033[0m\n' "$1" >&2; exit 1; }

# fetch URL FILE SHA256: resumes a partial download, and only keeps a file that matches.
fetch() {
  if [ -f "$2" ]; then return; fi
  curl -fL --progress-bar -C - -o "$2.part" "$1"
  if ! echo "$3  $2.part" | shasum -a 256 -c --status; then
    mv "$2.part" "$2.bad"
    fail "$(basename "$2") did not download correctly. Run the installer again."
  fi
  mv "$2.part" "$2"
}

need_tools() {
  if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install || true
    fail "Apple's command line tools are needed first. Click Install in the window that opened, then run this again."
  fi
}

main() {
  [ "$(uname -sm)" = "Darwin arm64" ] || fail "Eris needs a Mac with Apple silicon."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || fail "Eris needs macOS 15 or later."

  # In a checkout, build what is there. Piped from curl there is none, so get the latest release, which needs no developer tools.
  local source app tag
  source="$(cd "$(dirname "${BASH_SOURCE[0]:-/}")" && pwd)"
  tag=
  if [ ! -f "$source/Sources/main.swift" ]; then
    source="$(mktemp -d)"
    tag="${ERIS_VERSION:-$(curl -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/$repo/releases/latest")}" # such as v1.1.0
    tag="${tag##*/}"
    if [[ ! "$tag" =~ ^v[0-9.]+$ ]]; then # nothing released yet
      tag=
      need_tools
      curl -fsSL "https://github.com/$repo/archive/refs/heads/main.tar.gz" | tar -xz -C "$source" --strip-components 1
    fi
  fi
  if [ -z "$tag" ]; then
    need_tools
    say "Building Eris"
    "$source/build.sh"
    app="$source/build/Eris.app"
  else
    say "Downloading Eris ${tag#v}"
    app="$source/Eris.app"
    curl -fL --progress-bar -o "$app.zip" "https://github.com/$repo/releases/download/$tag/Eris.app.zip" &&
      ditto -xk "$app.zip" "$source" 2>/dev/null && codesign --verify --strict "$app" 2>/dev/null ||
      fail "Eris did not download correctly. Run the installer again."
    "$app/Contents/MacOS/Eris" --self-check || fail "Eris does not work correctly on this Mac, so nothing was installed. Please report the line above: https://github.com/$repo/issues"
  fi

  say "Setting up the voice (about 400 MB the first time)"
  mkdir -p "$data/voice"
  local uv
  uv="$(command -v uv || true)"
  if [ -z "$uv" ]; then
    uv="$data/bin/uv"
    [ -x "$uv" ] || curl -LsSf https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="$data/bin" sh
  fi
  [ -x "$data/voice/.venv/bin/python" ] || "$uv" venv -q --python 3.13 "$data/voice/.venv"
  "$uv" pip install -q --python "$data/voice/.venv/bin/python" kokoro-onnx==0.6.1
  fetch "$models/kokoro-v1.0.onnx" "$data/voice/kokoro-v1.0.onnx" 7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5
  fetch "$models/voices-v1.0.bin" "$data/voice/voices-v1.0.bin" bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d

  pkill -x Eris && sleep 1 || true
  local next="and will ask you a few questions"
  if [ -d "$HOME/Applications/Eris.app" ]; then next="and up to date"; fi
  mkdir -p "$HOME/Applications"
  ditto "$app" "$HOME/Applications/Eris.app"
  open "$HOME/Applications/Eris.app"
  say "Done. Eris is in your Applications folder, $next."
}

main "$@"
