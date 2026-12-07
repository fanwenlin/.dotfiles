#!/usr/bin/env bash
# Dotfiles installer. Safe to re-run; existing files are moved to
# ~/.dotfiles-backup/<timestamp>/ before being replaced by links.
#
# On a new machine (clones the repo to ~/.dotfiles, then runs from there):
#   curl -fsSL https://raw.githubusercontent.com/fanwenlin/.dotfiles/master/install.sh | bash -s -- shell
#   curl -fsSL https://raw.githubusercontent.com/fanwenlin/.dotfiles/master/install.sh | bash -s -- full
#
# From a checkout:
#   ./install.sh [shell|full] [options]
#
# Modes:
#   shell  (default) zsh, antidote + plugins, starship, atuin, fzf, and their
#          configs. No root needed except to install zsh/git/curl if missing.
#   full   shell, plus packages (Brewfile on macOS, apt on Linux), nvm + node,
#          neovim + config, go (Linux), git config and app configs.
#
# Options:
#   --links-only      only link config files; install nothing
#   --no-chsh         do not change the login shell to zsh
#   --brewfile FILE   Brewfile for full mode on macOS (default packages/Brewfile)
#   -h, --help
#
# Environment: DOTFILES_DIR (default ~/.dotfiles), DOTFILES_REPO, DOTFILES_REF,
#   NODE_VERSION (default 22), DOTFILES_DOWNLOAD (1 = skip Homebrew for the
#   shell tools and download release binaries instead).

set -euo pipefail

DOTFILES_REPO=${DOTFILES_REPO:-https://github.com/fanwenlin/.dotfiles.git}
DOTFILES_REF=${DOTFILES_REF:-master}
NODE_VERSION=${NODE_VERSION:-22}
NVIM_CONFIG_REPO=${NVIM_CONFIG_REPO:-https://github.com/fanwenlin/nvchad-starter.git}

MODE=shell
DO_INSTALL=1
DO_CHSH=1
BREWFILE=""
ARGS=("$@")

usage() { sed -n '2,/^$/p' "${BASH_SOURCE[0]:-$0}" 2>/dev/null | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    shell|full) MODE=$1 ;;
    --links-only) DO_INSTALL=0 ;;
    --no-chsh) DO_CHSH=0 ;;
    --brewfile) BREWFILE=${2:?--brewfile needs a path}; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done

WARNINGS=0
log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarn:\033[0m %s\n' "$*" >&2; WARNINGS=$((WARNINGS + 1)); }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }
has()  { command -v "$1" >/dev/null 2>&1; }

OS=$(uname -s)
ARCH=$(uname -m)
case "$ARCH" in arm64|aarch64) ARCH=aarch64 ;; x86_64|amd64) ARCH=x86_64 ;; esac

# Root access: "" when root, "sudo" when usable, "none" otherwise.
if [ "$(id -u)" = 0 ]; then
  SUDO=""
elif has sudo && { sudo -n true 2>/dev/null || [ -t 0 ]; }; then
  SUDO=sudo
else
  SUDO=none
fi

# ---- system packages (Linux) ---------------------------------------------------
APT_UPDATED=0
pkg_install() {
  if [ "$SUDO" = none ]; then
    warn "no root or sudo; cannot install: $*"
    return 1
  fi
  if has apt-get; then
    if [ $APT_UPDATED = 0 ]; then
      $SUDO env DEBIAN_FRONTEND=noninteractive apt-get update -qq
      APT_UPDATED=1
    fi
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$@"
  elif has dnf; then
    $SUDO dnf install -y -q "$@"
  elif has pacman; then
    $SUDO pacman -Sy --noconfirm --needed "$@"
  elif has apk; then
    $SUDO apk add --no-cache "$@"
  else
    warn "no supported package manager; install manually: $*"
    return 1
  fi
}

ensure_brew() {
  has brew && return 0
  local b
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; return 0; fi
  done
  log "installing Homebrew"
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; return 0; fi
  done
  die "Homebrew installation failed"
}

