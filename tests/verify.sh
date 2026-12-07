#!/usr/bin/env bash
# Intended: "ok || bad" one-liners, zsh code in single quotes, "~" in messages.
# shellcheck disable=SC2015,SC2016,SC2088,SC2329
# Check an environment set up by install.sh. Usage: tests/verify.sh [shell|full]
# Runs zsh the way a terminal does (interactive login shell) and inspects it.
set -uo pipefail

MODE=${1:-shell}
MAX_STARTUP=${MAX_STARTUP:-1.0}   # seconds, average of 5 runs
DOTFILES_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
FAILED=0

ok()  { printf '  \033[32mok\033[0m    %s\n' "$1"; }
# bad also leaves a marker, so failures inside $(...) subshells still count.
bad() { printf '  \033[31mFAIL\033[0m  %s\n' "$1" >&2; FAILED=1; touch "$WORK/failed"; }
expect() { # expect <description> <actual> <expected>
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi
}
linked() { # linked <repo path> <destination>
  if [ -L "$2" ] && [ "$(readlink "$2")" = "$DOTFILES_DIR/$1" ]; then
    ok "${2/#$HOME/~} -> $1"
  else
    bad "${2/#$HOME/~} is not linked to $1"
  fi
}
WORK=$(mktemp -d)
cleanup() { rm -r -- "${WORK:?}"; }
trap cleanup EXIT

# pty_zsh <script>: run a zsh script with a pseudo-terminal as stdin, like a
# terminal window. Without one, zle is off and some plugins complain.
# Returns 124 if it had to be killed after PTY_TIMEOUT seconds.
PTY_TIMEOUT=${PTY_TIMEOUT:-60}
pty_zsh() {
  if [ "$(uname -s)" = Darwin ]; then
    script -q /dev/null zsh -f "$1" </dev/null >/dev/null &
  else
    script -qec "zsh -f $1" /dev/null </dev/null >/dev/null &
  fi
  local pid=$! waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$((PTY_TIMEOUT * 10))" ]; then
      pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      return 124
    fi
    sleep 0.1; waited=$((waited + 1))
  done
  wait "$pid"
}

# zsh_run <code>: run code in an interactive login zsh under a pty. Prints its
# stdout; leaves stderr in $WORK/stderr and the exit status in $WORK/status.
# If zsh hangs, fails and prints the end of an xtrace of the same run.
zsh_run() {
  printf '%s\n' "$1" >"$WORK/cmd.zsh"
  cat >"$WORK/run.zsh" <<EOF
zsh -il \$XTRACE -c 'source $WORK/cmd.zsh' >$WORK/stdout 2>$WORK/stderr
print \$? >$WORK/status
EOF
  : >"$WORK/stdout"; : >"$WORK/stderr"; echo 255 >"$WORK/status"
  export XTRACE=''
  if ! pty_zsh "$WORK/run.zsh"; then
    bad "zsh did not finish within ${PTY_TIMEOUT}s; end of its trace:"
    XTRACE=-x
    PTY_TIMEOUT=20 pty_zsh "$WORK/run.zsh"
    XTRACE=''
    tail -n 40 "$WORK/stderr" | sed 's/^/        /' >&2
    : >"$WORK/stderr"
  fi
  cat "$WORK/stdout"
}
probe() { # value of one line "key=value" from the probe output
  printf '%s\n' "$PROBE" | sed -n "s/^$1=//p" | head -n 1
}

echo "links"
linked zsh/zshrc "$HOME/.zshrc"
linked zsh/zshenv "$HOME/.zshenv"
linked zsh/zprofile "$HOME/.zprofile"
linked zsh/zsh_plugins.txt "$HOME/.zsh_plugins.txt"
linked starship/starship.toml "$HOME/.config/starship.toml"
linked atuin/config.toml "$HOME/.config/atuin/config.toml"
[ -f "$HOME/.zshrc.local" ] && ok "~/.zshrc.local exists" || bad "~/.zshrc.local missing"

