#!/usr/bin/env bash
# Check which commits watch.sh boots and what it reports, with stand-ins for
# systemd-run and curl.
# usage: release/arm64/test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
top=$(mktemp -d)
trap 'rm -rf "${top:?}"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
main=$top/main
mkdir -p "$main/packs" "$main/release" "$top/bin"
git -C "$main" init -q -b main
commit() { # FILE
  echo "$RANDOM$RANDOM" >> "$main/$1"
  git -C "$main" add -A
  git -C "$main" -c user.name=t -c user.email=t@example.com commit -qm "$1"
  git -C "$main" rev-parse HEAD
}
cat > "$top/bin/systemd-run" << 'STUB'
#!/usr/bin/env bash
[[ "$*" != *secret* && -z ${PACKS_SECRET-} ]] || exit 9
echo "${!#}" >> "$BOOTED"
[[ ! -e $BOOTED.fails ]]
STUB
cat > "$top/bin/curl" << 'STUB'
#!/usr/bin/env bash
[[ "$*" != *secret* ]] || { echo "token on the command line" >&2; exit 9; }
grep -q 'Bearer secret"$' || exit 9
[[ ! -e $REPORTED.fails ]] || exit 22
state=$(grep -o '"state":"[a-z]*"' <<< "$*" | cut -d'"' -f4)
echo "${!#} $state" | sed 's|.*/||' >> "$REPORTED"
STUB
chmod +x "$top"/bin/*
echo secret > "$top/token"
export PATH=$top/bin:$PATH BOOTED=$top/booted REPORTED=$top/reported
export PACKS_URL=$main PACKS_STATE=$top/state PACKS_TOKEN=$top/token PACKS_HOME=$top
watch() { : > "$BOOTED"; : > "$REPORTED"; "$here/watch.sh" "$@" > /dev/null 2>&1; }
expect() { # WHAT BOOTED REPORTED
  [[ $(cat "$BOOTED") == "$2" ]] || fail "$1: booted $(cat "$BOOTED")"
  [[ $(cat "$REPORTED") == "$3" ]] || fail "$1: reported $(cat "$REPORTED")"
}

mkdir -p "$main/docs"
echo x > "$main/release/x"
commit packs/a > /dev/null
a=$(commit packs/a)
watch
expect "first run tests only the newest" "$a" "$a pending"$'\n'"$a success"
watch
expect "nothing new" "" ""
b=$(commit docs/readme)
watch
expect "same packs" "" "$b success"
c=$(commit packs/a)
d=$(commit release/x)
touch "$BOOTED.fails"
watch
expect "every commit, oldest first" "$c"$'\n'"$d" \
  "$c pending"$'\n'"$c failure"$'\n'"$d pending"$'\n'"$d failure"
e=$(commit docs/readme)
watch
expect "a failure is not remembered as a pass" "$e" "$e pending"$'\n'"$e failure"
rm "$BOOTED.fails"
watch "$e"
expect "again" "$e" "$e pending"$'\n'"$e success"
watch "$e"
expect "again, though it passed" "$e" "$e pending"$'\n'"$e success"
! watch main || fail "took a name for a commit"
! watch "$(printf '0%.0s' {1..40})" || fail "took a commit that is not on main"
f=$(commit packs/a)
touch "$REPORTED.fails"
! watch || fail "hid a failed report"
rm "$REPORTED.fails"
watch
expect "a commit that was not reported" "$f" "$f pending"$'\n'"$f success"
echo "ok"
