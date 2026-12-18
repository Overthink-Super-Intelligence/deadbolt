#!/bin/bash
# One-line install for Deadbolt on a Mac:
#
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Overthink-Super-Intelligence/deadbolt/main/get.sh)"
#
# It downloads the latest release's source, builds it on your Mac and runs install.sh, which
# asks for your password once. Code built on your own Mac isn't blocked by Gatekeeper, so no
# signed download is needed. Run it again to update. Set DEADBOLT_REF to install another
# branch or tag (for example DEADBOLT_REF=main).
#
# Everything is inside main(), so a download cut off halfway runs nothing.

main() {
  set -euo pipefail
  local repo="https://github.com/Overthink-Super-Intelligence/deadbolt.git"
  local dir="$HOME/Library/Application Support/Deadbolt/source"

  say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
  fail() { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }

  [[ "$(uname)" == "Darwin" ]] || fail "Deadbolt for Mac only runs on macOS. For Android, get the APK from the releases page."
  [[ $EUID -ne 0 ]] || fail "Run this as yourself, not with sudo. It asks for your password when it needs it."
  local major; major="$(sw_vers -productVersion | cut -d. -f1)"
  (( major >= 14 )) || fail "Deadbolt needs macOS 14 or later (this Mac has $(sw_vers -productVersion))."

  if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swift >/dev/null 2>&1; then
    say "Deadbolt is built on your Mac, which needs Apple's command line tools"
    xcode-select --install 2>/dev/null || true
    fail "Finish installing the command line tools in the window that just opened, then run this command again."
  fi

  local ref="${DEADBOLT_REF:-}"
  if [[ -z "$ref" ]]; then
    ref="$(git ls-remote --tags --refs "$repo" 'v*' | sed 's#.*refs/tags/##' | sort -V | tail -1)"
    [[ -n "$ref" ]] || ref=main
  fi

  if [[ -d "$dir/.git" ]]; then
    say "Updating the source to $ref"
    git -C "$dir" fetch --quiet --tags --force origin
    git -C "$dir" checkout --quiet --force "$ref" 2>/dev/null || git -C "$dir" checkout --quiet --force "origin/$ref"
  else
    say "Downloading Deadbolt $ref"
    mkdir -p "$(dirname "$dir")"
    git clone --quiet "$repo" "$dir"
    git -C "$dir" checkout --quiet "$ref" 2>/dev/null || git -C "$dir" checkout --quiet "origin/$ref"
  fi
  cd "$dir"

  # A local signing certificate, so macOS keeps Deadbolt's permissions across updates.
  if [[ -x scripts/make-signing-cert.sh ]]; then
    say "Making a local signing certificate (once)"
    scripts/make-signing-cert.sh || say "Couldn't make it. Deadbolt still works, but updates will ask for permissions again."
  fi

  say "Building and installing (asks for your password)"
  sudo ./install.sh
  echo
  echo "Source kept in: $dir"
  echo "To update, run the same command again. To remove: sudo \"$dir/uninstall.sh\""
}

main "$@"
