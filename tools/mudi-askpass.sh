#!/bin/sh
# SSH_ASKPASS helper for mudi-ssh.sh: prints the first line of $MUDI_PASS_FILE
exec head -n1 "${MUDI_PASS_FILE:-/tmp/mudi.txt}"
