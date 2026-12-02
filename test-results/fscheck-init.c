// Minimal init: mount vda as ext4 and vdb as ntfs3 read-only, report, power off.
#include <stdio.h>
#include <string.h>
#include <dirent.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/reboot.h>
#include <unistd.h>
static void try(const char *dev, const char *dir, const char *fs)
{
	mkdir(dir, 0755);
	if (mount(dev, dir, fs, MS_RDONLY, NULL)) { printf("FSCHECK: %s %s FAIL mount: %m\n", fs, dev); return; }
	DIR *d = opendir(dir); struct dirent *e; int n = 0;
	while (d && (e = readdir(d))) { printf("FSCHECK: %s entry %s\n", fs, e->d_name); n++; }
	if (d) closedir(d);
	char p[256], buf[128] = ""; snprintf(p, sizeof(p), "%s/hello.txt", dir);
	FILE *f = fopen(p, "r"); if (f) { if (fgets(buf, sizeof(buf), f)) printf("FSCHECK: %s read %s", fs, buf); fclose(f); }
	printf("FSCHECK: %s %s OK (%d entries)\n", fs, dev, n);
	umount(dir);
}
int main(void)
{
	mkdir("/dev", 0755); mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
	mkdir("/proc", 0755); mount("proc", "/proc", "proc", 0, NULL);
	try("/dev/vda", "/mnt-ext4", "ext4");
	try("/dev/vdb", "/mnt-ntfs", "ntfs3");
	FILE *f = fopen("/proc/filesystems", "r"); char l[128];
	while (f && fgets(l, sizeof(l), f)) if (!strstr(l, "nodev")) printf("FSCHECK: blockfs %s", l);
	if (f) fclose(f);
	printf("FSCHECK: done\n"); fflush(stdout); sync();
	reboot(RB_POWER_OFF); return 0;
}
