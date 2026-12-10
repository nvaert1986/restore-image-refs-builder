# restore-image-refs-builder

Build scripts that rebuild the restore-VM kernel of Proxmox VE / Proxmox Backup
Server single-file restore with the read-only ReFS driver from
[linux-refs](https://github.com/nvaert1986/linux-refs) **v1.5.3**
(`CONFIG_REFS_FS=y`). With the resulting package, "File Restore" in the PVE GUI
on a PBS backup can browse ReFS volumes of Windows guests: ReFS 1.1 and 1.2
(Windows Server 2012, 2012 R2) and ReFS 3.x (Windows Server 2016 to 2025,
Windows 10/11), read-only.

**Unofficial.** This project is not made, endorsed or supported by Proxmox Server
Solutions GmbH. Proxmox is a registered trademark of Proxmox Server Solutions
GmbH. If you have a Proxmox subscription, go back to the stock package before
asking Proxmox support about file-restore problems.

**No binaries.** This repository contains only the build recipe. You build the
package yourself, on your own machine, from Proxmox's public sources and the
linux-refs release; `build.sh` downloads them at pinned commits and checksums.

## What linux-refs 1.5.3 changes for restores

This recipe builds linux-refs 1.5.3, a fix release of the 1.5 series (no change to
how other volumes are read). Both fixes concern files and folders that 1.5.2
refused; it never returned wrong data for them:

- Big files moved to another folder on volumes made as ReFS 3.4 or older (Windows
  Server 2019, Windows 10, also after a newer Windows upgraded them to 3.7 or 3.14)
  could not be read when they had many fragments or named streams. They read
  normally now.
- Some folders on ReFS 3.4 volumes that Windows Server 2025 upgraded could not be
  opened ("more rows than counted"), after Windows' own failed renames or moves
  left a stored entry count below the real one. They open with all their entries.

## What the package changes on the host

The build produces a local rebuild of Proxmox's `proxmox-backup-restore-image`
1.1.0. Only two files under `/usr/lib/x86_64-linux-gnu/proxmox-backup/file-restore/`
are involved:

| File | Change |
|---|---|
| `bzImage` | restore-VM kernel, rebuilt with ReFS built in |
| `initramfs.img` | none, byte-identical to Proxmox's |

The host kernel (`proxmox-kernel`), the bootloader, services and running VMs are
not touched, and no reboot is needed. The kernel only runs inside the short-lived
restore VM, and the disk is passed to it read-only.

### Why the package keeps Proxmox's package name

File restore looks for its kernel in the files of `proxmox-backup-restore-image`.
The local build therefore keeps that package name, with the version
`1.1.0+refs1.5.3`, so that installing it replaces Proxmox's package and
reverting is a normal downgrade. The package marks itself as an unofficial local
rebuild: the version suffix, the maintainer field, the description and a
changelog entry all say so.

## Requirements

- Any x86-64 Linux machine with podman, git, curl and binutils (`ar`); rootless
  podman works. A workstation or a build VM is best: the kernel build is heavy,
  so do not build on a production node.
- About 6 GB of free space for the work folder.
- Internet access to `git.proxmox.com`, `download.proxmox.com`, `github.com` and
  the Debian mirrors (for the Debian 13 build container).

## Build

```
git clone https://github.com/nvaert1986/restore-image-refs-builder.git
cd restore-image-refs-builder
build/build.sh ~/restore-image-work
```

Steps of `build.sh`:

1. Fetch Proxmox's `proxmox-backup-restore-image` source and its kernel and ZFS
   submodules at the commits of the 1.1.0 release, and `fs/refs` from the
   linux-refs `v1.5.3` tag.
2. Download Proxmox's binary 1.1.0 package and check its SHA-256 (its
   `initramfs.img` and doc files are reused unchanged).
3. Build the kernel in a Debian 13 podman container with the steps of Proxmox's
   `src/Makefile`, plus `fs/refs` and `CONFIG_REFS_FS=y`.
4. Repack the package with the new `bzImage`.
5. Compare the `bzImage` with the reference build.

Result: `~/restore-image-work/dist/proxmox-backup-restore-image_1.1.0+refs1.5.3_amd64.deb`.
A failed step points to its log in the work folder. Running it again with the
same work folder reuses the downloaded sources.

`build/build.sh WORKDIR stock` also builds the kernel without ReFS, to compare
with Proxmox's own `bzImage`.

### Check the result

The build is reproducible. At the end `build.sh` prints the SHA-256 of your
`bzImage` and compares it with the reference build:

