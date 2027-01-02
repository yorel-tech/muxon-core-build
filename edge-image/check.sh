#!/bin/sh
# The image is the same for every installation, so it must hold no secret and no way to sign in.
set -eu
root="${1:?}"
fail() { echo "ERROR: $*" >&2; exit 1; }

if grep -rlI -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$root/etc" "$root/opt" "$root/var" \
  "$root/root" 2>/dev/null; then
  fail "the image contains a private key"
fi
for program in sshd dropbear; do
  [ -z "$(find "$root/usr" "$root/bin" "$root/sbin" -name "$program" 2>/dev/null)" ] \
    || fail "the image contains $program"
done
grep -q '^root:!:' "$root/etc/shadow" || fail "root can sign in"
! grep -q getty "$root/etc/inittab" || fail "a terminal asks for a sign-in"
