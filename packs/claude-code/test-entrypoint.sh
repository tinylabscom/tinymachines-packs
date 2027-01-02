#!/usr/bin/env bash
# Compile tm-claude against a fake Claude Code and check what it does with it. Linux only.
# usage: packs/claude-code/test-entrypoint.sh TINYMACHINES_DIR
set -euo pipefail
[[ $# == 1 ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd -P)
root=$(mktemp -d)
trap 'rm -rf "${root:?}"' EXIT

case $(uname -m) in
  x86_64) loader=$root/lib/ld-musl-x86_64.so.1 ;;
  aarch64) loader=$root/lib/ld-musl-aarch64.so.1 ;;
  *) echo "unsupported machine $(uname -m)" >&2; exit 1 ;;
esac
cc -static -O2 -Wall -Wextra -Werror -I "$1/tools/boot-bundle" \
  -DCLAUDE_ROOT="\"$root\"" -o "$root/tm-claude" "$here/tm-claude.c"
mkdir "$root/lib"

fake() { printf '#!/usr/bin/env bash\n%s\n' "$1" > "$loader"; chmod +x "$loader"; }

# expect STATUS STDERR [ARG]: run tm-claude on $root/in, leaving its output in $root/out.
expect() {
  local status=0
  "$root/tm-claude" "${@:3}" < "$root/in" > "$root/out" 2> "$root/err" 4> "$root/request" 5< "$root/response" || status=$?
  if [[ $status != "$1" || $(< "$root/err") != "$2" ]]; then
    echo "FAIL: $case_name: exit $status, stderr: $(< "$root/err")" >&2
    exit 1
  fi
}
bad='tm-claude: give a prompt on standard input, as UTF-8 of at most 16384 bytes'
failed='tm-claude: the model turn failed: the host refused the request or the upstream failed; check --model-credential'
: > "$root/response"

# A fake that records what it was given, complains and fails.
fake 'root=${0%/lib/*}; printf "%s\0" "$@" > "$root/args"; env > "$root/env"; echo noise "$@" >&2; exit 1'

bad_input() { case_name=$1; printf '%b' "$2" > "$root/in"; rm -f "$root/args"; expect 5 "$bad"; [[ ! -e $root/args ]]; }
bad_input "empty" ''
bad_input "whitespace only" ' \t\r\n\f'
bad_input "a 0xff byte" 'hi \xff'
bad_input "a NUL byte" 'hi\0there'
bad_input "an overlong form" '\xc0\xaf'
bad_input "a surrogate" '\xed\xa0\x80'
bad_input "a cut-off character" '\xe2\x82'
bad_input "past U+10FFFF" '\xf4\x90\x80\x80'
bad_input "16385 bytes" "$(printf 'x%.0s' {1..16385})"
bad_input "16385 bytes, the last a newline" "$(printf 'x%.0s' {1..16384})\n"

case_name="16384 bytes reach claude"
printf 'x%.0s' {1..16384} > "$root/in"
expect 4 "$failed"

case_name="the prompt follows -- without its trailing whitespace"
printf -- '-h \xc3\xa9\xe2\x82\xac\xf0\x9f\x99\x82 \n\n' > "$root/in"
expect 4 "$failed"
[[ $(tr '\0' '\n' < "$root/args" | tail -n 2) == $'--\n-h é€🙂' ]] || { echo "FAIL: $case_name" >&2; exit 1; }
grep -qx 'CLAUDE_CODE_MAX_OUTPUT_TOKENS=4096' "$root/env"
grep -qx 'CLAUDE_CODE_MAX_RETRIES=0' "$root/env" || { echo "FAIL: retries are not off" >&2; exit 1; }

case_name="--version"
fake 'echo "$@"'
: > "$root/in"
expect 0 '' --version
[[ $(< "$root/out") == *"package/claude --version" ]] || { echo "FAIL: $case_name: $(< "$root/out")" >&2; exit 1; }

case_name="a command Claude Code answers itself"
fake 'echo help'
echo /help > "$root/in"
expect 4 'tm-claude: Claude Code answered without asking the model; a prompt starting with / is read as a command'
[[ ! -s $root/out ]]

# One whole turn: the fake sends a request, and the host's answer is on fd 5.
case_name="a reply"
fake 'url=${ANTHROPIC_BASE_URL##*:}
exec 3<> "/dev/tcp/127.0.0.1/$url"
printf "POST /v1/messages HTTP/1.1\r\ncontent-length: 2\r\n\r\n{}" >&3
tail -n 1 <&3'
printf '\x14\0\0\0\x03ok\n\x15\0\0\0\x01\0' > "$root/response"
echo hello > "$root/in"
expect 0 ''
[[ $(< "$root/out") == ok ]] || { echo "FAIL: $case_name: $(< "$root/out")" >&2; exit 1; }
one=$(wc -c < "$root/request")
[[ $(head -c 1 "$root/request" | od -An -tu1 | tr -d ' ') == 19 ]] || { echo "FAIL: $case_name: no model request" >&2; exit 1; }

# A connection that is not the turn leaves nothing behind for the one that is.
case_name="a GET before the POST"
fake 'url=${ANTHROPIC_BASE_URL##*:}
exec 3<> "/dev/tcp/127.0.0.1/$url"
printf "GET / HTTP/1.1\r\n\r\n" >&3
cat <&3 > /dev/null
exec 3<> "/dev/tcp/127.0.0.1/$url"
printf "POST /v1/messages HTTP/1.1\r\ncontent-length: 2\r\n\r\n{}" >&3
tail -n 1 <&3'
expect 0 ''
[[ $(< "$root/out") == ok ]] || { echo "FAIL: $case_name: $(< "$root/out")" >&2; exit 1; }

# Claude Code asks again after a reply that reaches the token limit.
# The second is refused unread, so writing it may raise SIGPIPE.
twice='trap "" PIPE
url=${ANTHROPIC_BASE_URL##*:}
for turn in 1 2; do
  exec 3<> "/dev/tcp/127.0.0.1/$url"
  printf "POST /v1/messages HTTP/1.1\r\ncontent-length: 2\r\n\r\n{}" >&3
  reply=$(tail -n 1 <&3)
  [[ $turn == 2 ]] || first=$reply
done'
case_name="a reply past the token limit"
fake "$twice
exit 1"
expect 4 'tm-claude: the reply passed the 4096-token limit'
[[ $(wc -c < "$root/request") == "$one" ]] || { echo "FAIL: $case_name: a second model request" >&2; exit 1; }

case_name="a second request, then success"
fake "$twice
echo \"\$first\""
expect 0 ''
[[ $(< "$root/out") == ok ]] || { echo "FAIL: $case_name: $(< "$root/out")" >&2; exit 1; }

case_name="a refused turn"
printf '\x15\0\0\0\x01\x01' > "$root/response"
expect 4 "$failed"

echo "entrypoint: ok"
