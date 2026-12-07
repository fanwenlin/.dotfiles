# .dotfiles

zsh + [antidote](https://github.com/mattmc3/antidote) + [starship](https://starship.rs) + [atuin](https://atuin.sh), plus packages and app configs. macOS and Linux. Tested in CI on macOS, Ubuntu, Debian, a bare container and a no-sudo user.

## New machine

```sh
# shell only: zsh, plugins, prompt, history, fzf (works without root if zsh/git/curl exist)
curl -fsSL https://raw.githubusercontent.com/fanwenlin/.dotfiles/master/install.sh | bash -s -- shell

# everything: shell + Brewfile (macOS) / apt (Linux), nvm + node, neovim + config, go, git and app configs
curl -fsSL https://raw.githubusercontent.com/fanwenlin/.dotfiles/master/install.sh | bash -s -- full
```

A fresh Debian/Ubuntu image may need `apt-get install -y curl` first. The script clones this repo to `~/.dotfiles` and runs from there. Re-running it updates tools and is otherwise a no-op. Files it replaces are moved to `~/.dotfiles-backup/<timestamp>/`.

Options: `--links-only` (link configs, install nothing), `--no-chsh` (keep the login shell), `--brewfile FILE`. See `./install.sh --help`.

## What goes where

| In the repo | Linked to | Mode |
|---|---|---|
| `zsh/zshrc`, `zshenv`, `zprofile` | `~/.zshrc`, `~/.zshenv`, `~/.zprofile` | shell |
| `zsh/zsh_plugins.txt` | `~/.zsh_plugins.txt` (antidote) | shell |
| `starship/starship.toml` | `~/.config/starship.toml` | shell |
| `atuin/config.toml` | `~/.config/atuin/config.toml` | shell |
| `git/gitconfig`, `git/ignore` | `~/.gitconfig`, `~/.config/git/ignore` | full |
| `config/alacritty`, `config/yazi`, `config/karabiner` (macOS) | `~/.config/...` | full |
| `packages/Brewfile`, `packages/apt.txt` | installed | full |

Edits to linked files are edits to the repo: commit them from `~/.dotfiles`.

**Machine-local, never committed:** `~/.zshrc.local` (hosts, aliases with IPs, work tools; seeded from `zsh/zshrc.local.example`), `~/.zprofile.local`, `~/.gitconfig.local` (credential helpers, URL rewrites). This repo is public: no secrets, no private hostnames. API keys belong in the OS keychain (see the example file).

## Shell notes

- Startup is ~0.1 s. Profile with `ZPROF=1 zsh -i -c exit`.
- Plugins: edit `zsh/zsh_plugins.txt`; the next shell recompiles it. Update them with `antidote update`.
- Tool init scripts (starship, atuin) are cached in `~/.cache/zsh/`; they refresh when the binary changes.
- `nvm` and `thefuck` load on first use; the default node is on `PATH` from the start.
- Ctrl-R is atuin (Ctrl-R again cycles global/host/session/directory). Up arrow is plain zsh history. Cross-machine history sync is opt-in: `atuin register` or `atuin login`.

## Keeping the package list current

```sh
brew bundle dump --file=- --tap --formula --cask | grep -E '^(tap|brew|cask) ' > packages/Brewfile
```

## Try it in a container

```sh
docker build -t dotfiles . && docker run --rm -it dotfiles          # MODE=shell
docker build --build-arg MODE=full -t dotfiles . && docker run --rm -it dotfiles
```

## Testing on a docker host

Each scenario runs install + verify in its own container from the working tree (uncommitted changes included); containers stay up for inspection.

```sh
tests/remote.sh laptop                 # rsync to a docker host over ssh, run all scenarios (~1 min)
tests/remote.sh laptop sudo-shell      # one scenario; `list` shows them, `clean` removes containers
tests/docker.sh                        # same, on a local docker
ssh laptop docker exec -it -u dev dotfiles-sudo-shell zsh -l   # look inside (root for fresh-*/debian-*)
```

Logs: `tests/.logs/<scenario>.log` on the docker host. Iterate here, then push for CI.

## CI

`.github/workflows/ci.yml` runs shellcheck, then installs in each environment and runs `tests/verify.sh`: links in place, zsh starts with nothing on stderr, prompt / atuin / fzf / plugins / completion loaded, average startup under 1 s, and for `full` git, node, nvim, go. It also re-runs the installer to check it changes nothing, and runs weekly to catch upstream breakage.
