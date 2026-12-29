#!/bin/bash
# Runs install.sh in a pretend home, with a pretend GitHub, uv, open and pkill. It needs a built app, and touches nothing of the real one.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
place="$(mktemp -d)"
trap 'rm -rf "$place"' EXIT
export HOME="$place/home" SITE="$place/site"
mkdir -p "$HOME" "$SITE" "$place/bin" "$place/empty"
data="$HOME/Library/Application Support/Eris" app="$HOME/Applications/Eris.app"
python="$(command -v python3)"
export REAL_PYTHON="$python"

stub() { cat > "$place/bin/$1"; chmod +x "$place/bin/$1"; }
stub curl <<'E'
#!/bin/bash
out= url=
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift;; -H|-w|-C) shift;; http*) url="$1";; esac; shift; done
case "$url" in
  */releases/latest) echo "https://github.com/x/releases/tag/$(cat "$SITE/latest")";;
  */releases/tags/*) cat "$SITE/release.json";;
  */Eris.app.zip) cp "$SITE/Eris.app.zip" "$out";;
  */main/voice/requirements.txt) cp voice/requirements.txt "$out";;
  *) echo "unexpected download: $url" >&2; exit 22;;
esac
E
stub uv <<'E'
#!/bin/bash
echo "$*" >> "$SITE/uv.log"
if [ "$1" = venv ]; then mkdir -p "${!#}/bin"; ln -s "$REAL_PYTHON" "${!#}/bin/python"; mkdir "${!#}/lib"; exit; fi
[ ! -e "$SITE/uv-fails" ]
E
stub open <<'E'
#!/bin/bash
[ -e "$SITE/app-fails" ] || touch "$SITE/running"
E
stub pkill <<'E'
#!/bin/bash
rm -f "$SITE/running"
E
stub pgrep <<'E'
#!/bin/bash
[ -e "$SITE/running" ]
E
export PATH="$place/bin:$PATH"

# The voice files are large, so the installer only finds that they are there. In place of the voice package, "broken" is looked for.
mkdir -p "$data/voice"
touch "$data/voice/kokoro-v1.0.onnx" "$data/voice/voices-v1.0.bin"
sed -E 's|"(\$[a-z_]+)(/.venv)?/bin/python" -I -c .import kokoro_onnx.|[ -e "\1\2/bin/python" -a ! -e "\1\2/broken" ]|' install.sh > "$place/empty/install.sh"
if grep -q "import kokoro_onnx" "$place/empty/install.sh"; then echo "install: the test no longer fits install.sh"; exit 1; fi

release() { # VERSION: a new one on the pretend GitHub. The self-check of the real app is run once below, not every time.
  local new="$place/make/Eris.app"
  rm -rf "$place/make"
  mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources"
  cp build/Eris.app/Contents/Info.plist "$new/Contents/"
  cp voice/requirements.txt "$new/Contents/Resources/"
  printf '#!/bin/bash\n# %s\nexit %s\n' "$1" "${2:-0}" > "$new/Contents/MacOS/Eris"
  chmod +x "$new/Contents/MacOS/Eris"
  codesign --force --sign - "$new" 2>/dev/null
  ditto -c -k --keepParent "$new" "$SITE/Eris.app.zip"
  echo "v$1" > "$SITE/latest"
  record "sha256:$(shasum -a 256 "$SITE/Eris.app.zip" | cut -d' ' -f1)"
}
record() { printf '{"body":null,"assets":[{"name":"other","digest":"sha256:0"},{"name":"Eris.app.zip","digest":%s}]}' "$([ -n "$1" ] && echo "\"$1\"" || echo null)" > "$SITE/release.json"; }
run() { bash -s "$@" < "$place/empty/install.sh" > "$place/out.txt" 2>&1; }
is() { grep -q "# $1\$" "$app/Contents/MacOS/Eris" && codesign --verify --strict "$app" 2>/dev/null; }
right() { if ! eval "$2"; then echo "install: $1"; cat "$place/out.txt"; exit 1; fi; }
refuses() { # WHAT SAYS: nothing may have changed, and the old one must still be running
  if run; then echo "install: went on with $1"; cat "$place/out.txt"; exit 1; fi
  right "$1: the old version is untouched" "is $now && [ -e '$SITE/running' ]"
  right "$1: says why" "grep -q '$2' '$place/out.txt'"
}

release 1.0.0
run || right "a first installation" false
right "a first installation" "is 1.0.0"
right "packages are checked" "grep -q -- --require-hashes '$SITE/uv.log'"
right "nothing to go back to" "! run back && grep -q 'no earlier version' '$place/out.txt'"

now=1.0.0
release 1.0.1
record "sha256:$(printf '0%.0s' {1..64})"; refuses "a changed download" "did not download correctly"
record ""; refuses "no checksum" "did not say how to check"
release 1.0.1 1; refuses "a failed self-check" "does not work correctly"
release 1.0.1
echo >> "$data/voice/.venv/requirements.txt"; touch "$SITE/uv-fails" "$data/voice/.venv/old"
if run; then right "went on without the packages" false; fi
right "failed packages leave the old voice and app" "is 1.0.0 && [ -e '$data/voice/.venv/old' ]"
mv "$SITE/uv-fails" "$place/x"

run || right "an update" false
right "an update" "is 1.0.1 && [ ! -e '$data/voice/.venv/old' ] && [ ! -e '$data/voice/.venv-new' ] && [ ! -e '$HOME/Applications/.eris-new' ]"
calls="$(wc -l < "$SITE/uv.log")"
run || right "the same version again" false
right "the same packages are not installed again" "[ $calls -eq \$(wc -l < '$SITE/uv.log') ]"
touch "$data/voice/.venv/broken"
run || right "a damaged voice" false
right "a damaged voice is set up again" "[ ! -e '$data/voice/.venv/broken' ]"
# Stopped between the two last steps: the staged app is the old one, and the archive not kept yet.
mkdir "$HOME/Applications/.eris-new"
ditto -xk "$data/previous.zip" "$HOME/Applications/.eris-new"
mv "$data/previous.zip" "$data/previous.zip.new"
run || right "after an interruption" false
right "an interruption at the very end keeps the way back" "[ -f '$data/previous.zip' ]"
exec 8>> "$data/installing"
/usr/bin/perl -e 'open(my $file, ">>&=", 8); exit !flock($file, 6)'
right "only one at a time" "! run 8>&- && grep -q 'already running' '$place/out.txt' && is 1.0.1"
exec 8>&-
run back || right "going back" false
right "going back, also after installing the same version twice" "is 1.0.0"
run back || right "forward again" false
right "forward again" "is 1.0.1"

echo >> "$app/Contents/Resources/requirements.txt" # damaged
run || right "over a damaged app" false
right "a damaged app does not take the place of the one before" "is 1.0.1 && run back && is 1.0.0 && run back"

release 1.0.2; touch "$SITE/app-fails"
right "says how to go back when the new one does not stay open" "! run && grep -q 'bash -s back' '$place/out.txt'"
mv "$SITE/app-fails" "$place/x"
run back || right "back from a broken version" false
right "back from a broken version" "is 1.0.1"
right "nothing else was left behind" "[ \"\$(ls -A '$HOME/Applications')\" = Eris.app ] && [ -z \"\$(find '$data' -name '*.new' -o -name '*-new' -o -name '*.part')\" ]"
right "the real app brings its list of packages" "cmp -s '$root/voice/requirements.txt' '$root/build/Eris.app/Contents/Resources/requirements.txt'"
bash tests/remove.sh
echo "install passed"
