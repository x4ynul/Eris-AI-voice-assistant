#!/bin/bash
# Runs "install.sh remove" in a pretend home, with a pretend pkill, pgrep and defaults. It touches nothing of the real one.
set -euo pipefail
cd "$(dirname "$0")/.."
place="$(mktemp -d)"
trap 'rm -rf "$place"' EXIT
export HOME="$place/home" LOG="$place/log"
mkdir -p "$HOME" "$place/bin"
data="$HOME/Library/Application Support/Eris" app="$HOME/Applications/Eris.app" prefs="$HOME/Library/Preferences/app.eris.assistant.plist"
for name in pkill pgrep defaults; do printf '#!/bin/bash\necho "%s $*" >> "$LOG"\n[ %s != pgrep ]\n' $name $name > "$place/bin/$name"; chmod +x "$place/bin/$name"; done
printf '#!/bin/bash\necho "NFSHomeDirectory: ${ACCOUNT:-$HOME}"\n' > "$place/bin/dscl"; chmod +x "$place/bin/dscl"
export PATH="$place/bin:$PATH"
sed "s|< /dev/tty|< '$place/answer'|" install.sh > "$place/install.sh"
if grep -q "/dev/tty" "$place/install.sh"; then echo "remove: the test no longer fits install.sh"; exit 1; fi

fill() { mkdir -p "$app/Contents" "$data/voice/.venv" "$data/voice/added" "$data/conversations" "$HOME/Eris" "${prefs%/*}"; touch "$data/previous.zip" "$data/voice/kokoro-v1.0.onnx" "$data/voice/added/my.bin" "$data/memory.db" "$HOME/Eris/report.md" "$prefs"; }
run() { : > "$LOG"; echo "$1" > "$place/answer"; shift; bash "$place/install.sh" remove "$@" > "$place/out.txt" 2>&1; }
right() { if ! eval "$2"; then echo "remove: $1"; cat "$place/out.txt"; exit 1; fi; }
all() { find "$HOME" -not -name installing | sort; }

right "nothing there" "! run yes && grep -q 'nothing of Eris' '$place/out.txt'"
fill; before="$(all)"
right "a no changes nothing" "! run no && [ \"\$before\" = \"\$(all)\" ] && [ ! -s '$LOG' ]"
right "a no to everything changes nothing" "! run '' everything && [ \"\$before\" = \"\$(all)\" ] && [ ! -s '$LOG' ]"
right "a word it doesn't know changes nothing" "! run yes evrything && [ \"\$before\" = \"\$(all)\" ]"
right "another home than the account's changes nothing" "! ACCOUNT=/Users run yes everything && [ \"\$before\" = \"\$(all)\" ] && [ ! -s '$LOG' ]"
right "removes the app" "run yes && [ ! -e '$app' ] && [ ! -e '$data/voice/.venv' ] && [ ! -e '$data/previous.zip' ]"
right "keeps what is the user's" "[ -e '$data/memory.db' ] && [ -d '$data/conversations' ] && [ -e '$data/voice/added/my.bin' ] && [ -e '$HOME/Eris/report.md' ] && [ -e '$prefs' ] && ! grep -q defaults '$LOG'"
right "it is in the Trash" "[ -d \"\$(echo '$HOME'/.Trash/Eris*/Eris.app)\" ]"
right "shows each thing that goes" "grep -qF '  $app' '$place/out.txt' && grep -qF '  $data/voice/.venv' '$place/out.txt'"
fill
right "removes everything" "run yes everything && [ ! -e '$app' ] && [ ! -e '$data' ] && [ -e '$HOME/Eris/report.md' ] && grep -q 'defaults delete app.eris.assistant' '$LOG'"
right "everything is in the Trash" "ls '$HOME'/.Trash/Eris*/Eris/memory.db '$HOME'/.Trash/Eris*/app.eris.assistant.plist > /dev/null"
echo "remove passed"
