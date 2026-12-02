#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# build.sh: fetch the pinned sources, build the restore-VM kernel with ReFS
# in a Debian 13 podman container and repack Proxmox's package around it.
#
# Usage: build/build.sh WORKDIR [stock]
#   WORKDIR  empty or reused work folder (needs about 6 GB)
#   stock    also build the kernel without ReFS (to compare with Proxmox's)
# Result: WORKDIR/dist/proxmox-backup-restore-image_<version>_amd64.deb
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
w=${1:?usage: build.sh WORKDIR [stock]}
case ${2:-} in ""|stock) ;; *) echo "usage: build.sh WORKDIR [stock]" >&2; exit 2;; esac

# prerequisites
for c in podman git curl ar tar sha256sum; do
	command -v "$c" >/dev/null || { echo "build: '$c' is missing, install it first" >&2; exit 1; }
done
mkdir -p "$w"
w=$(cd "$w" && pwd)
free_kb=$(df -Pk "$w" | awk 'NR == 2 { print $4 }')
if (( free_kb < 6 * 1024 * 1024 )) && [[ ! -d $w/src/.git ]]; then
	echo "build: less than 6 GB free in $w" >&2
	exit 1
fi
# shellcheck source=build/sources.conf
. "$here/sources.conf"

fetch() { # DIR URL COMMIT
	if [[ ! -d $1/.git ]]; then
		git init -q "$1"
		git -C "$1" fetch -q --depth 1 "$2" "$3"
		git -C "$1" checkout -q FETCH_HEAD
	fi
	[[ $(git -C "$1" rev-parse HEAD) == "$3" ]] ||
		{ echo "build: $1 is not at $3" >&2; exit 1; }
}

# Proxmox's source and its two submodules, at the commits of their release
echo "build: fetching sources"
fetch "$w/src" "$PROXMOX_REPO" "$PROXMOX_COMMIT"
fetch "$w/src/src/submodules/ubuntu-kernel" "$KERNEL_REPO" "$KERNEL_COMMIT"
fetch "$w/src/src/submodules/zfsonlinux" "$ZFS_REPO" "$ZFS_COMMIT"

# linux-refs fs/refs at the release tag
if [[ ! -d $w/refs-src/fs/refs ]]; then
	rm -rf "$w/refs-git" "$w/refs-src"
	git clone -q --depth 1 --branch "$REFS_TAG" "$REFS_REPO" "$w/refs-git"
	mkdir -p "$w/refs-src"
	git -C "$w/refs-git" archive "$REFS_TAG" fs/refs | tar -x -C "$w/refs-src"
fi

# Proxmox's binary package: the initramfs and the doc files are reused as is
deb=$w/proxmox-backup-restore-image_${PROXMOX_VERSION}_amd64.deb
[[ -f $deb ]] || curl -sSf -o "$deb" "$PROXMOX_DEB_URL"
echo "$PROXMOX_DEB_SHA256  $deb" | sha256sum -c --quiet
rm -rf "$w/orig" && mkdir -p "$w/orig"
(cd "$w/orig" && ar x "$deb" && tar -xf data.tar.* && tar -xf control.tar.* ./triggers)

img=localhost/restore-image-refs-builder:trixie
if ! podman image exists "$img"; then
	echo "build: builder image"
	nice -n 19 ionice -c3 podman build -q -t "$img" -f "$here/Containerfile" "$here" >/dev/null
fi
cp "$here/build-kernel.sh" "$here/make-deb.sh" "$w/"
run() { nice -n 19 ionice -c3 podman run --rm -v "$w":/w:Z "$img" "$@"; }
for v in refs ${2:-}; do
	echo "build: kernel ($v), log in $w/build-$v.log"
	run /w/build-kernel.sh "$v" >"$w/build-$v.log" 2>&1 ||
		{ echo "build: kernel ($v) failed, see $w/build-$v.log" >&2; exit 1; }
done
echo "build: package"
run /w/make-deb.sh >"$w/build-deb.log" 2>&1 ||
	{ echo "build: package failed, see $w/build-deb.log" >&2; exit 1; }

# compare with the reference build
sum=$(sha256sum "$w/out-refs/bzImage" | cut -d' ' -f1)
echo
echo "bzImage SHA-256: $sum"
if [[ $sum == "$REF_BZIMAGE_SHA256" ]]; then
	echo "Matches the reference build byte for byte."
else
	echo "Differs from the reference build ($REF_BZIMAGE_SHA256)."
	echo "Your toolchain: $(cat "$w/out-refs/toolchain")"
	echo "Reference:      $REF_TOOLCHAIN"
	echo "A different compiler version gives a different but equivalent kernel;"
	echo "with the same toolchain the image must match."
fi
echo
ls -1 "$w"/dist/*.deb
