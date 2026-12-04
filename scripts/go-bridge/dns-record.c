// SPDX-License-Identifier: MIT
// Ask mDNSResponder to select the resolver for an explicit AAAA record.
// No server address, interface index, or direct DNS socket is supplied.
#include <arpa/inet.h>
#include <dns_sd.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

struct result {
    bool done;
    int status;
};

static void reply(DNSServiceRef service, DNSServiceFlags flags, uint32_t interface,
                  DNSServiceErrorType error, const char *name, uint16_t type,
                  uint16_t rrclass, uint16_t length, const void *data,
                  uint32_t ttl, void *context)
{
    (void)service;
    (void)interface;
    (void)name;
    (void)ttl;
    struct result *result = context;
    if (error == kDNSServiceErr_NoError && !(flags & kDNSServiceFlagsAdd))
        return;
    result->done = true;
    if (error == kDNSServiceErr_Timeout || error == kDNSServiceErr_NoSuchRecord) {
        printf("dns-error %d\n", (int)error);
        return;
    }
    char address[INET6_ADDRSTRLEN];
    if (error || type != kDNSServiceType_AAAA || rrclass != kDNSServiceClass_IN ||
        length != sizeof(struct in6_addr) || !inet_ntop(AF_INET6, data, address, sizeof(address))) {
        fprintf(stderr, "Unexpected DNS service reply (error %d, type %u, length %u)\n",
                (int)error, type, length);
        result->status = EXIT_FAILURE;
        return;
    }
    puts(address);
}

int main(int argc, char **argv)
{
    if (argc != 2)
        return EXIT_FAILURE;
    DNSServiceRef service = NULL;
    struct result result = {false, EXIT_SUCCESS};
    DNSServiceErrorType err = DNSServiceQueryRecord(&service, kDNSServiceFlagsTimeout,
        kDNSServiceInterfaceIndexAny, argv[1], kDNSServiceType_AAAA, kDNSServiceClass_IN,
        reply, &result);
    while (!err && !result.done)
        err = DNSServiceProcessResult(service);
    if (service)
        DNSServiceRefDeallocate(service);
    if (err)
        fprintf(stderr, "DNS service request failed (%d)\n", (int)err);
    return err ? EXIT_FAILURE : result.status;
}
