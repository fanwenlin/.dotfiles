#!/usr/bin/env bash
# shellcheck disable=SC2029  # "~" and $(...) are meant to expand remotely / split
# Sync this working tree to a docker host and run tests/docker.sh there.
#   tests/remote.sh laptop                  all scenarios
#   tests/remote.sh laptop sudo-shell       one scenario
#   tests/remote.sh laptop clean
# The copy lives in ~/dotfiles-test/repo on the host; logs in tests/.logs there.
set -euo pipefail

HOST=${1:?usage: tests/remote.sh <ssh host> [scenario...|list|clean]}
shift
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
DEST=dotfiles-test/repo

ssh "$HOST" "mkdir -p $DEST"
rsync -a --delete --exclude tests/.logs "$REPO/" "$HOST:$DEST/"
tty_flag=""; [ -t 1 ] && tty_flag=-t
ssh $tty_flag "$HOST" "cd $DEST && tests/docker.sh $*"
