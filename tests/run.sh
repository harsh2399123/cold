#!/usr/bin/env bash
# End-to-end tests for cold, using a local folder as the store, in a throwaway HOME.
#   bash tests/run.sh
set -uo pipefail
COLD="$(cd "$(dirname "$0")/.." && pwd)/cold"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_DATA_HOME="$T/home/.local/share"
# Guard: every path this suite touches lives under its own temp folder, never your real files.
case "$T" in "${TMPDIR:-/tmp}"/*|/tmp/*|/var/folders/*|/private/var/folders/*) ;; *) echo "unexpected temp dir $T" >&2; exit 1 ;; esac
case "$HOME" in "$T"/*) ;; *) echo "HOME is not inside the temp dir" >&2; exit 1 ;; esac
mkdir -p "$HOME/.config/cold" "$T/store"
cat > "$HOME/.config/cold/config" <<EOF
COLD_REMOTE=
COLD_DIR=$T/store
COLD_MIN_FREE_GB=0
EOF
cd "$T"
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok    $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }
check() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi; }
refused() { local name="$1"; shift; if "$COLD" "$@" >/dev/null 2>&1; then bad "$name (was not refused)"; else ok "$name"; fi; }

mkproj() { mkdir -p "$1/sub"; echo "hello $1" > "$1/a.txt"; head -c 20000 /dev/urandom > "$1/sub/b.bin"; }

# push a folder
mkproj "$HOME/work/old-site"
sum=$(cd "$HOME/work/old-site" && find . -type f -exec md5sum {} + | sort | md5sum)
check "push --yes moves a folder" "$COLD" push --yes "$HOME/work/old-site"
check "local copy is gone" test ! -e "$HOME/work/old-site"
check "pointer file left behind" grep -q "cold fetch $HOME/work/old-site" "$HOME/work/old-site.cold.txt"
check "copy is in the store" test -f "$T/store/$(date -u +%F)$HOME/work/old-site/sub/b.bin"
check "ls lists it" bash -c "'$COLD' ls | grep -q old-site"
check "verify says ok" "$COLD" verify

# fetch it back
check "fetch by search word" "$COLD" fetch old-site
check "restored with identical files" bash -c "cd '$HOME/work/old-site' && [ \"\$(find . -type f -exec md5sum {} + | sort | md5sum)\" = '$sum' ]"
check "pointer removed after fetch" test ! -e "$HOME/work/old-site.cold.txt"
check "cold copy kept after fetch" test -d "$T/store/$(date -u +%F)$HOME/work/old-site"
refused "fetch never overwrites" fetch old-site
check "fetch --to restores elsewhere" "$COLD" fetch old-site --to "$T/elsewhere"
check "  ...into that folder" test -f "$T/elsewhere/old-site/a.txt"

# push a single file
echo data > "$HOME/work/big.iso"
check "push a single file" "$COLD" push --yes "$HOME/work/big.iso"
check "file fetch via pointer name" "$COLD" fetch "$HOME/work/big.iso.cold.txt"
check "  ...file is back" grep -q data "$HOME/work/big.iso"

# answering no keeps the local copy
mkproj "$HOME/work/keep-me"
echo n | "$COLD" push "$HOME/work/keep-me" >/dev/null 2>&1
check "answer no keeps local copy" test -f "$HOME/work/keep-me/a.txt"

# safety
refused "refuses home folder" push --yes "$HOME"
mkdir -p "$HOME/.ssh" && echo k > "$HOME/.ssh/id"
refused "refuses ~/.ssh" push --yes "$HOME/.ssh"
refused "refuses a folder containing ~/.config/cold" push --yes "$HOME/.config"
mkproj "$HOME/work/repo" && git -C "$HOME/work/repo" init -q && git -C "$HOME/work/repo" add a.txt
refused "refuses a git repo with tracked files" push --yes "$HOME/work/repo"
mkproj "$HOME/work/busy"
(cd "$HOME/work/busy" && exec sleep 30) & busy=$!
sleep 0.3
refused "refuses a folder a program works in" push --yes "$HOME/work/busy"
kill $busy 2>/dev/null; wait $busy 2>/dev/null
mkproj "$HOME/secret-stuff"
COLD_PROTECT="$HOME/secret-stuff" "$COLD" push --yes "$HOME/secret-stuff" >/dev/null 2>&1 && bad "COLD_PROTECT honoured" || ok "COLD_PROTECT honoured"
refused "missing path" push --yes "$HOME/nope"
COLD_PROTECT="$HOME/secret-stuff/" "$COLD" push --yes "$HOME/secret-stuff" >/dev/null 2>&1 && bad "COLD_PROTECT with a trailing slash" || ok "COLD_PROTECT with a trailing slash"
mkproj "$HOME/work/real" && ln -s "$HOME/work/real" "$HOME/work/link"
refused "refuses a symlink argument" push --yes "$HOME/work/link"
check "  ...and its target is untouched" test -f "$HOME/work/real/a.txt"
refused "refuses the store itself" push --yes "$T/store"
mkdir -p "$T/outer" && COLD_DIR="$T/outer/store" "$COLD" push --yes "$T/outer" >/dev/null 2>&1 && bad "refuses a folder containing the store" || ok "refuses a folder containing the store"
# a checksum pass that cannot run must keep the local copy
mkdir -p "$T/fakebin" && cat > "$T/fakebin/rsync" <<EOF
#!/usr/bin/env bash
case " \$* " in *" -aHsn "*) echo "connection dropped" >&2; exit 255 ;; esac
exec $(command -v rsync) "\$@"
EOF
chmod +x "$T/fakebin/rsync"; mkproj "$HOME/work/flaky"
PATH="$T/fakebin:$PATH" "$COLD" push --yes "$HOME/work/flaky" >/dev/null 2>&1 && bad "failed verify keeps the local copy" || ok "failed verify keeps the local copy"
check "  ...folder still there" test -f "$HOME/work/flaky/sub/b.bin"
check "  ...logged as verify-failed" grep -q "verify-failed.*flaky" "$HOME/.local/share/cold/manifest.tsv"
COLD_MIN_FREE_GB=999999999 "$COLD" push --yes "$HOME/work/keep-me" >/dev/null 2>&1 && bad "low space stops push" || ok "low space stops push"
check "  ...and keeps the folder" test -d "$HOME/work/keep-me"

# auto rules
mkproj "$HOME/projects/stale" && mkproj "$HOME/projects/fresh"
find "$HOME/projects/stale" -exec touch -d '20 days ago' {} +
mkproj "$HOME/My Projects/old one"; find "$HOME/My Projects" -exec touch -d '30 days ago' {} +
mkproj "$HOME/Projects/other"; find "$HOME/Projects" -exec touch -d '30 days ago' {} +
printf '14d %s\n14d ~/My Projects/*\n' "$HOME/projects/*" > "$HOME/.config/cold/rules"
out=$("$COLD" auto)
check "auto dry run lists the stale project" grep -q "projects/stale" <<<"$out"
check "auto dry run skips the fresh one" bash -c "! grep -q 'projects/fresh' <<<'$out'"
check "auto dry run moves nothing" test -d "$HOME/projects/stale"
check "a rule with a space in the path works" grep -q "My Projects/old one" <<<"$out"
check "  ...and does not spill into other folders" bash -c "! grep -q '/Projects/other' <<<'$out'"
check "auto --apply moves it" "$COLD" auto --apply
check "  ...stale gone, pointer left" test -f "$HOME/projects/stale.cold.txt"
check "  ...fresh untouched" test -d "$HOME/projects/fresh"

echo "14d relative/*" > "$T/bad-rules"
COLD_RULES="$T/bad-rules" "$COLD" auto >/dev/null 2>&1 && bad "a bad rule fails cold auto" || ok "a bad rule fails cold auto"

# drafts: keep the newest 3
mkdir -p "$HOME/projects/fresh/drafts"
for i in 1 2 3 4 5; do mkdir "$HOME/projects/fresh/drafts/v$i"; echo "$i" > "$HOME/projects/fresh/drafts/v$i/f"
  find "$HOME/projects/fresh/drafts/v$i" -exec touch -d "$((10 - i)) hours ago" {} +; done
ln -s v5 "$HOME/projects/fresh/drafts/latest"; touch -h -d '2 days ago' "$HOME/projects/fresh/drafts/latest"
check "drafts --apply" "$COLD" drafts --apply "$HOME/projects"
check "  ...a symlink in drafts is left alone" test -L "$HOME/projects/fresh/drafts/latest"
check "  ...newest 3 stay" bash -c "ls '$HOME/projects/fresh/drafts' | tr '\n' ' ' | grep -qx 'latest v3 v4 v5 '"
check "  ...older ones are in the drafts store" test -f "$T/store/drafts/$(date -u +%F)$HOME/projects/fresh/drafts/v1/f"
check "  ...no pointer files for drafts" bash -c "! ls '$HOME/projects/fresh/drafts' | grep -q cold.txt"

# verify notices a missing cold copy
rm -rf "$T/store/$(date -u +%F)$HOME/projects/stale"
"$COLD" verify >/dev/null 2>&1 && bad "verify reports a missing copy" || ok "verify reports a missing copy"

check "status runs" "$COLD" status
check "manifest copy in the store" test -f "$T/store/cold-manifest.tsv"

# a fresh user with no config gets a clear message, and init writes the starter files
H2="$T/fresh-user"; mkdir -p "$H2"
HOME="$H2" XDG_CONFIG_HOME="$H2/.config" XDG_DATA_HOME="$H2/.local/share" "$COLD" ls >/dev/null 2>&1 && bad "no config: clear error" || ok "no config: clear error"
check "init writes config and rules" env HOME="$H2" XDG_CONFIG_HOME="$H2/.config" XDG_DATA_HOME="$H2/.local/share" "$COLD" init
check "  ...config exists" test -f "$H2/.config/cold/config"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
