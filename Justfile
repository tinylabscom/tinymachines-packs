# List the commands
default:
    @just --list

# Check that every recipe still makes the disks in its lock (needs tinymachine)
check:
    #!/usr/bin/env bash
    set -euo pipefail
    for recipe in packs/*.toml; do tinymachine package build --check "$recipe"; done

# Build a pack, signed with this machine's own key, into DIR (needs tinymachine)
build NAME DIR:
    tinymachine package build packs/{{ NAME }}.toml {{ DIR }}

# Take the newest packages for a pack and write its lock again; review the change
update NAME:
    #!/usr/bin/env bash
    set -euo pipefail
    made=$(mktemp -d)
    trap 'rm -rf "$made"' EXIT
    tinymachine package build --update packs/{{ NAME }}.toml "$made"
    git diff --stat packs

# Start the Release workflow on main; signing still waits for approval
release:
    gh workflow run release.yml --ref main

# Rewrite index-v1.toml from the published release of each pack in release/packs.txt
index:
    ./index.sh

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
