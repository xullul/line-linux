#!/usr/bin/env bash
# Install everything needed to run LINE on Linux, then LINE itself.
#
#   curl -fsSL https://raw.githubusercontent.com/xullul/line-linux/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/xullul/line-linux/main/install.sh | bash -s -- --yes
#
# or from a clone: ./install.sh [options]
#
#   --yes      don't ask the package manager for confirmation
#   --no-deps  skip system packages
#   --system-wine  skip the private Wine build for LINE
#   --dry-run  only check that the packages can be installed
#
# line-linux is copied to ~/.local/share/line-linux/app; a clone can be
# deleted afterwards. Run `line-linux uninstall` to undo.
set -euo pipefail

# Everything runs inside main, so that when this script is piped into bash,
# bash has read all of it before the first command runs.
main() {
  local repo=${LINE_LINUX_REPO:-xullul/line-linux} ref=${LINE_LINUX_REF:-main}
  local app=${XDG_DATA_HOME:-$HOME/.local/share}/line-linux/app
  local deps=1 dry=0 yes=() arg system=0 wine_args=()
  for arg in "$@"; do
    case $arg in
      --yes|-y) yes=(--yes) ;;
      --no-deps) deps=0 ;;
      --system-wine) system=1 ;;
      --dry-run) dry=1 ;;
      -h|--help) usage; return 0 ;;
      *) echo "unknown option: $arg (see --help)" >&2; return 2 ;;
    esac
  done

  if (( EUID == 0 )); then
    echo "Run this as your normal user; sudo is used only to install packages." >&2
    return 1
  fi

  # Use the folder this script is in when it's a line-linux checkout;
  # otherwise download line-linux from GitHub.
  local src='' tmp=''
  if [[ -n ${BASH_SOURCE[0]:-} && -f ${BASH_SOURCE[0]} ]]; then
    src=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
    [[ -x $src/bin/line-linux ]] || src=
  fi
  if [[ -z $src ]]; then
    command -v curl >/dev/null && command -v tar >/dev/null ||
      { echo "Downloading line-linux needs curl and tar. Install them, then run this again." >&2; return 1; }
    tmp=$(mktemp -d)
    # shellcheck disable=SC2064 # expand $tmp now
    trap "rm -rf '$tmp'" EXIT
    # LINE_LINUX_ARCHIVE points at another archive, for testing.
    local url=${LINE_LINUX_ARCHIVE:-https://github.com/$repo/archive/$ref.tar.gz} proto=()
    [[ -n ${LINE_LINUX_ARCHIVE:-} ]] || proto=(--proto '=https' --proto-redir '=https')
    printf '\033[1;32m==>\033[0m Downloading line-linux from %s\n' "$url"
    curl -fsSL "${proto[@]}" "$url" | tar -xz -C "$tmp" --strip-components=1
    [[ -x $tmp/bin/line-linux ]] || { echo "The download doesn't contain line-linux" >&2; return 1; }
    src=$tmp
  fi

  local default=0
  if "$src/bin/line-linux" _use-default-wine; then default=1; fi
  if (( default && !system )); then
    local libc
    libc=$(getconf GNU_LIBC_VERSION 2>/dev/null || true)
    if [[ $(uname -m) == x86_64 && $libc == 'glibc '* ]] &&
       printf '%s\n' 2.38 "${libc#glibc }" | sort -VC; then
      echo "LINE will use its own patched Wine 11.23 for chat photos. System Wine stays unchanged."
      echo "Quit LINE before updating. Use --system-wine to skip the private build."
      wine_args=(--bundled-wine)
    else
      echo "Using system Wine. The LINE photo fix requires x86-64 Linux with glibc 2.38 or later." >&2
    fi
  fi

  if (( dry )); then
    "$src/bin/line-linux" deps --dry-run "${wine_args[@]}"
    return
  fi

  (( deps )) && "$src/bin/line-linux" deps "${yes[@]}" "${wine_args[@]}"

  if [[ $src != "$app" ]]; then
    rm -rf "$app.new"
    mkdir -p "$app.new"
    cp -r "$src/bin" "$src/lib" "$src/config" "$src/LICENSE" "$src/README.md" "$app.new/"
    if (( ${#wine_args[@]} )); then
      install_wine "$app"
    elif (( default )) && ! command -v wine >/dev/null; then
      echo "System Wine is missing. Install Wine or rerun without --no-deps." >&2
      return 1
    elif (( !default && !system )) && [[ -f $app/wine/.sha256 ]]; then
      # A one-off prefix or Wine override must not remove the default build.
      cp -a "$app/wine" "$app.new/wine"
    fi
    local server="$app.new/wine/bin/wineserver" prefix=${app%/*}/prefix
    [[ -x $server ]] || server="$app/wine/bin/wineserver"
    if [[ -x $server && -f $prefix/system.reg ]] &&
       ! WINEPREFIX="$prefix" timeout 5 "$server" -w; then
      echo "Quit LINE from the tray and wait for Wine to exit before updating." >&2
      return 1
    fi
    rm -rf "$app"
    mv "$app.new" "$app"
  fi

  "$app/bin/line-linux" setup
}

install_wine() (
  local app=$1 sha=4e75080ad7d39c7edb40009fc8eac995a6e3f7c0605354f69e584f74851c725d
  local url=https://github.com/xullul/line-linux/releases/download/wine-11.23/wine-11.23-linux-x86_64.tar.gz
  cd "$app.new"
  trap 'rm -f wine.tar.gz' EXIT
  if [[ -x $app/wine/bin/wine && -x $app/wine/bin/wineserver &&
        $(cat "$app/wine/.sha256" 2>/dev/null) == "$sha" ]]; then
    cp -a "$app/wine" wine
  else
    echo "Downloading Wine for LINE (157 MiB)"
    curl -fSL --proto '=https' --proto-redir '=https' --retry 3 "$url" -o wine.tar.gz
    echo "$sha  wine.tar.gz" | sha256sum -c -
    mkdir wine
    tar -xzf wine.tar.gz -C wine --strip-components=1
    echo "$sha" > wine/.sha256
  fi
  wine/bin/wine --version
  wine/bin/wineserver --version
)

usage() {
  cat <<'EOF'
Install line-linux and its packages, then run the official LINE installer.

  curl -fsSL https://raw.githubusercontent.com/xullul/line-linux/main/install.sh | bash
  curl -fsSL https://raw.githubusercontent.com/xullul/line-linux/main/install.sh | bash -s -- --yes
  ./install.sh [options]          (from a clone)

  --yes      don't ask the package manager for confirmation
  --no-deps  skip system packages
  --system-wine  skip the private Wine build for LINE
  --dry-run  only check that the packages can be installed

line-linux is copied to ~/.local/share/line-linux/app. Run `line-linux uninstall` to undo.
EOF
}

# Give prompts the terminal only for the duration of main. Otherwise a
# piped Bash keeps reading commands from the terminal after setup finishes.
if [[ ! -t 0 ]] && (: </dev/tty) 2>/dev/null; then
  main "$@" </dev/tty
else
  main "$@"
fi
