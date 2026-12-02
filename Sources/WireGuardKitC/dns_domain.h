/* SPDX-License-Identifier: MIT */
#ifndef WG_DNS_DOMAIN_H
#define WG_DNS_DOMAIN_H

#include <stdbool.h>
#include <stddef.h>

/* An ASCII host suffix, optionally rooted. Numeric-only names would be
 * ambiguous with IP literals (including mistyped addresses). */
static inline bool wg_valid_dns_domain(const char *name, size_t length)
{
	if (length && name[length - 1] == '.')
		--length;
	if (!length || length > 253)
		return false;

	size_t label_length = 0;
	bool has_letter_or_hyphen = false;
	for (size_t i = 0; i < length; ++i) {
		char c = name[i];
		if (c == '.') {
			if (!label_length || name[i - 1] == '-')
				return false;
			label_length = 0;
			continue;
		}
		if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))
			has_letter_or_hyphen = true;
		else if (c == '-' && label_length)
			has_letter_or_hyphen = true;
		else if (c < '0' || c > '9')
			return false;
		if (++label_length > 63)
			return false;
	}
	return label_length && name[length - 1] != '-' && has_letter_or_hyphen;
}
#endif
