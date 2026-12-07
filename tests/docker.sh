#!/usr/bin/env bash
# shellcheck disable=SC2088,SC2046  # "~" and $(...) are meant to expand remotely / split
# Run install.sh + tests/verify.sh in throwaway containers, one per scenario,
# from this working tree (uncommitted changes included). Containers stay up
# afterwards so you can look around in them.
#
#   tests/docker.sh                 all scenarios, in parallel
#   tests/docker.sh fresh-shell     just one (or several)
#   tests/docker.sh list            show scenarios
#   tests/docker.sh clean           remove the containers
#
# Inspect:  docker exec -it -u <user> -w /home/<user> dotfiles-<scenario> zsh -l
#           (user is root for fresh-* and debian-*, dev otherwise)
# Logs:     tests/.logs/<scenario>.log
set -uo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
LOGS=$REPO/tests/.logs
STEP_TIMEOUT=${STEP_TIMEOUT:-900}
BRANCH=$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null || echo master)

# name: image, user, mode, description
SCENARIOS="
fresh-shell   ubuntu:24.04 root shell fresh Ubuntu, one-line bootstrap as root
fresh-full    ubuntu:24.04 root full  fresh Ubuntu, everything
debian-shell  debian:12    root shell fresh Debian
noroot-shell  ubuntu:24.04 dev  shell shared server: zsh and git exist, no sudo
sudo-shell    ubuntu:24.04 dev  shell like the GitHub runner: sudo, old ~/.zshrc, insecure fpath dir
"

field() { # field <scenario> <n>
  printf '%s\n' "$SCENARIOS" | awk -v s="$1" -v n="$2" '$1 == s { print $n }'
}

run_scenario() {
  local name=$1 image user mode c home log
  image=$(field "$name" 2); user=$(field "$name" 3); mode=$(field "$name" 4)
  c=dotfiles-$name
  log=$LOGS/$name.log
  [ "$user" = root ] && home=/root || home=/home/$user
  : >"$log"
  as_root() { timeout "$STEP_TIMEOUT" docker exec "$c" bash -c "$1" >>"$log" 2>&1; }
  as_user() { timeout "$STEP_TIMEOUT" docker exec -u "$user" -e HOME="$home" -w "$home" "$c" bash -c "$1" >>"$log" 2>&1; }
  step() { echo "### $1" >>"$log"; }

  docker rm -f "$c" >/dev/null 2>&1
  docker run -d --name "$c" --hostname "$name" "$image" sleep infinity >/dev/null || { echo "FAIL  $name (docker run)"; return 1; }

  step "prerequisites"
  as_root 'apt-get update -qq && apt-get install -y -qq curl ca-certificates >/dev/null' || { echo "FAIL  $name (prerequisites)"; return 1; }
  case $name in
    noroot-shell)
      as_root 'apt-get install -y -qq zsh git >/dev/null && useradd -m -s /bin/bash dev' ;;
    sudo-shell)
      as_root 'apt-get install -y -qq sudo >/dev/null && useradd -m -s /bin/bash dev &&
               echo "dev ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/dev &&
               mkdir -p /usr/local/share/zsh/site-functions &&
               chmod 777 /usr/local/share/zsh/site-functions' &&   # world-writable, as on the runner
      as_user 'echo "echo legacy zshrc" >~/.zshrc' ;;
  esac

  # The working tree goes to ~/.dotfiles; install.sh is run from outside it,
  # the way the curl one-liner does.
  step "copy working tree"
  docker cp "$REPO/." "$c:$home/.dotfiles" >>"$log" 2>&1
  as_root "rm -rf $home/.dotfiles/tests/.logs; chown -R $user: $home/.dotfiles; cp $home/.dotfiles/install.sh /tmp/install.sh"

  step "install $mode"
  if ! as_user "DOTFILES_REF=$BRANCH bash /tmp/install.sh $mode --no-chsh"; then
    echo "FAIL  $name (install, see $log)"; return 1
  fi
  step "verify $mode"
  if ! as_user "~/.dotfiles/tests/verify.sh $mode"; then
    echo "FAIL  $name (verify, see $log)"; return 1
  fi
  step "re-run install"
  as_user "DOTFILES_REF=$BRANCH bash /tmp/install.sh $mode --no-chsh"
  if grep -A1000 '^### re-run install' "$log" | grep -q 'backed up'; then
    echo "FAIL  $name (re-run backed files up again)"; return 1
  fi
  echo "ok    $name"
}

case "${1:-all}" in
  list) printf '%s\n' "$SCENARIOS" | sed '/^$/d'; exit 0 ;;
  clean)
    docker ps -a --format '{{.Names}}' | grep '^dotfiles-' | xargs -r docker rm -f >/dev/null
    exit 0 ;;
  all) set -- $(printf '%s\n' "$SCENARIOS" | awk 'NF { print $1 }') ;;
esac
for name in "$@"; do
  [ -n "$(field "$name" 2)" ] || { echo "unknown scenario: $name (try: list)"; exit 2; }
done

mkdir -p "$LOGS"
echo "testing $REPO ($BRANCH) in: $*"
pids=""
for name in "$@"; do
  run_scenario "$name" &
  pids="$pids $!"
done
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
echo "containers kept; inspect with: docker exec -it -u <user> dotfiles-<scenario> zsh -l"
exit $failed
