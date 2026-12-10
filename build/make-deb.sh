#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Repack Proxmox's proxmox-backup-restore-image 1.1.0 with the ReFS kernel.
# Only bzImage changes; initramfs.img stays byte-identical to Proxmox's.
# Runs in the builder container, /w = work dir.
set -euo pipefail
VER=1.1.0+refs1.5.3
# fixed date: the same inputs give the same package
DATE="Mon, 30 Nov 2026 15:48:00 +0100"
export SOURCE_DATE_EPOCH=$(date -d "$DATE" +%s)
P=proxmox-backup-restore-image
R=/w/pkgroot
rm -rf $R && mkdir -p $R/DEBIAN
cp -a /w/orig/usr $R/
D=$R/usr/lib/x86_64-linux-gnu/proxmox-backup/file-restore
cp /w/out-refs/bzImage $D/bzImage
cmp /w/orig/usr/lib/x86_64-linux-gnu/proxmox-backup/file-restore/initramfs.img $D/initramfs.img
DOC=$R/usr/share/doc/$P
zcat /w/orig/usr/share/doc/$P/changelog.gz > /tmp/old
{
cat <<CL
$P ($VER) trixie; urgency=medium

  * Local rebuild of 1.1.0 for single-file restore from Microsoft ReFS
    volumes. The restore-VM kernel (Ubuntu-7.0.0-43.43i1, Linux 7.0.14,
    Proxmox config-base and patches) is rebuilt with the read-only ReFS
    driver of linux-refs v1.5.3 built in (CONFIG_REFS_FS=y). Nothing else
    changes; initramfs.img is Proxmox's file, byte for byte.
  * To go back:
    apt install --allow-downgrades $P=1.1.0

 -- nvaert1986 <25772781+nvaert1986@users.noreply.github.com>  $DATE

CL
cat /tmp/old
} | gzip -9n > $DOC/changelog.gz
cat >> $DOC/copyright <<'CR'

Files: bzImage (fs/refs, built in)
Copyright: linux-refs authors
License: GPL-2.0-only
Comment: Microsoft ReFS read-only driver, linux-refs v1.5.3,
 https://github.com/nvaert1986/linux-refs
CR
size=$(du -sk --exclude=DEBIAN $R | cut -f1)
cat > $R/DEBIAN/control <<CT
Package: $P
Version: $VER
Architecture: amd64
Maintainer: nvaert1986 <25772781+nvaert1986@users.noreply.github.com>
Installed-Size: $size
Recommends: proxmox-backup-file-restore
Breaks: proxmox-backup-file-restore (<< 3.4.2-1)
Section: admin
Priority: optional
Homepage: https://github.com/nvaert1986/restore-image-refs-builder
Description: Kernel/initramfs images for Proxmox Backup single-file restore (ReFS)
 Proxmox's proxmox-backup-restore-image 1.1.0 with the restore-VM kernel
 rebuilt to include the read-only Microsoft ReFS driver (linux-refs 1.5.3),
 so single-file restore can browse ReFS volumes of Windows guests.
 Local, unofficial rebuild. Revert with:
 apt install --allow-downgrades proxmox-backup-restore-image=1.1.0
CT
cp /w/orig/triggers $R/DEBIAN/triggers
find $R -exec touch -h -d @$SOURCE_DATE_EPOCH {} +
(cd $R && find usr -type f -print0 | sort -z | xargs -0 md5sum) > $R/DEBIAN/md5sums
mkdir -p /w/dist
dpkg-deb --root-owner-group -Zxz --build $R /w/dist/${P}_${VER}_amd64.deb
lintian --no-tag-display-limit /w/dist/${P}_${VER}_amd64.deb || true
