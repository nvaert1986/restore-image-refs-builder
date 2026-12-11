#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Build the PBS restore-VM kernel like proxmox-backup-restore-image's src/Makefile
# (kernel-img target only). Usage: build-kernel.sh stock|refs  (runs in the container, /w = work dir)
set -euo pipefail
variant=$1
out=/w/out-$variant
B=/build/proxmox-backup-restore-image-1.1.0/build
rm -rf /build && mkdir -p $B
cp -a /w/src/src/submodules /w/src/src/patches $B/
rm -rf $B/submodules/*/.git   # Proxmox builds from a copied tree without git metadata
K=$B/submodules/ubuntu-kernel
Z=$B/submodules/zfsonlinux
cp /w/src/src/config-base $K/config-base
cd $K
for p in ../../patches/kernel/*.patch; do patch -sNp1 < $p; done
if [ "$variant" = refs ]; then
	# same steps as linux-refs scripts/kernel-integrate.sh, from the v1.6.0 tag export
	cp -a /w/refs-src/fs/refs fs/refs
	sed -i '/source "fs\/ntfs3\/Kconfig"/a source "fs/refs/Kconfig"' fs/Kconfig
	grep -q 'source "fs/refs/Kconfig"' fs/Kconfig
	echo 'obj-$(CONFIG_REFS_FS)		+= refs/' >> fs/Makefile
	printf '\n# Microsoft ReFS, read-only (linux-refs 1.6.0)\nCONFIG_REFS_FS=y\n' >> config-base
fi
export KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=proxmox KBUILD_BUILD_VERSION=1 \
	KBUILD_BUILD_TIMESTAMP="Thu Oct 29 18:16:54 UTC 2026"
KCONFIG_ALLCONFIG=config-base make -s allnoconfig
make -s -j"$(nproc)" HAVE_XXHASH=n prepare scripts
cd $Z
for p in ../../patches/zfs/*.patch; do patch -sNp1 < $p; done
sh autogen.sh >/dev/null 2>&1
./configure -q --enable-linux-builtin --with-linux=../../submodules/ubuntu-kernel --with-linux-obj=../../submodules/ubuntu-kernel >/dev/null
./copy-builtin ../../submodules/ubuntu-kernel >/dev/null
cd $K
./scripts/config -e CONFIG_ZFS
make -s -j"$(nproc)" HAVE_XXHASH=n
rm -rf $out && mkdir -p $out
cp arch/x86/boot/bzImage .config System.map $out/
{ dpkg-query -W -f 'gcc ${Version}, ' gcc-14; dpkg-query -W -f 'binutils ${Version}\n' binutils; } > $out/toolchain
echo "BUILD OK $variant"