ensure_base() {
  if [ "$OS" = Darwin ]; then
    # /usr/bin/git is a stub until the Command Line Tools exist; the
    # Homebrew installer installs them without a dialog.
    xcode-select -p >/dev/null 2>&1 || ensure_brew
    return 0
  fi
  local missing="" cmd
  for cmd in git curl zsh tar; do
    has "$cmd" || missing="$missing $cmd"
  done
  if [ -n "$missing" ]; then
    log "installing system packages:$missing"
    # shellcheck disable=SC2086
    pkg_install $missing ca-certificates || true
  fi
  has git || die "git is required"
  has curl || die "curl is required"
}

# ---- bootstrap: make sure we run from a full checkout ----------------------------
SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
fi
if [ -z "$SCRIPT_DIR" ] || [ ! -f "$SCRIPT_DIR/zsh/zshrc" ]; then
  DOTFILES_DIR=${DOTFILES_DIR:-$HOME/.dotfiles}
  ensure_base
  if [ -d "$DOTFILES_DIR/.git" ]; then
    log "updating $DOTFILES_DIR"
    if [ -z "$(git -C "$DOTFILES_DIR" status --porcelain)" ]; then
      { git -C "$DOTFILES_DIR" fetch -q origin "$DOTFILES_REF" &&
        git -C "$DOTFILES_DIR" checkout -q "$DOTFILES_REF" &&
        git -C "$DOTFILES_DIR" merge -q --ff-only FETCH_HEAD; } ||
        warn "could not update $DOTFILES_DIR; using it as is"
    else
      warn "$DOTFILES_DIR has local changes; not updating it"
    fi
  else
    log "cloning $DOTFILES_REPO ($DOTFILES_REF) into $DOTFILES_DIR"
    git clone -q --branch "$DOTFILES_REF" "$DOTFILES_REPO" "$DOTFILES_DIR"
  fi
  exec bash "$DOTFILES_DIR/install.sh" ${ARGS[@]+"${ARGS[@]}"}
fi
DOTFILES_DIR=$SCRIPT_DIR
BACKUP_DIR="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"

# ---- helpers ---------------------------------------------------------------------
# link <path in repo> <destination>: symlink, backing up whatever was there.
link() {
  local src="$DOTFILES_DIR/$1" dst="$2" rel
  [ -e "$src" ] || die "missing in repo: $1"
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    return 0
  fi
  rel="${dst#"$HOME"/}"
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
    mv "$dst" "$BACKUP_DIR/$rel"
    log "backed up ~/$rel"
  fi
  mkdir -p "$(dirname "$dst")"
  ln -s "$src" "$dst"
  log "linked ~/$rel"
}

# copy_once <path in repo> <destination>: seed a local file the user then owns.
copy_once() {
  if [ ! -e "$2" ]; then
    cp "$DOTFILES_DIR/$1" "$2"
    log "created ~/${2#"$HOME"/}"
  fi
}

# git_sync <url> <dir>: clone, or fast-forward an existing clone.
git_sync() {
  if [ -d "$2/.git" ]; then
    git -C "$2" pull -q --ff-only >/dev/null 2>&1 || warn "could not update $2"
  elif [ -e "$2" ]; then
    warn "$2 exists and is not a git clone; leaving it alone"
  else
    git clone -q --depth 1 "$1" "$2"
  fi
}

# release_bin <name> <url>: install one binary from a release tarball to ~/.local/bin.
release_bin() {
  local name=$1 url=$2 tmp bin
  tmp=$(mktemp -d)
  if ! curl -fsSL "$url" -o "$tmp/pkg.tar.gz"; then
    rm -rf "$tmp"; warn "download failed: $url"; return 1
  fi
  tar -xzf "$tmp/pkg.tar.gz" -C "$tmp"
  bin=$(find "$tmp" -type f -name "$name" | head -n 1)
  if [ -z "$bin" ]; then
    rm -rf "$tmp"; warn "$name not found in $url"; return 1
  fi
  mkdir -p "$HOME/.local/bin"
  install -m 0755 "$bin" "$HOME/.local/bin/$name"
  rm -rf "$tmp"
  log "installed $name to ~/.local/bin"
}

# Rust target triple of this machine (static musl builds on Linux).
target_triple() {
  if [ "$OS" = Darwin ]; then echo "$ARCH-apple-darwin"; else echo "$ARCH-unknown-linux-musl"; fi
}

use_brew() { [ "$OS" = Darwin ] && [ "${DOTFILES_DOWNLOAD:-0}" != 1 ]; }

