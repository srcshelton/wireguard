/* SPDX-License-Identifier: MIT
 *
 * Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
 */

#ifndef RINGLOGGER_H
#define RINGLOGGER_H

#include <stdint.h>
#include <stdbool.h>

struct log;
struct log_cursor {
    uint32_t next_index;
    uint32_t generation;
    bool initialized;
};
enum { LOG_CAPACITY = 2048 };
int clear_log(struct log *log);
/* Returns 1 to replace prior rows, 0 for incremental updates, or a negative errno. */
int read_log_updates(struct log *log, struct log_cursor *cursor, void *ctx, void (*cb)(const char *, uint64_t, void *));
void write_msg_to_log(struct log *log, const char *tag, const char *msg);
int write_log_to_file(const char *file_name, struct log *input_log);
uint32_t view_lines_from_cursor(struct log *input_log, uint32_t cursor, void *ctx, void(*)(const char *, uint64_t, void *));
struct log *open_log(const char *file_name);
void close_log(struct log *log);
bool probe_log_entries(const char *file_name, bool scan_wrapped_cursor);

#endif
