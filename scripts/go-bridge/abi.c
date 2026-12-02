// SPDX-License-Identifier: MIT
#include "wireguard.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void logger(void *context, int level, const char *message) {
    if (context && level == 1 && message && *message)
        ++*(int *)context;
}

int main(int argc, char **argv) {
    if (argc != 2) return EXIT_FAILURE;
    const char *version = wgVersion();
    if (!version || strcmp(version, argv[1]) != 0) {
        fprintf(stderr, "Unexpected embedded engine revision: %s\n", version ? version : "(null)");
        free((void *)version);
        return EXIT_FAILURE;
    }
    free((void *)version);

    int errors = 0;
    wgSetLogger(&errors, logger);
    int handle = wgTurnOn("", -1);
    wgSetLogger(NULL, NULL);
    if (handle >= 0 || errors != 1 || wgSetConfig(-1, "") == 0 || wgGetConfig(-1))
        return EXIT_FAILURE;
    wgBumpSockets(-1);
    wgDisableSomeRoamingForBrokenMobileSemantics(-1);
    wgTurnOff(-1);
    return EXIT_SUCCESS;
}
