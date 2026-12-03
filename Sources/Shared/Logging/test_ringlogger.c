#include "ringlogger.h"
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>
#include <inttypes.h>
#include <sys/wait.h>

static void forkwrite(void)
{
	char c[512];
	int i, base;
	bool in_fork = !fork();
	struct log *log = open_log("/tmp/test_log");

	base = 10000 * in_fork;
	for (i = 0; i < 1024; ++i) {
		snprintf(c, 512, "bla bla bla %d", base + i);
		write_msg_to_log(log, "HMM", c);
	}


	if (in_fork)
		_exit(0);
	wait(NULL);

	write_log_to_file("/dev/stdout", log);
	close_log(log);
}

static void writetext(const char *text)
{
	struct log *log = open_log("/tmp/test_log");
	write_msg_to_log(log, "TXT", text);
	close_log(log);
}

static void show_line(const char *line, uint64_t time_ns, void *context)
{
	fprintf(context, "%" PRIu64 ": %s\n", time_ns, line);
}

static void follow(void)
{
	uint32_t cursor = -1;
	struct log *log = open_log("/tmp/test_log");

	for (;;) {
		cursor = view_lines_from_cursor(log, cursor, stdout, show_line);
		usleep(1000 * 300);
	}
}

int main(int argc, char *argv[])
{
	if (argc == 2 && !strcmp(argv[1], "fork"))
		forkwrite();
	else if (argc == 3 && !strcmp(argv[1], "write"))
		writetext(argv[2]);
	else if (argc == 2 && !strcmp(argv[1], "follow"))
		follow();
	else
		return 1;
	return 0;
}
