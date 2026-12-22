#!/bin/bash
# Installs Overture: live wallpapers and a lock screen built around your music.
#
#   curl -fsSL https://raw.githubusercontent.com/Pallepadehat/Overture/main/install.sh | bash
#
# It downloads the latest Overture.dmg from GitHub Releases, puts the app in /Applications (replacing an older
# copy) and opens it. It also clears the "downloaded from the internet" flag, so a release that isn't notarized by
# Apple still opens without a warning.
#
# Options (after `bash -s --` when piping):
#   path/to/Overture.dmg   install from a .dmg you already have instead of downloading
#   --no-open                    don't open the app afterwards
#
# OVERTURE_INSTALL_DIR overrides /Applications; OVERTURE_DMG_URL overrides where the .dmg comes from.
#
# Everything runs inside main(), so a download cut off half way can't run half a script.

set -euo pipefail

# Global, not local to main(): the clean-up below runs after main() has returned.
tmp=""

say() { printf '\033[1m🎵 %s\033[0m\n' "$*"; }
die() { printf '\033[31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

main() {
  local repo="Pallepadehat/Overture"
  local url="${OVERTURE_DMG_URL:-https://github.com/${repo}/releases/latest/download/Overture.dmg}"
  local dest="${OVERTURE_INSTALL_DIR:-/Applications}"
  local app="Overture.app"
  local process="Overture"
  local bundle_id="dev.patrickjak.overture"
  local open_after=1 dmg=""

  for arg in "$@"; do
    case "${arg}" in
      --no-open) open_after=0 ;;
      -h | --help) sed -n '2,16p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//'; exit 0 ;;
      *.dmg) dmg="${arg}" ;;
      *) die "Unknown option: ${arg}" ;;
    esac
  done

  [[ "$(uname -s)" == "Darwin" ]] || die "Overture is a Mac app."
  local major
  major="$(sw_vers -productVersion | cut -d. -f1)"
  (( major >= 26 )) || die "Overture needs macOS 26 or later (you have $(sw_vers -productVersion))."

  tmp="$(mktemp -d)"
  # Clean up however it ends, keeping the real exit status.
  trap 'status=$?; hdiutil detach "$tmp/mount" -quiet -force >/dev/null 2>&1 || true; rm -rf "$tmp"; exit $status' EXIT

  if [[ -z "${dmg}" ]]; then
    say "Downloading Overture…"
    curl -fL --progress-bar "${url}" -o "$tmp/Overture.dmg" \
      || die "Couldn't download ${url}. Is there a release with Overture.dmg attached?"
    dmg="$tmp/Overture.dmg"
  fi
  [[ -f "${dmg}" ]] || die "No such file: ${dmg}"

  hdiutil attach "${dmg}" -nobrowse -readonly -noautoopen -mountpoint "$tmp/mount" -quiet \
    || die "Couldn't open the disk image."
  [[ -d "$tmp/mount/${app}" ]] || die "The disk image doesn't have ${app} in it."

  # A running copy has to quit before the new one moves in.
  if pgrep -x "${process}" >/dev/null; then
    say "Quitting the running copy…"
    osascript -e "tell application id \"$bundle_id\" to quit" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x "${process}" >/dev/null || break; sleep 0.5; done
    pkill -x "${process}" 2>/dev/null || true
  fi

  say "Installing to ${dest}…"
  # Runs as you, or with sudo when the folder isn't yours to write (an empty array trips bash 3.2's `set -u`).
  local use_sudo=""
  if [[ -e "${dest}/${app}" && ! -w "${dest}/${app}" ]] || { [[ -d "${dest}" ]] && [[ ! -w "${dest}" ]]; }; then
    say "${dest} needs your password."
    use_sudo=1
  fi
  run() { if [[ -n "$use_sudo" ]]; then sudo "$@"; else "$@"; fi; }
  run mkdir -p "${dest}"
  run rm -rf "${dest}/${app}"
  run ditto "$tmp/mount/${app}" "${dest}/${app}"
  # A disk image made without notarization would be blocked while it carries the download flag.
  run xattr -dr com.apple.quarantine "${dest}/${app}" 2>/dev/null || true

  say "Overture is installed in ${dest}."
  if (( open_after )); then
    open "${dest}/${app}"
    say "Look for Overture in your menu bar. Its settings open the first time."
  fi
}

main "$@"