echo "zsh startup"
zsh_run 'true' >/dev/null
expect "exit status" "$(cat "$WORK/status")" 0
if [ -s "$WORK/stderr" ]; then bad "stderr: $(cat "$WORK/stderr")"; else ok "no output on stderr"; fi

# The first print starts a fresh line: terminal integrations (e.g. iTerm2)
# may emit escape sequences without a trailing newline.
PROBE=$(zsh_run '
  print
  print "starship=$+functions[prompt_starship_precmd]"
  print "atuin=$+widgets[atuin-search]"
  print "ctrl_r=${$(bindkey "^R")#* }"
  print "fzf=$+widgets[fzf-file-widget]"
  print "autosuggest=$+functions[_zsh_autosuggest_start]"
  print "highlight=$+functions[_zsh_highlight]"
  print "git_plugin=${aliases[gst]}"
  print "my_alias=${aliases[ga]}"
  print "compinit=$+functions[compdef]"
  for t in starship atuin fzf git; do print "bin_$t=$+commands[$t]"; done
')
expect "starship prompt" "$(probe starship)" 1
expect "atuin widget" "$(probe atuin)" 1
expect "Ctrl-R runs atuin" "$(probe ctrl_r)" atuin-search
expect "fzf widgets" "$(probe fzf)" 1
expect "zsh-autosuggestions" "$(probe autosuggest)" 1
expect "zsh-syntax-highlighting" "$(probe highlight)" 1
expect "omz git aliases" "$(probe git_plugin)" "git status"
expect "own aliases override plugins" "$(probe my_alias)" "git add ."
expect "completion system" "$(probe compinit)" 1
for t in starship atuin fzf git; do
  expect "$t on PATH" "$(probe "bin_$t")" 1
done

echo "startup time"
cat >"$WORK/time.zsh" <<EOF
zmodload zsh/datetime
zsh -il -c exit >/dev/null 2>&1          # warm caches first
s=\$EPOCHREALTIME
repeat 5 zsh -il -c exit >/dev/null 2>&1
printf '%.3f' \$(( (EPOCHREALTIME - s) / 5 )) >$WORK/avg
EOF
pty_zsh "$WORK/time.zsh"
avg=$(cat "$WORK/avg" 2>/dev/null || echo 99)
if awk -v a="$avg" -v m="$MAX_STARTUP" 'BEGIN { exit !(a <= m) }'; then
  ok "average ${avg}s (limit ${MAX_STARTUP}s)"
else
  bad "average ${avg}s exceeds ${MAX_STARTUP}s"
fi

if [ "$MODE" = full ]; then
  echo "full mode"
  linked git/gitconfig "$HOME/.gitconfig"
  linked git/ignore "$HOME/.config/git/ignore"
  linked config/alacritty/alacritty.toml "$HOME/.config/alacritty/alacritty.toml"
  linked config/yazi "$HOME/.config/yazi"
  [ "$(uname -s)" = Darwin ] && linked config/karabiner "$HOME/.config/karabiner"
  expect "git user.name" "$(git config --global user.name)" fanwenlin
  # An existing nvm default is respected, so only check that node runs.
  node_v=$(zsh_run 'node -v' | tail -n 1)
  case "$node_v" in v[0-9]*) ok "node $node_v" ;; *) bad "node missing" ;; esac
  if zsh_run 'nvim --version' | grep -q '^NVIM v'; then ok "nvim runs"; else bad "nvim missing"; fi
  [ -d "$HOME/.config/nvim" ] && ok "nvim config present" || bad "nvim config missing"
  if [ "$(uname -s)" = Linux ]; then
    if zsh_run 'go version' | grep -q '^go version'; then ok "go runs"; else bad "go missing"; fi
  fi
fi

[ -e "$WORK/failed" ] && FAILED=1
if [ "$FAILED" = 0 ]; then echo "all checks passed"; else echo "some checks failed"; fi
exit "$FAILED"
