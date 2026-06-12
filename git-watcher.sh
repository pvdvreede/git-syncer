#!/bin/sh
set -e

REPO_DIR="${REPO_DIR:-/data/repo}"
BRANCH="${GIT_BRANCH:-main}"
DEBOUNCE_DELAY="${DEBOUNCE_DELAY:-2}"

# 1. Boot-time initialization
if [ ! -d "$REPO_DIR/.git" ]; then
    echo "[INFO] Shared directory empty. Cloning repository..."
    git clone --branch "$BRANCH" "$GIT_REPO_URL" "$REPO_DIR"
fi

cd "$REPO_DIR"

# Configure Git Identity if provided
if [ -n "$GIT_USER_NAME" ]; then git config user.name "$GIT_USER_NAME"; fi
if [ -n "$GIT_USER_EMAIL" ]; then git config user.email "$GIT_USER_EMAIL"; fi

echo "[INFO] Initialized. Watching for file system changes in $REPO_DIR..."

# 2. Continuous Event Processing Loop
while true; do
    # Blocks natively until an event fires. Excludes the .git internal directory.
    inotifywait -r -e modify -e create -e delete -e move --exclude "\.git/" "$REPO_DIR"

    echo "[INFO] Change detected. Debouncing for $DEBOUNCE_DELAY seconds to allow write operations to settle..."
    sleep "$DEBOUNCE_DELAY"

    echo "[INFO] Executing synchronization pipeline..."

    # Always pull changes down first to mitigate branch divergence
    git pull --rebase origin "$BRANCH"

    # Check for local staging modifications
    if [ -n "$(git status --porcelain)" ]; then
        git add -A
        git commit -m "Auto-commit on change: $(date +'%Y-%m-%d %H:%M:%S UTC')"
        git push origin "$BRANCH"
        echo "[SUCCESS] Changes synchronized successfully."
    else
        echo "[INFO] No meaningful changes staged. Skipping commit."
    fi
done
