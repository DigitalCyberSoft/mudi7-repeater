#!/bin/sh
# Copy the uplink-band kit to the Mudi's /root/uplink-band-20261203 and
# verify each file by sha256 there. Changes nothing else on the router;
# setband.sh is run separately.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
C=/root/uplink-band-20261203

cd "$H/router"
files=$(ls *.sh | tr '\n' ' ')
"$SSH" "mkdir -p $C && chmod 700 $C"
for f in $files; do
    "$SSH" "cat > $C/$f" < "$f"
done
"$SSH" "chmod 755 $C/*.sh"

local_sums=$(sha256sum $files)
remote_sums=$("$SSH" "cd $C && sha256sum $files")
if [ "$local_sums" != "$remote_sums" ]; then
    echo "push: hash mismatch on the router" >&2
    printf 'local:\n%s\nremote:\n%s\n' "$local_sums" "$remote_sums" >&2
    exit 1
fi
echo "push: $(echo $files | wc -w) files in $C verified by sha256"
