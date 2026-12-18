#!/usr/bin/env bash
# Build Wine for LINE 26.7 chat photos without changing system Wine.
# Install Wine's build dependencies and the i686 and x86_64 MinGW C/C++ compilers first.
set -euo pipefail

here=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
patch_file="$here/wine-process-image-file-mapping.patch"
version=11.23
dest="$HOME/.local/opt/line-linux-wine-$version"
archive="wine-$version.tar.xz"
sha256=b3eeee8837383b3eefb65e5b95851a2568d1dc54702cb100207dd0082b1a227f
jobs=${JOBS:-4}

die() { echo "$*" >&2; exit 1; }
[[ $# == 0 ]] || die "Usage: JOBS=4 $0"
(( EUID != 0 )) || die "Run this as your normal user."
[[ $jobs =~ ^[1-9][0-9]*$ ]] || die "JOBS must be a positive integer."
[[ -r $patch_file ]] || die "Missing $patch_file"
[[ ! -e $dest && ! -L $dest ]] || die "Already exists: $dest. Move it aside before rebuilding."
for tool in curl sha256sum tar xz patch make bison flex perl pkg-config \
            {i686,x86_64}-w64-mingw32-{gcc,g++}; do
  command -v "$tool" >/dev/null || die "Missing $tool. Install Wine's build dependencies and MinGW."
done

mkdir -p "$(dirname "$dest")"
work=$(mktemp -d "$dest.build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
curl -fSL --proto '=https' --proto-redir '=https' --retry 3 \
  "https://dl.winehq.org/wine/source/${version%%.*}.x/$archive" -o "$archive"
echo "$sha256  $archive" | sha256sum -c -
tar -xf "$archive"
cd "wine-$version"
patch --batch --forward -p1 --fuzz=0 < "$patch_file"
./tools/make_requests

mkdir ../build
cd ../build
"../wine-$version/configure" --prefix="$dest" --enable-archs=i386,x86_64 --disable-tests \
  --with-x --with-freetype --with-fontconfig --with-gnutls \
  CFLAGS="${CFLAGS:--O1}" i386_CFLAGS="${i386_CFLAGS:--O1}" x86_64_CFLAGS="${x86_64_CFLAGS:--O1}"
make -j"$jobs"
make install-lib DESTDIR="$work/stage"
"$work/stage$dest/bin/wine" --version
mv -T "$work/stage$dest" "$dest"

echo "Quit LINE and back up your prefix before trying the new build."
printf 'LINE_WINE=%q line-linux sign && LINE_WINE=%q line-linux launch\n' "$dest/bin/wine" "$dest/bin/wine"
