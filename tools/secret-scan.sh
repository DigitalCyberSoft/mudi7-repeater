#!/bin/sh
# Pre-push secret scan: does any of the given files contain the router
# password or a Wi-Fi key configured on the Mudi?
# - The password: a pattern file built from $MUDI_PASS_FILE (default
#   /tmp/mudi.txt; blank lines dropped) in a private temp dir, deleted on exit.
# - The Wi-Fi keys never leave the router: the files go there as a tar stream
#   into /tmp/secret-scan, the keys (8 characters or more) come from
#   `uci show wireless` and `uci show repeater` (key, key1-4, sae_password,
#   password, priv_key_pwd), a positive control with one key must be found,
#   then everything there is deleted.
# Prints the names of matching files only, never a value.
# usage: tools/secret-scan.sh FILE...    exit: 0 clean, 1 match, 2 error
set -u
T=$(dirname "$(readlink -f "$0")")
PASS=${MUDI_PASS_FILE:-/tmp/mudi.txt}
[ "$#" -gt 0 ] || { echo "usage: $0 FILE..." >&2; exit 2; }
[ -r "$PASS" ] || { echo "secret-scan: cannot read $PASS" >&2; exit 2; }
for f in "$@"; do
    [ -f "$f" ] || { echo "secret-scan: not a file: $f" >&2; exit 2; }
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
grep -v '^[[:space:]]*$' "$PASS" > "$tmp/p"
if [ ! -s "$tmp/p" ] || ! grep -qF -f "$tmp/p" "$PASS"; then
    echo "secret-scan: no usable password pattern from $PASS" >&2
    exit 2
fi
rc=0
hits=$(grep -lF -f "$tmp/p" -- "$@")
if [ -n "$hits" ]; then
    echo "router password found in:"
    echo "$hits"
    rc=1
fi
echo "password: checked $# files"

remote='
D=/tmp/secret-scan
rm -rf $D && mkdir -m 700 $D $D/f || exit 2
tar -x -f - -C $D/f || exit 2
{ uci show wireless; uci show repeater; } 2>/dev/null |
    sed -nE "s/^[^=]*\.(key[1-4]?|sae_password|password|priv_key_pwd)=//p" |
    sed "s/^'"'"'//; s/'"'"'\$//; s/'"'"'\\\\'"'"''"'"'/'"'"'/g" |
    awk "length(\$0) >= 8" | sort -u > $D/k
n=$(wc -l < $D/k)
if [ "$n" -eq 0 ]; then echo "keys: none read on the router"; rm -rf $D; exit 2; fi
head -n 1 $D/k > $D/f/.secret-scan-control
hits=$(grep -rlF -f $D/k $D/f | sed "s|^$D/f/||")
rm -rf $D
case "$hits" in
    *.secret-scan-control*) ;;
    *) echo "keys: positive control not detected"; exit 2 ;;
esac
hits=$(echo "$hits" | grep -vx ".secret-scan-control")
echo "keys: $n checked on the router (positive control detected)"
if [ -n "$hits" ]; then echo "Wi-Fi key found in:"; echo "$hits"; exit 1; fi
exit 0
'
tar -c -f - -- "$@" | "$T/mudi-ssh.sh" "$remote"
r=$?
[ "$r" -eq 0 ] || { [ "$r" -eq 1 ] && rc=1 || { echo "secret-scan: router check failed ($r)" >&2; exit 2; }; }
[ "$rc" -eq 0 ] && echo "clean"
exit $rc
