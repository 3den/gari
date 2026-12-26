#!/bin/zsh
# An explicit "sh script" ignores the shebang.
[ -n "${ZSH_VERSION:-}" ] || exec /bin/zsh "$0" "$@"
set -eu

if (( EUID == 0 )); then
  if [[ ${SUDO_UID:-0} == 0 ]]; then
    printf 'Run this from your regular macOS account.\n' >&2
    exit 1
  fi
  HOME=$(/usr/bin/dscacheutil -q user -a uid "$SUDO_UID" | /usr/bin/sed -n 's/^dir: //p')
  if [[ $HOME != /* || $HOME == / || ! -d $HOME ]]; then
    printf 'Could not find the invoking user’s home directory.\n' >&2
    exit 1
  fi
fi

EXCLUDE_DIRS=$(cat <<EOF
/System
/opt/homebrew
$HOME/Library/Caches
$HOME/Library/Logs
$HOME/Library/Developer
$HOME/.cache
$HOME/.npm
$HOME/.gradle
$HOME/.cargo
$HOME/.pnpm-store
$HOME/Library/pnpm
$HOME/.yarn
$HOME/.vscode
$HOME/.cursor
$HOME/.nvm
$HOME/.pyenv
$HOME/.rustup
$HOME/.bun
$HOME/.local
$HOME/.ollama
EOF
)

mode=${1:-}
usage="Usage: ${0:t} [--check]"
if (( $# == 1 )) && [[ $mode == -h || $mode == --help ]]; then
  printf '%s\n' "$usage" 'Use --check to report status without making changes.'
  exit 0
fi
if (( $# > 1 )) || [[ -n $mode && $mode != --check ]]; then
  printf '%s\n' "$usage" >&2
  exit 2
fi
if [[ $OSTYPE != darwin* ]]; then
  printf 'Run this script on macOS.\n' >&2
  exit 1
fi

if [[ -d "$HOME/Code" ]]; then
  EXCLUDE_DIRS+=$'\n'"$(/usr/bin/find "$HOME/Code" -type d \
    \( -name .git -o -name node_modules -o -name .next -o -name .venv \) \
    -prune ! -name .git -print)"
fi

result=0
while IFS= read -r directory; do
  [[ -n $directory ]] || continue

  if ! current_status=$(/usr/bin/tmutil isexcluded "$directory"); then
    current_status="[Check failed]  $directory"
    result=1
  elif [[ $mode != --check && $current_status == '[Included]'* ]]; then
    if (( EUID == 0 )); then
      /usr/bin/tmutil addexclusion -p "$directory" || result=1
    else
      /usr/bin/sudo /usr/bin/tmutil addexclusion -p "$directory" || result=1
    fi
    current_status=$(/usr/bin/tmutil isexcluded "$directory") ||
      current_status="[Check failed]  $directory"
    [[ $current_status == '[Excluded]'* ]] || result=1
  fi

  printf '%s\n' "$current_status"
done <<< "$EXCLUDE_DIRS"
exit "$result"