| Reference | |
|---|---|
| `bzImage` SHA-256 | `d53503f51e6e399a7493d5d17d7c7f1d9d72d110eaa5fb1e015c47f46797b6dd` |
| toolchain | gcc 14.2.0-19, binutils 2.44-3 (Debian 13) |

With the same toolchain your image matches byte for byte. If Debian has updated
gcc or binutils since, the hash differs and `build.sh` prints both toolchain
versions; the kernel is then built from the same sources with a newer compiler.

## Install (per node, as root)

Copy the `.deb` to the node and install it:

```
apt install ./proxmox-backup-restore-image_1.1.0+refs1.5.3_amd64.deb
dpkg-query -W proxmox-backup-restore-image     # 1.1.0+refs1.5.3
```

The install fires the `proxmox-backup-restore-image-update` trigger, which makes
`proxmox-backup-file-restore` rebuild `/var/cache/proxmox-backup/file-restore-initramfs.img`.
No service restart and no reboot are needed.

File restore runs on the node that handles the request: the node under which you
open the storage in the GUI tree. Install the package on every node where ReFS
restores should work.

## After installing

### 1. Stop restore VMs that are still running

A restore VM keeps running after a restore and is reused for the same backup
snapshot until it has been idle for 10 minutes. A VM started before the install
still runs Proxmox's original kernel, so ReFS volumes keep failing with
`all mounts failed or no supported file system` until it stops. List and stop them:

```
proxmox-file-restore status
proxmox-file-restore stop '<name as printed by status>'
```

Or wait 10 minutes without using File Restore. Also close File Restore windows that
were open during the install.

### 2. Check the installed files

```
dpkg-query -W proxmox-backup-restore-image
sha256sum /usr/lib/x86_64-linux-gnu/proxmox-backup/file-restore/bzImage
```

The version must be `1.1.0+refs1.5.3` and the SHA-256 must be the one `build.sh`
printed for your build. Proxmox's original `bzImage` starts with `60c7cc3a61c9`.

### 3. Verify with a restore

Open File Restore on a PBS backup of a VM with a ReFS volume and open its
partition. Then check the restore VM log on the same node:

```
grep -E "Supported FS|refs" /var/log/proxmox-backup/file-restore/qemu.log | tail -n 5
```

- The newest `Supported FS:` line must contain `refs` (between `erofs` and `btrfs`).
  Without `refs`, the VM still booted the old kernel: go back to step 1.
- A successful mount logs `mounting '/dev/vdXN' succeeded, fstype: 'refs'`.

Also open a normal NTFS or ext4 volume once, to confirm other file systems still work.

### If a ReFS volume still does not mount

With `refs` in `Supported FS`, the daemon tries ReFS on every partition. The driver
stays silent on volumes that are not ReFS at all; any other refusal shows in the
same log as a `mount error on '/dev/vdXN' (refs)` line or a line starting with
`refs:` that gives the reason. Check the volume on the Windows side (PowerShell, as
admin):

```
Get-Volume | ft DriveLetter,FileSystem,Size
fsutil fsinfo refsinfo D:
manage-bde -status
```

BitLocker volumes, Windows dynamic disks and ReFS on Storage Spaces inside the guest
are not supported.

## Revert

```
apt install --allow-downgrades proxmox-backup-restore-image=1.1.0
```

This installs Proxmox's original from the Proxmox repository again.

## Proxmox updates

No apt pin is needed. Version `1.1.0+refs1.5.3` sorts above `1.1.0` and below
`1.1.1`, so:

- `apt upgrade` does not swap it back to 1.1.0;
- when Proxmox releases a newer restore image, apt installs theirs and ReFS support
  is gone until the recipe is updated for the new version (`build/sources.conf`)
  and you build again.

## Licensing

