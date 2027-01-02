#!/usr/bin/env bash
# Make a new official key that lives only in the `release` environment's secret,
# and write its public half and ID here. Commit what changes.
# usage: release/new-key.sh (needs gh, and OpenSSL 3.5 or newer as $OPENSSL)
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd -P)
openssl=${OPENSSL:-openssl}
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
chmod 700 "$work"
"$openssl" genpkey -algorithm ML-DSA-87 -outform DER -out "$work/key.der"
"$openssl" pkey -in "$work/key.der" -inform DER -pubout -outform DER | tail -c 2592 > "$work/public"
old=$(shasum -a 384 "$here/tinylabscom.public" | cut -d' ' -f1)
new=$(shasum -a 384 "$work/public" | cut -d' ' -f1)
(cd "$here" && base64 < "$work/key.der" | gh secret set SIGNING_KEY --env release)
cp "$work/public" "$here/tinylabscom.public"
sed "s/$old/$new/" "$here/README.md" > "$work/README.md"
cp "$work/README.md" "$here/README.md"
printf 'New key ID: %s\nReleases up to now were signed with: %s\n' "$new" "$old"
