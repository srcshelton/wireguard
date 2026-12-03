/* SPDX-License-Identifier: MIT */
#include "../../Sources/Shared/Logging/ringlogger.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

struct results {
    unsigned count;
    char last[512];
};

static void capture(const char *line, uint64_t timestamp, void *context)
{
    struct results *result = context;
    assert(timestamp);
    ++result->count;
    snprintf(result->last, sizeof(result->last), "%s", line);
}

static void send_byte(int fd)
{
    char byte = '1';
    assert(write(fd, &byte, 1) == 1);
}

static void wait_byte(int fd)
{
    char byte;
    assert(read(fd, &byte, 1) == 1);
}

int main(int argc, char **argv)
{
    assert(argc == 3);
    struct log *reader = open_log(argv[1]);
    struct log *clearer = open_log(argv[1]);
    assert(reader && clearer);
    struct stat before, after;
    assert(stat(argv[1], &before) == 0);
    int ready[2], resume[2];
    assert(pipe(ready) == 0 && pipe(resume) == 0);
    pid_t child = fork();
    assert(child >= 0);
    if (child == 0) {
        close(ready[0]);
        close(resume[1]);
        struct log *provider = open_log(argv[1]);
        assert(provider);
        write_msg_to_log(provider, "NET", "before clear");
        send_byte(ready[1]);
        wait_byte(resume[0]);
        // The provider still has its original mapping and was never reopened.
        write_msg_to_log(provider, "NET", "after clear");
        close_log(provider);
        _exit(0);
    }
    close(ready[1]);
    close(resume[0]);
    wait_byte(ready[0]);
    struct log_cursor cursor = { 0 };
    struct results rows = { 0 };
    assert(read_log_updates(reader, &cursor, &rows, capture) == 1 && rows.count == 1);
    assert(!strcmp(rows.last, "[NET] before clear"));
    assert(clear_log(clearer) == 0);
    assert(stat(argv[1], &after) == 0 && before.st_ino == after.st_ino && before.st_size == after.st_size);
    assert(!probe_log_entries(argv[1], true));
    assert(write_log_to_file(argv[2], reader) == 0 && stat(argv[2], &after) == 0 && after.st_size == 0);
    // Verify cleared payloads were also removed from the on-disk slots.
    FILE *disk = fopen(argv[1], "rb");
    assert(disk);
    char *raw = calloc((size_t)before.st_size, 1);
    assert(raw && fread(raw, 1, (size_t)before.st_size, disk) == (size_t)before.st_size);
    fclose(disk);
    for (size_t i = 0; i + 12 <= (size_t)before.st_size; ++i)
        assert(memcmp(raw + i, "before clear", 12) != 0);
    free(raw);

    // Clear then write exactly one record: the old and new numeric cursors match.
    send_byte(resume[1]);
    close(resume[1]);
    close(ready[0]);
    int status;
    assert(waitpid(child, &status, 0) == child && WIFEXITED(status) && WEXITSTATUS(status) == 0);
    rows.count = 0;
    assert(read_log_updates(reader, &cursor, &rows, capture) == 1 && rows.count == 1);
    assert(!strcmp(rows.last, "[NET] after clear"));
    assert(read_log_updates(reader, &cursor, &rows, capture) == 0 && rows.count == 1);
    close_log(clearer);
    close_log(reader);
    reader = open_log(argv[1]);
    cursor.initialized = false;
    rows.count = 0;
    assert(reader && read_log_updates(reader, &cursor, &rows, capture) == 1 && rows.count == 1);
    assert(!strcmp(rows.last, "[NET] after clear"));
    for (int i = 0; i < LOG_CAPACITY + 1; ++i)
        write_msg_to_log(reader, "APP", "wrap");
    rows.count = 0;
    assert(read_log_updates(reader, &cursor, &rows, capture) == 1 && rows.count == LOG_CAPACITY);
    assert(clear_log(reader) == 0);
    rows.count = 0;
    assert(read_log_updates(reader, &cursor, &rows, capture) == 1 && rows.count == 0);
    close_log(reader);
    puts("Confirmed in-place durable log clear, independent mapped writer, reader reset, export and ring wrap.");
}
