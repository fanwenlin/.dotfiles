# Try the dotfiles in a throwaway Ubuntu container:
#   docker build -t dotfiles . && docker run --rm -it dotfiles
# Build arg MODE=shell|full (default shell).
FROM ubuntu:24.04
ARG MODE=shell
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends sudo curl ca-certificates \
 && useradd -m -s /bin/bash dev && echo 'dev ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/dev
USER dev
WORKDIR /home/dev
COPY --chown=dev:dev . /home/dev/.dotfiles
RUN ~/.dotfiles/install.sh "$MODE" --no-chsh
CMD ["zsh", "-l"]
