/* SPDX-License-Identifier: MIT
 *
 * Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
 */

#include <string.h>
#include <stdio.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <time.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/mman.h>
#include <sys/file.h>
#include <pthread.h>
#include "ringlogger.h"

enum {
	MAX_LOG_LINE_LENGTH = 512,
	MAX_LINES = LOG_CAPACITY,
	MAGIC = 0xabadbeefU
};

struct log_line {
	atomic_uint_fast64_t time_ns;
	char line[MAX_LOG_LINE_LENGTH];
};

struct log_file {
	atomic_uint_fast32_t next_index;
	struct log_line lines[MAX_LINES];
	uint32_t magic;
	// Uses the original ring's trailing alignment padding on supported Apple ABIs.
	uint32_t generation;
};
_Static_assert(offsetof(struct log_file, generation) + sizeof(uint32_t) ==
	((offsetof(struct log_file, magic) + sizeof(uint32_t) + 7) & ~(size_t)7), "Preserve the mapped log format");

struct log {
	struct log_file *file;
	int fd;
	pthread_mutex_t mutex;
};

static int lock_fd(int fd, int mode)
{
	int ret;
	do {
		ret = flock(fd, mode);
	} while (ret < 0 && errno == EINTR);
	return ret;
}

// flock is per open file description. The mutex also serializes threads using
// the same handle, while independently opened app/provider handles use flock.
static int lock_log(struct log *log, int mode)
{
	int error = pthread_mutex_lock(&log->mutex);
	if (error)
		return -error;
	if (lock_fd(log->fd, mode) == 0)
		return 0;
	error = errno;
	pthread_mutex_unlock(&log->mutex);
	return -error;
}

static void unlock_log(struct log *log)
{
	lock_fd(log->fd, LOCK_UN);
	pthread_mutex_unlock(&log->mutex);
}

static struct log_file *snapshot(struct log *log)
{
	struct log_file *copy = malloc(sizeof(*copy));
	if (!copy)
		return NULL;
	int error = lock_log(log, LOCK_SH);
	if (error) {
		free(copy);
		errno = -error;
		return NULL;
	}
	memcpy(copy, log->file, sizeof(*copy));
	unlock_log(log);
	return copy;
}


void write_msg_to_log(struct log *log, const char *tag, const char *msg)
{
	uint32_t index;
	struct log_line *line;
	struct timespec ts;

	if (lock_log(log, LOCK_EX))
		return;
	clock_gettime(CLOCK_REALTIME, &ts);
	index = atomic_fetch_add(&log->file->next_index, 1);
	line = &log->file->lines[index % MAX_LINES];
	atomic_store(&line->time_ns, 0);
	memset(line->line, 0, sizeof(line->line));
	snprintf(line->line, MAX_LOG_LINE_LENGTH, "[%s] %s", tag, msg);
	atomic_store(&line->time_ns, ts.tv_sec * 1000000000ULL + ts.tv_nsec);
	unlock_log(log);
}

int write_log_to_file(const char *file_name, struct log *input_log)
{
	struct log_file *log;
	uint32_t l, i;
	FILE *file;
	int ret;

	log = snapshot(input_log);
	if (!log)
		return -errno;

	file = fopen(file_name, "w");
	if (!file) {
		free(log);
		return -errno;
	}

	for (l = 0, i = log->next_index; l < MAX_LINES; ++l, ++i) {
		const struct log_line *line = &log->lines[i % MAX_LINES];
		time_t seconds = line->time_ns / 1000000000ULL;
		uint32_t useconds = (line->time_ns % 1000000000ULL) / 1000ULL;
		struct tm tm;

		if (!line->time_ns)
			continue;

		if (!localtime_r(&seconds, &tm))
			goto err;

		if (fprintf(file, "%04d-%02d-%02d %02d:%02d:%02d.%06d: %s\n",
				  tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday,
				  tm.tm_hour, tm.tm_min, tm.tm_sec, useconds,
				  line->line) < 0)
			goto err;


	}
	errno = 0;

err:
	ret = -errno;
	if (fclose(file) && !ret)
		ret = -errno;
	free(log);
	return ret;
}

uint32_t view_lines_from_cursor(struct log *input_log, uint32_t cursor, void *ctx, void(*cb)(const char *, uint64_t, void *))
{
	struct log_file *log;
	uint32_t l, i = cursor;

	log = snapshot(input_log);
	if (!log)
		return cursor;

	if (i == UINT32_MAX)
		i = log->next_index;

	for (l = 0; l < MAX_LINES; ++l, ++i) {
		const struct log_line *line = &log->lines[i % MAX_LINES];

		if (cursor != UINT32_MAX && i % MAX_LINES == log->next_index % MAX_LINES)
			break;

		if (!line->time_ns) {
			if (cursor == UINT32_MAX)
				continue;
			else
				break;
		}
		cb(line->line, line->time_ns, ctx);
		cursor = (i + 1) % MAX_LINES;
	}
	free(log);
	return cursor;
}

