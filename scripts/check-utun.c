// SPDX-License-Identifier: MIT
// Look up the registered control without connecting or creating an interface.
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/ioctl.h>
#include <sys/kern_control.h>
#include <sys/sys_domain.h>
#include <net/if_utun.h>
#include <unistd.h>

int main(void) {
    int fd = socket(PF_SYSTEM, SOCK_DGRAM, SYSPROTO_CONTROL);
    if (fd < 0) {
        perror("PF_SYSTEM control socket");
        return 1;
    }
    struct ctl_info info = {0};
    strlcpy(info.ctl_name, UTUN_CONTROL_NAME, sizeof(info.ctl_name));
    int ok = ioctl(fd, CTLIOCGINFO, &info) == 0;
    if (!ok) perror("utun control lookup");
    close(fd);
    return !ok;
}
