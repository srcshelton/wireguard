/* SPDX-License-Identifier: MIT
 *
 * Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
 */

#ifndef RINGLOGGER_H
#define RINGLOGGER_H

#include <stdint.h>
#include <stdbool.h>

struct log;
void write_msg_to_log(struct log *log, const char *tag, const char *msg);
int write_log_to_file(const char *file_name, const struct log *input_log);
uint32_t view_lines_from_cursor(const struct log *input_log, uint32_t cursor, void *ctx, void(*)(const char *, uint64_t, void *));
struct log *open_log(const char *file_name);
void close_log(struct log *log);
bool probe_log_entries(const char *file_name, bool scan_wrapped_cursor);

#endif
