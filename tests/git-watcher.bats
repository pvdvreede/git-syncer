#!/usr/bin/env bats

setup() {
    # Create temp directories for the test
    TEST_ROOT=$(mktemp -d)
    REPO_DIR="$TEST_ROOT/repo"
    MOCK_BIN="$TEST_ROOT/bin"
    mkdir -p "$REPO_DIR"
    mkdir -p "$MOCK_BIN"
    
    # Add mock bin to PATH
    export PATH="$MOCK_BIN:$PATH"
    
    # Mock git: just log calls and return success
    cat <<EOF > "$MOCK_BIN/git"
#!/bin/sh
echo "git \$*" >> "$TEST_ROOT/git_log"
exit 0
EOF
    chmod +x "$MOCK_BIN/git"

    # Mock inotifywait: return after a short delay or based on a file
    cat <<EOF > "$MOCK_BIN/inotifywait"
#!/bin/sh
# To prevent infinite loop during tests, we can make it exit 
# if a specific flag is set, or just sleep and exit.
sleep 0.1
exit 0
EOF
    chmod +x "$MOCK_BIN/inotifywait"

    export GIT_REPO_URL="https://github.com/test/repo.git"
    export REPO_DIR="$REPO_DIR"
    export DEBOUNCE_DELAY=0
}

teardown() {
    rm -rf "$TEST_ROOT"
}

@test "clones repository if .git directory is missing" {
    # Run the script in background, then kill it after a short time
    # since it's an infinite loop.
    timeout 1s bash git-watcher.sh &
    PID=$!
    sleep 0.5
    kill $PID || true

    grep "git clone --branch main https://github.com/test/repo.git $REPO_DIR" "$TEST_ROOT/git_log"
}

@test "configures git identity if variables are provided" {
    export GIT_USER_NAME="Test User"
    export GIT_USER_EMAIL="test@example.com"

    timeout 1s bash git-watcher.sh &
    PID=$!
    sleep 0.5
    kill $PID || true

    grep "git config user.name Test User" "$TEST_ROOT/git_log"
    grep "git config user.email test@example.com" "$TEST_ROOT/git_log"
}

@test "executes sync pipeline on inotify event" {
    # Create .git dir so it doesn't clone
    mkdir -p "$REPO_DIR/.git"
    
    # Mock git status to return changes
    cat <<EOF > "$MOCK_BIN/git"
#!/bin/sh
if [ "\$1" = "status" ]; then
  echo "M modified_file.txt"
else
  echo "git \$*" >> "$TEST_ROOT/git_log"
fi
exit 0
EOF
    chmod +x "$MOCK_BIN/git"

    timeout 2s bash git-watcher.sh &
    PID=$!
    sleep 1
    kill $PID || true

    grep "git pull --rebase origin main" "$TEST_ROOT/git_log"
    grep "git add -A" "$TEST_ROOT/git_log"
    grep "git commit -m Auto-commit on change:" "$TEST_ROOT/git_log"
    grep "git push origin main" "$TEST_ROOT/git_log"
}

@test "skips commit if no changes are detected" {
    mkdir -p "$REPO_DIR/.git"
    
    # Mock git status to return nothing (no changes)
    cat <<EOF > "$MOCK_BIN/git"
#!/bin/sh
if [ "\$1" = "status" ]; then
  exit 0
else
  echo "git \$*" >> "$TEST_ROOT/git_log"
fi
exit 0
EOF
    chmod +x "$MOCK_BIN/git"

    timeout 2s bash git-watcher.sh &
    PID=$!
    sleep 1
    kill $PID || true

    grep "git pull --rebase origin main" "$TEST_ROOT/git_log"
    # Ensure no commit or push happened
    ! grep "git commit -m Auto-commit on change:" "$TEST_ROOT/git_log"
    ! grep "git push origin main" "$TEST_ROOT/git_log"
}
