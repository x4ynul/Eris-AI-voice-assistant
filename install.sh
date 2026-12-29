#!/bin/bash
# Installs Eris, or updates it:
#   curl -fsSL https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/install.sh | bash
# To go back to the version before the last update, write "bash -s back" at the end instead of "bash".
# To uninstall it, write "bash -s remove": it shows what goes to the Trash, asks, and keeps your notes and conversations. "bash -s remove everything" takes those, too.
# Everything is downloaded and checked first. The old app stays as it is until the new one takes its place in one step.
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

# The checksum that GitHub recorded when the app was uploaded.
recorded() {
  local token=()
  if [ -n "${CI:-}" ] && [ -n "${GH_TOKEN:-}" ]; then token=(-H "Authorization: Bearer $GH_TOKEN"); fi # GitHub's own machines share a small allowance
  curl -fsSL ${token[@]+"${token[@]}"} "https://api.github.com/repos/$repo/releases/tags/$1" |
    /usr/bin/jq -r '.assets[] | select(.name == "Eris.app.zip").digest // empty' | sed -n 's/^sha256://p'
}

find_uv() {
  uv="$(command -v uv || true)"
  if [ -n "$uv" ]; then return; fi
  uv="$data/bin/uv"
  if [ -x "$uv" ]; then return; fi
  mkdir -p "$data/bin"
  fetch https://github.com/astral-sh/uv/releases/download/0.13.7/uv-aarch64-apple-darwin.tar.gz "$work/uv.tar.gz" 81b811b57e4624df7ed3aac148e0359100d9962f3d9dce00aec533dc2e086731
  tar -xzf "$work/uv.tar.gz" -C "$work"
  mv "$work/uv-aarch64-apple-darwin/uv" "$uv"
}

# prepare_voice APP: Python with exactly the packages that this version was tested with, set up beside the one in use. Leaves new_voice empty if that one will do.
prepare_voice() {
  local list="$1/Contents/Resources/requirements.txt" works=
  if "$voice/.venv/bin/python" -I -c 'import kokoro_onnx' 2>/dev/null; then works=1; fi
  if [ ! -f "$list" ]; then # 1.2.2 and older came without a list, and work with any of these
    if [ -n "$works" ]; then return; fi
    list="$work/requirements.txt"
    curl -fsSL -o "$list" "https://raw.githubusercontent.com/$repo/main/voice/requirements.txt"
  fi
  if [ -n "$works" ] && cmp -s "$list" "$voice/.venv/requirements.txt"; then return; fi
  new_voice="$voice/.venv-new"
  rm -rf "$new_voice"
  "$uv" venv -q --python 3.13 "$new_voice"
  "$uv" pip install -q --python "$new_voice/bin/python" --only-binary :all: --require-hashes -r "$list"
  "$new_voice/bin/python" -I -c 'import kokoro_onnx' || fail "The voice did not load, so nothing was changed."
  cp "$list" "$new_voice/requirements.txt"
}

# swap NEW PLACE: in one step, so there is never a moment without either. What was there ends up at NEW.
swap() {
  if [ ! -e "$2" ]; then
    mv "$1" "$2"
    return
  fi
  local python="$voice/.venv/bin/python"
  if [ -n "$new_voice" ]; then python="$new_voice/bin/python"; fi
  "$python" -I -c '
import ctypes, os, sys
system = ctypes.CDLL(None, use_errno=True)
if system.renamex_np(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 2):  # RENAME_SWAP
    sys.exit(os.strerror(ctypes.get_errno()))' "$1" "$2" || fail "$(basename "$2") could not be replaced. The old one is still there."
}

