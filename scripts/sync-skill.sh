#!/bin/bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <pull|push> <architecture-sync|prompt-workflow>" >&2
    exit 2
fi
action=$1
skill=$2
case "$action" in pull|push) ;; *) echo "Unknown action: $action" >&2; exit 2 ;; esac
case "$skill" in
    architecture-sync|prompt-workflow) ;;
    *) echo "Unknown skill: $skill" >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.."
project=$(git rev-parse --show-toplevel)
prefix=".agents/skills/$skill"
if [[ -n $(git status --porcelain --untracked-files=normal) ]]; then
    echo "Commit or stash local changes before syncing a skill." >&2
    exit 1
fi
if [[ $(git -C "$prefix" rev-parse --show-toplevel) != "$project" ]]; then
    echo "$prefix must be a subtree of this repository, not a nested Git checkout." >&2
    exit 1
fi

workspace=$(mktemp -d "${TMPDIR:-/tmp}/hdjanitor-skills.XXXXXX")
cleanup() {
    result=$?
    trap - EXIT
    if [[ $result -eq 0 ]]; then
        rm -rf -- "$workspace"
    else
        echo "Sync stopped. Temporary files retained at: $workspace" >&2
        if git rev-parse --verify -q MERGE_HEAD >/dev/null; then
            echo "Resolve and commit the local merge, or run git merge --abort." >&2
        fi
    fi
}
trap cleanup EXIT

remote_git=(git)
if command -v gh >/dev/null 2>&1; then
    remote_git+=(-c 'credential.helper=!gh auth git-credential')
fi
shared="$workspace/shared"
"${remote_git[@]}" clone --quiet --single-branch --branch master \
    https://github.com/3den/skills.git "$shared"

if [[ $action == pull ]]; then
    tip=$(git -C "$shared" subtree split --prefix="$skill")
    git fetch --quiet "$shared" "$tip"
    git subtree merge --prefix="$prefix" "$tip"
else
    # Rejoin the split so a later pull recognizes edits already published here.
    tip=$(git subtree split --prefix="$prefix" --rejoin)
    git -C "$shared" fetch --quiet "$project" "$tip"
    # Use this project's identity for the temporary checkout's merge commit.
    for field in name email; do
        if value=$(git config "user.$field"); then
            git -C "$shared" config "user.$field" "$value"
        fi
    done
    git -C "$shared" subtree split --prefix="$skill" --rejoin >/dev/null
    git -C "$shared" subtree merge --prefix="$skill" "$tip"
    "${remote_git[@]}" -C "$shared" push origin HEAD:master
fi
echo "Finished $action for $skill."
