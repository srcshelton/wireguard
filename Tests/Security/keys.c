/* SPDX-License-Identifier: MIT */
#include <CommonCrypto/CommonRandom.h>
#include <string.h>
#include "x25519.h"

#ifdef TEST_RANDOM_FAILURE
CCRNGStatus test_random(void *bytes, size_t count)
{
    memset(bytes, 0xff, count);
    return kCCRNGFailure;
}
#endif

int main(void)
{
    unsigned char a[32] = {0}, b[32] = {0};
#ifdef TEST_RANDOM_FAILURE
    return curve25519_generate_private_key(a) || memcmp(a, b, sizeof(a));
#else
    return !curve25519_generate_private_key(a) || !curve25519_generate_private_key(b)
        || !memcmp(a, b, sizeof(a)) || (a[0] & 7) || (a[31] & 192) != 64;
#endif
}