# Install from a release unless a copy outside ~/.local/bin already exists
# (one in ~/.local/bin was ours, so refresh it).
release_tool() {
  local name=$1 url=$2 found
  found=$(command -v "$name" 2>/dev/null || true)
  if [ -n "$found" ] && [ "$found" != "$HOME/.local/bin/$name" ]; then
    return 0
  fi
  release_bin "$name" "$url" || true
}

# ---- shell -----------------------------------------------------------------------
install_shell_tools() {
  log "shell tools"
  if use_brew; then
    ensure_brew
    brew install --quiet starship atuin
  else
    release_tool starship "https://github.com/starship/starship/releases/latest/download/starship-$(target_triple).tar.gz"
    release_tool atuin "https://github.com/atuinsh/atuin/releases/latest/download/atuin-$(target_triple).tar.gz"
  fi
  git_sync https://github.com/mattmc3/antidote.git "$HOME/.antidote"
  git_sync https://github.com/junegunn/fzf.git "$HOME/.fzf"
  if [ -x "$HOME/.fzf/install" ]; then
    "$HOME/.fzf/install" --key-bindings --completion --no-update-rc --no-bash --no-fish >/dev/null 2>&1 ||
      warn "fzf install failed"
  fi
}

link_shell() {
  log "shell config"
  link zsh/zshenv "$HOME/.zshenv"
  link zsh/zprofile "$HOME/.zprofile"
  link zsh/zshrc "$HOME/.zshrc"
  link zsh/zsh_plugins.txt "$HOME/.zsh_plugins.txt"
  link starship/starship.toml "$HOME/.config/starship.toml"
  link atuin/config.toml "$HOME/.config/atuin/config.toml"
  copy_once zsh/zshrc.local.example "$HOME/.zshrc.local"
}

prepare_shell() {
  if ! has zsh; then
    warn "zsh is not installed; skipping plugin setup"
    return 0
  fi
  # Cached tool init scripts are regenerated by the next shell.
  rm -f "${XDG_CACHE_HOME:-$HOME/.cache}"/zsh/init-*.zsh
  if [ -f "$HOME/.antidote/antidote.zsh" ]; then
    log "fetching zsh plugins"
    zsh -c 'source ~/.antidote/antidote.zsh &&
            antidote bundle <~/.zsh_plugins.txt >|~/.zsh_plugins.zsh' ||
      warn "antidote bundle failed"
    if [ "$DO_INSTALL" = 1 ]; then
      zsh -c 'source ~/.antidote/antidote.zsh && antidote update --bundles' >/dev/null 2>&1 ||
        warn "antidote update failed"
    fi
  fi
  # Import existing zsh history into atuin, once.
  local marker="${XDG_DATA_HOME:-$HOME/.local/share}/atuin/.imported-zsh" atuin_bin
  atuin_bin=$(command -v atuin 2>/dev/null || echo "$HOME/.local/bin/atuin")
  if [ -x "$atuin_bin" ] && [ ! -e "$marker" ] && [ -s "$HOME/.zsh_history" ]; then
    log "importing ~/.zsh_history into atuin"
    if "$atuin_bin" import zsh >/dev/null 2>&1; then
      mkdir -p "$(dirname "$marker")" && touch "$marker"
    else
      warn "atuin import failed"
    fi
  fi
}

set_login_shell() {
  [ "$DO_CHSH" = 1 ] && has zsh || return 0
  local zsh_path current
  zsh_path=$(command -v zsh)
  if [ "$OS" = Darwin ]; then
    current=$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | awk '{print $2}')
  else
    current=$(getent passwd "$(id -un)" | cut -d: -f7)
  fi
  case "$current" in */zsh) return 0 ;; esac
  if [ ! -t 0 ]; then
    warn "login shell is $current; to switch run: chsh -s $zsh_path"
    return 0
  fi
  if ! grep -qx "$zsh_path" /etc/shells 2>/dev/null && [ "$SUDO" != none ]; then
    echo "$zsh_path" | $SUDO tee -a /etc/shells >/dev/null
  fi
  log "changing login shell to $zsh_path"
  chsh -s "$zsh_path" || warn "chsh failed; run: chsh -s $zsh_path"
}

