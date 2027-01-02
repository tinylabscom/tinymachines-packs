#!/usr/bin/env bash
# Check what release.sh and publish.sh put in a release, with stand-ins for gh,
# tinymachine and the boot test: a pack holding a download is never uploaded.
# usage: release/test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
top=$(mktemp -d)
trap 'rm -rf "${top:?}"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

repo=$top/repo
mkdir -p "$repo/release" "$repo/packs" "$top/bin" "$top/draft"
cp "$here"/{release,publish,assets,version,wait-arm64}.sh "$repo/release"
printf '#!/bin/sh\n' > "$repo/release/boot-test.sh"
echo key > "$repo/tinylabscom.public"
printf 'whole\nfetched\n' > "$repo/release/packs.txt"
for name in whole fetched; do
  printf 'name = "%s"\nversion = "1"\n' "$name" > "$repo/packs/$name.toml"
  echo locked > "$repo/packs/$name.lock"
done
echo 'licenses = ["licenses/musl"]' >> "$repo/packs/whole.toml"
printf '[[source]]\ninto = "/x"\n' >> "$repo/packs/fetched.toml"
chmod +x "$repo"/release/*.sh
git -C "$repo" init -q
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m t

# Writes both packs, and a prefix for a recipe with a source, as tinymachine does.
cat > "$top/bin/tinymachine" << 'STUB'
#!/usr/bin/env bash
recipe=$5 out=$6
name=$(basename "$recipe" .toml)
for arch in aarch64 x86_64; do
  echo disk > "$out/$name-$arch.tinypack"
  if grep -q source "$recipe" && [[ -z ${NO_PREFIX-} ]]; then echo signature > "$out/$name-$arch.tinypack-prefix"; fi
done
echo "publisher key id: $KEY_ID"
STUB
# Keeps the draft's assets as files in $DRAFT.
cat > "$top/bin/gh" << 'STUB'
#!/usr/bin/env bash
case "$1 $2" in
  "release view")
    case "$*" in
      *isDraft*) echo true ;;
      *assets*) ls "$DRAFT" | sort | paste -sd' ' - ;;
      *) exit 1 ;;
    esac ;;
  "release upload") shift 3; for file; do [[ $file == --* ]] || cp "$file" "$DRAFT"; done ;;
  "release create") ;;
  "api "*) [[ -z ${ANSWER-} ]] || echo "$ANSWER" ;;
  "release edit") printf '%s\n' "$@" > "$DRAFT.notes" ;;
  *) exit 2 ;;
esac
STUB
chmod +x "$top"/bin/*
export PATH=$top/bin:$PATH DRAFT=$top/draft GITHUB_OUTPUT=$top/output
KEY_ID=$(shasum -a 384 "$repo/tinylabscom.public" | cut -d' ' -f1)
export KEY_ID

release() { "$repo/release/release.sh" "$repo/tinylabscom.public" "$top/bin/tinymachine" "$top" "$@"; }
# shellcheck disable=SC2012 # The names are our own.
held() { ls "$DRAFT" | sort | paste -sd' ' -; }

release whole > /dev/null
[[ $(held) == "whole-aarch64.tinypack whole-x86_64.tinypack" ]] || fail "whole: $(held)"
"$repo/release/publish.sh" whole "$DRAFT" > /dev/null || fail "publish refused its own files"
grep -q '^- \[musl\](.*/packs/licenses/musl)$' "$DRAFT.notes" || fail "notes link no license"

rm "$DRAFT"/*
: > "$GITHUB_OUTPUT"
release fetched > /dev/null
want="fetched-aarch64.tinypack-prefix fetched-x86_64.tinypack-prefix fetched.lock fetched.toml"
[[ $(held) == "$want" ]] || fail "fetched: $(held)"
[[ $(grep -c '  fetched' "$GITHUB_OUTPUT") == 4 ]] || fail "digests: $(cat "$GITHUB_OUTPUT")"

mkdir "$top/signed"
cp "$DRAFT"/* "$top/signed"
"$repo/release/publish.sh" fetched "$top/signed" > /dev/null || fail "publish refused its own files"
for extra in fetched-x86_64.tinypack disk.ext4 claude.tgz; do
  touch "$DRAFT/$extra"
  ! "$repo/release/publish.sh" fetched "$top/signed" > /dev/null 2>&1 || fail "published $extra"
  rm "$DRAFT/$extra"
done

rm "$DRAFT"/*
# A builder that says otherwise than the recipe uploads nothing, either way.
! NO_PREFIX=1 release fetched > /dev/null 2>&1 || fail "released without a prefix"
printf 'source = [{ into = "/x" }]\n' >> "$repo/packs/whole.toml"
! release whole > /dev/null 2>&1 || fail "released a pack with a source written another way"
[[ -z $(held) ]] || fail "uploaded: $(held)"
# A release waits for the aarch64 boot, and no answer is not a pass.
waits() { ANSWER=$1 TRIES=2 PAUSE=0 "$repo/release/wait-arm64.sh" "$(printf 'a%.0s' {1..40})" > /dev/null 2>&1; }
waits success || fail "refused a passed aarch64 boot"
for answer in failure error pending ""; do
  ! waits "$answer" || fail "took '$answer' for a passed aarch64 boot"
done
# The website shows each pack it can find a description for.
while read -r name; do
  grep -qxF "[$name]" "$here/../registry.toml" || fail "registry.toml does not describe $name"
done < <(grep -v '^#' "$here/packs.txt")
echo "ok"