int clear_log(struct log *log)
{
	int ret = lock_log(log, LOCK_EX);
	if (ret)
		return ret;
	memset(log->file->lines, 0, sizeof(log->file->lines));
	atomic_store(&log->file->next_index, 0);
	++log->file->generation;
	if (msync(log->file, sizeof(*log->file), MS_SYNC) < 0)
		ret = -errno;
	unlock_log(log);
	return ret;
}

int read_log_updates(struct log *log, struct log_cursor *cursor, void *ctx, void (*cb)(const char *, uint64_t, void *))
{
	int ret = lock_log(log, LOCK_SH);
	if (ret)
		return ret;
	uint32_t next = atomic_load(&log->file->next_index);
	uint32_t generation = log->file->generation;
	uint32_t count = next - cursor->next_index;
	bool reset = !cursor->initialized || generation != cursor->generation || count > MAX_LINES;
	if (reset)
		count = MAX_LINES;
	struct log_line *copy = count ? malloc(sizeof(*copy) * count) : NULL;
	if (count && !copy) {
		unlock_log(log);
		return -ENOMEM;
	}
	for (uint32_t i = 0; i < count; ++i)
		memcpy(&copy[i], &log->file->lines[(next - count + i) % MAX_LINES], sizeof(*copy));
	unlock_log(log);
	for (uint32_t i = 0; i < count; ++i) {
		if (copy[i].time_ns) {
			copy[i].line[sizeof(copy[i].line) - 1] = '\0';
			cb(copy[i].line, copy[i].time_ns, ctx);
		}
	}
	free(copy);
	*cursor = (struct log_cursor){ next, generation, true };
	return reset;
}

struct log *open_log(const char *file_name)
{
	struct log *log = calloc(1, sizeof(*log));
	if (!log)
		return NULL;
	log->fd = open(file_name, O_RDWR | O_CREAT | O_CLOEXEC, S_IRUSR | S_IWUSR);
	if (log->fd < 0)
		goto fail;
	if (lock_fd(log->fd, LOCK_EX) < 0)
		goto fail_fd;
	struct stat st;
	if (fstat(log->fd, &st) || !S_ISREG(st.st_mode))
		goto fail_fd;
	// Size only a new file. Never shrink a log that another process may have mapped.
	if (st.st_size && st.st_size != sizeof(*log->file)) {
		errno = EINVAL;
		goto fail_fd;
	}
	if (!st.st_size && ftruncate(log->fd, sizeof(*log->file)))
		goto fail_fd;
	log->file = mmap(NULL, sizeof(*log->file), PROT_READ | PROT_WRITE, MAP_SHARED, log->fd, 0);
	if (log->file == MAP_FAILED)
		goto fail_fd;
	if (log->file->magic != MAGIC) {
		memset(log->file, 0, sizeof(*log->file));
		log->file->magic = MAGIC;
	}
	if (pthread_mutex_init(&log->mutex, NULL)) {
		munmap(log->file, sizeof(*log->file));
		goto fail_fd;
	}
	lock_fd(log->fd, LOCK_UN);
	return log;

fail_fd:
	close(log->fd);
fail:
	free(log);
	return NULL;
}

// Opening read-only also permits observing a file created or replaced by another process.
// Read timestamps only. pread safely handles a file shortened during a probe.
bool probe_log_entries(const char *file_name, bool scan_wrapped_cursor)
{
	bool found = false;
	struct stat st;
	uint32_t magic;
	uint_fast32_t next;
	int fd = open(file_name, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0)
		return false;
	if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size != sizeof(struct log_file) ||
	    pread(fd, &magic, sizeof(magic), offsetof(struct log_file, magic)) != sizeof(magic) || magic != MAGIC ||
	    pread(fd, &next, sizeof(next), offsetof(struct log_file, next_index)) != sizeof(next))
		goto done;

	// A zero cursor normally means no writes. It can also be a wrapped cursor with
	// incomplete newest slots; the observer periodically rechecks every timestamp.
	uint32_t count = !next && !scan_wrapped_cursor ? 2 : MAX_LINES;
	for (uint32_t offset = 1; offset <= count; ++offset) {
		uint32_t slot = (next - offset) % MAX_LINES;
		off_t pos = offsetof(struct log_file, lines) + slot * sizeof(struct log_line) + offsetof(struct log_line, time_ns);
		uint_fast64_t timestamp;
		if (pread(fd, &timestamp, sizeof(timestamp), pos) != sizeof(timestamp))
			break;
		if (timestamp) {
			found = true;
			break;
		}
	}
done:
	close(fd);
	return found;
}

void close_log(struct log *log)
{
	munmap(log->file, sizeof(*log->file));
	close(log->fd);
	pthread_mutex_destroy(&log->mutex);
	free(log);
}
