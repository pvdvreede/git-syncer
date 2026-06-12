# Git Sidecar Watcher

A lightweight, automated Git sidecar container designed for Kubernetes, Docker Compose, or local development. It clones a repository on boot, watches a shared directory for realtime file modifications using Linux kernel `inotify` events, and automatically pulls, commits, and pushes updates back to the remote repository.

Unlike polling-based solutions that waste CPU, this project reacts instantly to file changes while maintaining a near-zero idle resource footprint.

---

## Architecture Overview

```
 ┌─────────────────────────┐               ┌─────────────────────────┐
 │                         │               │                         │
 │  Application Container  │               │     Sidecar Watcher     │
 │                         │   Shared Vol  │                         │
 │  Writes/Edits Files ───┼──────────────►│ Watches via inotifywait │
 │                         │  (emptyDir)   │                         │
 └─────────────────────────┘               └───────────┬─────────────┘
                                                       │
                                                       ▼  (Auto Push)
                                             ┌───────────────────┐
                                             │  Remote Git Repo  │
                                             │  (GitHub/GitLab)  │
                                             └───────────────────┘
```

The sidecar pattern relies on a shared file system volume. The **Watcher Container** initializes the repository into the shared directory. The **Application Container** mounts that same directory and performs its standard file operations. The Watcher instantly catches those writes and pushes them upstream.

---

## Features

- **Instant Event-Driven Triggers:** Uses `inotifywait` to hook directly into filesystem events (`modify`, `create`, `delete`).
- **Low Resource Overhead:** Zero CPU consumption while idling.
- **Bootstrapping on Startup:** Clones the repository automatically if the targeted folder is empty.
- **Conflict Prevention:** Executes a `git pull --rebase` prior to committing to smoothly integrate upstream modifications.
- **Self-Loop Exclusion:** Automatically ignores modifications inside the `.git/` folder to prevent cascading infinite loops.
- **Debounce Resiliency:** Pauses briefly after an event to ensure multi-file or rapid batch writes complete fully before triggering a single, unified commit.

---

## File Structure

- `git-watcher.sh`: The core bash engine that initializes the repository and runs the `inotifywait` processing loop.
- `Dockerfile`: A minimal Alpine-based environment package with `git`, `openssh`, and `inotify-tools`.

---

## Core Components

### 1. The Startup and Loop Script (`git-watcher.sh`)

```bash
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
```

### 2. Docker Setup (`Dockerfile`)

```dockerfile
FROM alpine:3.19

# Install lightweight operational dependencies
RUN apk add --no-cache     git     openssh-client     inotify-tools     coreutils

COPY git-watcher.sh /usr/local/bin/git-watcher.sh
RUN chmod +x /usr/local/bin/git-watcher.sh

ENTRYPOINT ["/usr/local/bin/git-watcher.sh"]
```

---

## Configuration Variables

Configure the container runtime behavior using these environment variables:

| Variable | Default | Description |
| :--- | :--- | :--- |
| `GIT_REPO_URL` | *Required* | The absolute Git URI (SSH format recommended for sidecars). |
| `REPO_DIR` | `/data/repo` | The path to the shared mount inside the container. |
| `GIT_BRANCH` | `main` | Target branch to pull from and push to. |
| `DEBOUNCE_DELAY` | `2` | Duration (seconds) to wait after a file event before committing. |
| `GIT_USER_NAME` | `Git Watcher Sidecar` | Name used for auto-generated git commits. |
| `GIT_USER_EMAIL` | `sidecar@watcher.local`| Email used for auto-generated git commits. |

---

## Deployment Implementations

### Kubernetes Pod Manifest (Sidecar Pattern)

In Kubernetes, share a common folder using an `emptyDir` volume mount. Ensure your SSH credentials or Git secrets are made available via a standard Kubernetes Secret or ConfigMap.

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: application-with-git-watcher
  labels:
    app: stateful-service
spec:
  volumes:
    - name: shared-data
      emptyDir: {}
    - name: ssh-key-secret
      secret:
        secretName: git-ssh-key
        defaultMode: 0400

  containers:
    # 1. Main Application Container
    - name: app-container
      image: nginx:alpine
      volumeMounts:
        - name: shared-data
          mountPath: /usr/share/nginx/html

    # 2. Git Watcher Sidecar Container
    - name: git-watcher-sidecar
      image: your-registry/git-watcher:latest
      env:
        - name: GIT_REPO_URL
          value: "git@github.com:youruser/your-content-repo.git"
        - name: REPO_DIR
          value: "/usr/share/nginx/html"
        - name: GIT_BRANCH
          value: "main"
      volumeMounts:
        - name: shared-data
          mountPath: /usr/share/nginx/html
        - name: ssh-key-secret
          mountPath: /root/.ssh/id_rsa
          subPath: id_rsa
```

### Docker Compose Configuration

For localized system runtime testing or simple single-host docker configurations:

```yaml
version: '3.8'

services:
  app:
    image: alpine
    command: >
      sh -c "while true; do echo 'App Update' >> /data/runtime.log; sleep 10; done"
    volumes:
      - shared_volume:/data

  watcher:
    build: .
    environment:
      - GIT_REPO_URL=git@github.com:youruser/your-content-repo.git
      - REPO_DIR=/data
      - GIT_USER_NAME=Compose Watcher
      - GIT_USER_EMAIL=compose@watcher.local
    volumes:
      - shared_volume:/data
      - ~/.ssh/id_rsa:/root/.ssh/id_rsa:ro

volumes:
  shared_volume:
```

---

## Crucial Operational Safeguards

1. **Race Conditions & Partial Writes:** If your application generates hefty files or multi-part directory dependencies sequentially, `inotifywait` catches the first event instantly. The configured `DEBOUNCE_DELAY` allows a brief, necessary window for file transactions to settle completely before the script attempts to add and push them. Increase this delay if dealing with large file buffers.
2. **Authentication:** Ensure host key checking behaves correctly or disable it selectively if running in an isolated environment by adding `StrictHostKeyChecking no` via an SSH configuration file inside your container build.
3. **Branch Protections:** If pushing straight back into your mainline branch, ensure branch protection rules on your upstream repository (such as GitHub or GitLab) do not block programmatic commits or require unsigned push validations.