# remove [everything]: moves Eris to the Trash, after showing exactly what. Nothing is deleted.
remove() {
  local all=() found=() one answer= trash prefs="$HOME/Library/Preferences/app.eris.assistant.plist"
  case "${1:-}" in ''|everything) ;; *) fail "I only know “remove” and “remove everything”. Nothing was changed.";; esac
  [[ "$HOME" == /?* ]] || fail "I can't tell where your home folder is, so nothing was changed."
  # Eris's settings and the program that runs belong to the account, wherever HOME points.
  [ "$HOME" -ef "$(dscl /Search -read "/Users/$(id -un)" NFSHomeDirectory | sed 's/^NFSHomeDirectory: *//' | tr -d '\n' | sed 's/^ *//')" ] || fail "HOME isn't the home folder of this account, so nothing was changed."
  all=("$HOME/Applications/Eris.app" "$HOME/Applications/.eris-new")
  if [ "${1:-}" = everything ]; then
    all+=("$data" "$prefs")
  else
    for one in bin previous.zip previous.zip.new voice/.venv voice/.venv-new voice/kokoro-v1.0.onnx voice/kokoro-v1.0.onnx.part voice/voices-v1.0.bin voice/voices-v1.0.bin.part; do all+=("$data/$one"); done
  fi
  for one in "${all[@]}"; do if [ -e "$one" ] || [ -L "$one" ]; then found+=("$one"); fi; done
  [ ${#found[@]} -gt 0 ] || fail "There is nothing of Eris to remove."
  if [ -d "$data" ]; then
    exec 9>> "$data/installing"
    /usr/bin/perl -e 'open(my $file, ">>&=", 9); exit !flock($file, 6)' || fail "The installer is running in another window."
  fi

  say "This goes to the Trash:"
  printf '  %s\n' "${found[@]}"
  if [ "${1:-}" = everything ]; then
    say "With it go your notes, conversations, skills and settings."
  else
    say "This stays: your notes, conversations, skills, voices you added and settings, in $data"
  fi
  printf '%s\n' "The folder $HOME/Eris stays, and so do Eris's keys in your keychain: without them, private notes can't be opened again."
  printf 'Type yes to go on: '
  read -r answer < /dev/tty || true # piped from curl, this script is what comes in
  [ "$answer" = yes ] || fail "Nothing was changed."

  pkill -x Eris || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x Eris >/dev/null || break
    sleep 0.5
  done
  mkdir -p "$HOME/.Trash"
  trash="$(mktemp -d "$HOME/.Trash/Eris $(date +%Y-%m-%d) XXXXXX")" || fail "I can't reach the Trash, so nothing was changed."
  for one in "${found[@]}"; do
    if [ "$one" = "$prefs" ]; then # macOS holds the settings itself, and would write a moved file again
      cp "$one" "$trash/" && defaults delete app.eris.assistant || fail "The settings could not be removed. What is gone already is in the Trash."
    else
      mv "$one" "$trash/" || fail "$one could not be moved. What is gone already is in the Trash."
    fi
  done
  say "Done. It is in the Trash, in “$(basename "$trash")”. If Eris still stands in System Settings, General, Login Items, you can remove it there."
}

main() {
  if [ "${1:-}" = remove ]; then
    shift
    remove "$@"
    return
  fi
  [ "$(uname -sm)" = "Darwin arm64" ] || fail "Eris needs a Mac with Apple silicon."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || fail "Eris needs macOS 15 or later."
  local source app tag= sum installed="$HOME/Applications/Eris.app" stage="$HOME/Applications/.eris-new" kept="$data/previous.zip"
  voice="$data/voice" new_voice= uv=
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  mkdir -p "$voice" "$HOME/Applications"
  exec 9>> "$data/installing" # the system lets go of it when this script ends, however it ends
  /usr/bin/perl -e 'open(my $file, ">>&=", 9); exit !flock($file, 6)' || fail "The installer is already running in another window."
  # Interrupted right after the new app took its place: what is staged is the one before, and so is the archive that was not kept yet.
  if [ -d "$stage/Eris.app" ] && ditto -xk "$kept.new" "$work/before" 2>/dev/null && cmp -s "$work/before/Eris.app/Contents/MacOS/Eris" "$stage/Eris.app/Contents/MacOS/Eris"; then
    mv "$kept.new" "$kept"
  fi

  # In a checkout, build what is there. Piped from curl there is none, so get the latest release, which needs no developer tools.
  source="$(cd "$(dirname "${BASH_SOURCE[0]:-/}")" && pwd)"
  if [ "${1:-}" = back ]; then
    [ -f "$kept" ] || fail "There is no earlier version to go back to."
    say "Going back to the version before"
    ditto -xk "$kept" "$work"
    app="$work/Eris.app"
  else
    if [ ! -f "$source/Sources/main.swift" ]; then
      source="$work/source"
      mkdir "$source"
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
      app="$work/Eris.app"
      sum="$(recorded "$tag")" || true
      [ -n "$sum" ] || fail "GitHub did not say how to check the download, so nothing was changed. Try again in an hour."
      fetch "https://github.com/$repo/releases/download/$tag/Eris.app.zip" "$app.zip" "$sum"
      ditto -xk "$app.zip" "$work"
    fi
  fi
  codesign --verify --strict "$app" 2>/dev/null || fail "This copy of Eris is damaged, so nothing was changed. Run the installer again."
  if [ "$app" = "$work/Eris.app" ]; then # build.sh has done this for a new build
    "$app/Contents/MacOS/Eris" --self-check || fail "Eris does not work correctly on this Mac, so nothing was changed. Please report the line above: https://github.com/$repo/issues"
  fi

  say "Setting up the voice (about 400 MB the first time)"
  find_uv
  prepare_voice "$app"
  fetch "$models/kokoro-v1.0.onnx" "$voice/kokoro-v1.0.onnx" 7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5
  fetch "$models/voices-v1.0.bin" "$voice/voices-v1.0.bin" bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d

  # The new app goes beside the old one, and the old one into an archive: a second Eris.app would confuse macOS.
  local next="and will ask you a few questions" is_other=
  rm -rf "$stage"
  mkdir "$stage"
  ditto "$app" "$stage/Eris.app"
  codesign --verify --strict "$stage/Eris.app" 2>/dev/null || fail "The new app could not be copied, so nothing was changed. Is the disk full?"
  if [ -d "$installed" ]; then
    next="and up to date"
    if [ "${1:-}" = back ]; then next="as it was before the last update"; fi
    # Neither the same version again nor a damaged one may take the place of the one before.
    if ! cmp -s "$installed/Contents/MacOS/Eris" "$app/Contents/MacOS/Eris" && codesign --verify --strict "$installed" 2>/dev/null; then
      is_other=1
      ditto -c -k --keepParent "$installed" "$kept.new"
    fi
  fi

  pkill -x Eris || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x Eris >/dev/null || break
    sleep 0.5
  done
  if [ -n "$new_voice" ]; then
    swap "$new_voice" "$voice/.venv"
    rm -rf "$new_voice"
    new_voice=
  fi
  swap "$stage/Eris.app" "$installed"
  if [ -n "$is_other" ]; then mv "$kept.new" "$kept"; fi
  rm -rf "$stage"
  open "$installed" || true # what follows says so
  sleep 3
  if ! pgrep -x Eris >/dev/null; then
    [ -f "$kept" ] || fail "Eris did not stay open. Please report it: https://github.com/$repo/issues"
    fail "Eris did not stay open. To go back to the version before: curl -fsSL https://raw.githubusercontent.com/$repo/main/install.sh | bash -s back"
  fi
  say "Done. Eris is in your Applications folder, $next."
}

main "$@"
