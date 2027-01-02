# List the commands
default:
    @just --list

# Build and check both Python disks, keeping them in DIR if given (Linux, or a Mac with Lima)
check *DIR:
    python/linux.sh check {{ DIR }}

# Build one Python disk: aarch64 or x86_64 (Linux, or a Mac with Lima)
build ARCH DISK:
    python/linux.sh build {{ ARCH }} {{ DISK }}

# Start the Release disks workflow on main; signing still waits for approval
release:
    gh workflow run release.yml --ref main

# Rewrite index-v1.toml from the published release that python/VERSION names
index:
    python/index.sh

# Show recent workflow runs
runs:
    gh run list --limit 10

# Return to an up-to-date main
main:
    git switch main
    git pull --ff-only origin main

# Push this branch, open its pull request (auser's merge once checked), and return to main
[positional-arguments]
pr *ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    branch=$(git symbolic-ref --short HEAD)
    [[ $branch != main ]] || { echo "Commit to a branch first, not main" >&2; exit 1; }
    [[ -z $(git status --porcelain) ]] || { echo "Commit or stash your changes first" >&2; exit 1; }
    # gh takes the title and body from the commits since origin/main.
    git fetch -q origin main
    git push -u origin "$branch"
    url=$(gh pr list --head "$branch" --state open --json url --jq '.[].url')
    if [[ -n $url ]]; then
      echo "Updated $url"
    else
      gh pr create --base main --head "$branch" --fill "$@"
    fi
    # The owner's pull requests merge themselves once the required check passes.
    if [[ $(gh api user --jq .login) == auser ]]; then
      gh pr merge "$branch" --auto --merge ||
        echo "Not set to merge itself: is Allow auto-merge on in the repository's settings?" >&2
    fi
    just main
