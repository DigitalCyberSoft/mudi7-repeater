/*
 * Send an Android-style private driver command to the qcacld wlan.ko on the
 * Mudi 7 and print the driver's reply, e.g.
 *   qcacld-drvcmd wlan4 GETROAMTRIGGER
 *   qcacld-drvcmd wlan4 'SETROAMTRIGGER -70'
 * The driver takes SIOCDEVPRIVATE+1 (0x89f1, __hdd_ioctl) with a 16-byte
 * {buffer, used_len, total_len} struct (hdd_driver_ioctl copies 0x10 bytes)
 * and writes any reply back into the buffer (hdd_driver_command).
 * Build: aarch64-openwrt-linux-musl-gcc -static -O2 -Wall -o qcacld-drvcmd qcacld-drvcmd.c
 */
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <net/if.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <linux/sockios.h>

struct priv_cmd {
	char *buf;
	int used_len;
	int total_len;
};

int main(int argc, char **argv)
{
	char buf[512];
	struct priv_cmd pc;
	struct ifreq ifr;
	int s;

	if (argc != 3) {
		fprintf(stderr, "usage: %s <ifname> '<command>'\n", argv[0]);
		return 2;
	}
	if (strlen(argv[2]) >= sizeof(buf) || strlen(argv[1]) >= IFNAMSIZ) {
		fprintf(stderr, "qcacld-drvcmd: argument too long\n");
		return 2;
	}
	memset(buf, 0, sizeof(buf));
	strcpy(buf, argv[2]);
	pc.buf = buf;
	pc.used_len = (int)strlen(buf) + 1;
	pc.total_len = (int)sizeof(buf);
	memset(&ifr, 0, sizeof(ifr));
	strcpy(ifr.ifr_name, argv[1]);
	ifr.ifr_data = (void *)&pc;

	s = socket(AF_INET, SOCK_DGRAM, 0);
	if (s < 0) {
		perror("qcacld-drvcmd: socket");
		return 1;
	}
	if (ioctl(s, SIOCDEVPRIVATE + 1, &ifr) < 0) {
		perror("qcacld-drvcmd: ioctl");
		close(s);
		return 1;
	}
	close(s);
	buf[sizeof(buf) - 1] = '\0';
	printf("%s\n", buf);
	return 0;
}
