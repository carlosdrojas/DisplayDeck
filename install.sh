#!/bin/zsh
# Builds DisplayDeck from source, installs it to /Applications and opens it.
# Works from a clone, or on its own: curl -fsSL <raw url>/install.sh | zsh
set -euo pipefail
main() {
  if [[ $(uname -s) != Darwin || $(uname -m) != arm64 ]]; then
    echo "DisplayDeck needs an Apple Silicon Mac." >&2; exit 1
  fi
  if ! xcode-select -p >/dev/null 2>&1; then
    echo "Install Apple's command line tools first: xcode-select --install" >&2; exit 1
  fi
  local dir=${1:-}
  if [[ -z $dir || ! -f $dir/Package.swift ]]; then
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    git clone --quiet --depth 1 https://github.com/carlosdrojas/DisplayDeck.git "$tmp/DisplayDeck"
    dir=$tmp/DisplayDeck
  fi
  "$dir/build.sh" --install
  open /Applications/DisplayDeck.app
  echo "DisplayDeck is running. Look for the display icon in your menu bar."
}
# When piped, $ZSH_SCRIPT is empty and the source is cloned instead.
here=""
[[ -n ${ZSH_SCRIPT:-} && -f ${ZSH_SCRIPT:-} ]] && here=${ZSH_SCRIPT:A:h}
main "$here"