# ---- full ------------------------------------------------------------------------
install_packages() {
  if [ "$OS" = Darwin ]; then
    ensure_brew
    local file=${BREWFILE:-$DOTFILES_DIR/packages/Brewfile}
    log "brew bundle ($file)"
    brew bundle --file="$file" || warn "some Brewfile entries failed (see above)"
  else
    if has apt-get; then
      log "apt packages"
      # shellcheck disable=SC2046
      pkg_install $(grep -v '^#' "$DOTFILES_DIR/packages/apt.txt" | xargs) || warn "apt packages failed"
    else
      warn "packages/apt.txt only covers apt; skipping system packages"
    fi
    install_neovim_linux
    install_go_linux
  fi
}

install_neovim_linux() {
  [ -x "$HOME/.local/nvim/bin/nvim" ] && return 0
  local arch=$ARCH tmp
  [ "$arch" = aarch64 ] && arch=arm64
  log "neovim"
  tmp=$(mktemp -d)
  if curl -fsSL "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-$arch.tar.gz" -o "$tmp/nvim.tgz"; then
    mkdir -p "$HOME/.local/nvim"
    tar -xzf "$tmp/nvim.tgz" -C "$HOME/.local/nvim" --strip-components=1
  else
    warn "neovim download failed"
  fi
  rm -rf "$tmp"
}

install_go_linux() {
  [ -x "$HOME/.local/go/bin/go" ] && return 0
  local arch=amd64 version
  [ "$ARCH" = aarch64 ] && arch=arm64
  if ! version=$(curl -fsSL 'https://go.dev/VERSION?m=text' | head -n 1); then
    warn "go version lookup failed"; return 0
  fi
  log "$version"
  mkdir -p "$HOME/.local"
  curl -fsSL "https://go.dev/dl/$version.linux-$arch.tar.gz" | tar -xz -C "$HOME/.local" ||
    warn "go download failed"
}

install_node() {
  export NVM_DIR="$HOME/.nvm"
  if [ ! -s "$NVM_DIR/nvm.sh" ]; then
    log "nvm"
    git clone -q https://github.com/nvm-sh/nvm.git "$NVM_DIR"
    git -C "$NVM_DIR" checkout -q "$(git -C "$NVM_DIR" describe --abbrev=0 --tags --match 'v[0-9]*' origin)"
  fi
  if [ ! -s "$NVM_DIR/alias/default" ]; then
    log "node $NODE_VERSION"
    bash -c ". \"\$NVM_DIR/nvm.sh\" && nvm install '$NODE_VERSION' >/dev/null && nvm alias default '$NODE_VERSION' >/dev/null" ||
      warn "node install failed"
  fi
}

install_nvim_config() {
  if [ ! -e "$HOME/.config/nvim" ]; then
    log "neovim config"
    git clone -q "$NVIM_CONFIG_REPO" "$HOME/.config/nvim" || warn "nvim config clone failed"
  fi
}

link_full() {
  log "app config"
  link git/gitconfig "$HOME/.gitconfig"
  link git/ignore "$HOME/.config/git/ignore"
  if [ ! -e "$HOME/.gitconfig.local" ]; then
    printf '# Machine-specific git config, included last by ~/.gitconfig.\n' >"$HOME/.gitconfig.local"
  fi
  link config/alacritty/alacritty.toml "$HOME/.config/alacritty/alacritty.toml"
  link config/yazi "$HOME/.config/yazi"
  if [ "$OS" = Darwin ]; then
    # Karabiner rewrites its file in place; it supports a linked directory.
    link config/karabiner "$HOME/.config/karabiner"
  fi
}

# ---- main ------------------------------------------------------------------------
log "dotfiles: $MODE mode from $DOTFILES_DIR ($OS/$ARCH)"
if [ "$DO_INSTALL" = 1 ]; then
  ensure_base
  [ "$OS" = Darwin ] || has zsh || die "zsh is missing and could not be installed"
  install_shell_tools
  if [ "$MODE" = full ]; then
    install_packages
    install_node
    install_nvim_config
  fi
fi
link_shell
if [ "$MODE" = full ]; then link_full; fi
prepare_shell
if [ "$DO_INSTALL" = 1 ]; then set_login_shell; fi

if [ -d "$BACKUP_DIR" ]; then log "previous files saved in $BACKUP_DIR"; fi
if [ "$WARNINGS" -gt 0 ]; then
  log "done with $WARNINGS warning(s); open a new terminal"
else
  log "done; open a new terminal"
fi
