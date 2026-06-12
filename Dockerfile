FROM alpine:3.19 AS base

# Install lightweight operational dependencies
RUN apk add --no-cache git openssh-client inotify-tools coreutils bash

# Production image
FROM base AS app
COPY git-watcher.sh /usr/local/bin/git-watcher.sh
RUN chmod +x /usr/local/bin/git-watcher.sh

ENTRYPOINT ["/usr/local/bin/git-watcher.sh"]

# Test environment
FROM base AS test
RUN git clone https://github.com/bats-core/bats-core.git /opt/bats-core
COPY . /app
WORKDIR /app
CMD ["/opt/bats-core/bin/bats", "tests/git-watcher.bats"]

