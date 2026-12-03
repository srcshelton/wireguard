/* SPDX-License-Identifier: MIT */
#include <assert.h>
#include "../../Sources/Shared/Logging/ringlogger.c"

int main(int argc, char **argv)
{
	assert(argc == 2);
	struct log *log = open_log(argv[1]);
	assert(log);
	atomic_store(&log->file->next_index, 1); /* First reservation, before publication. */
	assert(!probe_log_entries(argv[1], true));
	atomic_store(&log->file->lines[0].time_ns, 1);
	assert(probe_log_entries(argv[1], false));
	atomic_store(&log->file->next_index, 0); /* Wrapped with incomplete newest slots. */
	assert(probe_log_entries(argv[1], true));
	close_log(log);
	return 0;
}