- The scripts in this repository are GPL-2.0-only (`COPYING`).
- The build downloads and combines third-party sources under their own licenses:
  Linux with Ubuntu's and Proxmox's patches (GPL-2.0), ZFS (CDDL-1.0, built into the
  kernel the same way as in Proxmox's own package), the linux-refs ReFS driver
  (GPL-2.0) and Proxmox's packaging. See Proxmox's `debian/copyright` and the
  linux-refs repository.
- The package you build is meant for your own nodes. If you pass it on to others,
  the obligations of those licenses (such as offering the corresponding source)
  and Proxmox's trademark policy apply to you.

## How it was built and checked (2026-11-30, rebuilt for linux-refs 1.5.2 on 2026-12-04 and for 1.5.3 on 2026-12-10)

- Source: `git.proxmox.com/git/proxmox-backup-restore-image.git` at `029559c`
  ("bump version to 1.1.0"), submodules ubuntu-kernel `49ecb900` (Ubuntu-7.0.0-43.43i1,
  Linux 7.0.14) and ZFS `71a9f957` (zfs-2.4.4); Proxmox's kernel and ZFS patches;
  `config-base` + `allnoconfig`, ZFS built in via `copy-builtin`, the same steps as
  their `src/Makefile`. ReFS from `git archive v1.5.3 fs/refs` of linux-refs.
- Toolchain: Debian 13 container, gcc 14.2.0-19 and binutils 2.44, the same as in
  Proxmox's own `bzImage` banner.
- A stock rebuild (no ReFS) matches Proxmox's `bzImage` in size and in all strings
  except build stamps (version banner, built-in initramfs mtime), so source, config
  and compiler are the same as theirs.
- Kernel config difference stock vs refs: only `CONFIG_REFS_FS=y`, `CONFIG_CRC64=y`,
  `CONFIG_CRC64_ARCH=y` (`build/kernel-config-*`). No compiler warnings from `fs/refs`.
- Package test in a clean Debian 13 container with Proxmox's
  `proxmox-backup-file-restore` 4.2.8-1: stock 1.1.0, then the rebuilt package, then
  back to 1.1.0. The trigger regenerated the cache each time, Proxmox's `bzImage` was
  back after the revert and `dpkg --verify` was clean. (Done with the 1.5.1 package;
  the 1.5.3 package differs only in `bzImage` and the version strings, and this test
  was not repeated.)
- 1.5.3: the build ran twice, in two fresh work folders, with the same builder image
  and toolchain as the 1.5.1 and 1.5.2 builds; both gave the `bzImage` SHA-256 above and the
  same `.deb`. The `initramfs.img` in the package is byte-identical to Proxmox's.

## Boot tests (2026-12-10, QEMU with KVM, linux-refs 1.5.3)

Run with the linux-refs 1.5.3 kernel test harness (`tests/kernel/run.sh`,
`lab-pass.sh`, KUnit not expected because this kernel has none), against the
reference `bzImage`:

- Lab batches a, b and g: 138 lab disks byte-identical to their manifests (ReFS 3.1,
  3.2, 3.3, 3.4, 3.7, 3.14; 4 KiB and 64 KiB clusters; damaged copies fail only the
  damaged file; EFS files refused as expected; upgraded and replayed volumes; 4Kn;
  Win11; compression; xattrs; stream snapshots; reparse; a non-ReFS disk refused).
  No oops, panic, warning or hang. Log: `test-results/lab-pass-abg.txt`.
- ReFS 1.x, lab batches k and j: 20 disks byte-identical (Server 2012 = ReFS 1.1,
  Server 2012 R2 = ReFS 1.2, 1.x volumes left on newer Windows), and 8 fault-injected
  1.x builder volumes mounted and walked without a kernel report.
  Log: `test-results/lab-pass-kj.txt`.
- The 1.5.2 moved-file fix still holds: a Windows Server 2025 volume with files moved
  to another directory (lab image `t082b`, files `f10` and `f14`). With this kernel
  both files have their own inode number and their content matches Windows' scan
  (the 1.5.1 kernel gave `f14` the inode of `f10` and wrong data on this image).
  Log: `test-results/t082b-moved-files.txt`.
- The two 1.5.3 fixes were checked in the linux-refs 1.5.3 release gate: KUnit cases
  for both rules, and a test that reads every file and folder of 33 Windows-written
  lab volumes with moved files (1.5.2 fails on 28 of them, 1.5.3 reads them all).
  That test was not repeated with this kernel: those volumes have no manifest for the
  kernel test harness.
- ext4 and NTFS (ntfs3) still mount and read in 256 MiB of RAM, and `refs` is listed
  in `/proc/filesystems` as a block filesystem (what the restore daemon tries).
  Console: `test-results/ext4-ntfs-console.txt`, init: `test-results/fscheck-init.c`.

## End-to-end test (2026-12-01, with the 1.5.1 package)

On a production PVE node with the package installed, PVE File Restore on a PBS
backup of a Windows VM mounted and browsed an 800 GB ReFS 3.4 volume (4 KiB
clusters, 512-byte sectors). The first attempt failed because a restore VM started
before the install was still running the old kernel; after stopping it (see
"After installing", step 1) the restore worked. NTFS, FAT32 and ext4 volumes still
open through File Restore with this kernel.

## Not tested yet

- The remaining lab batches on this kernel (large volume, ReFS 3.5 to 3.13, 3.x fault
  injection). The driver passed them in the linux-refs 1.5.3 release gate.
