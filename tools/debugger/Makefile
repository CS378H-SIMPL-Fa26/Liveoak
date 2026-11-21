CC ?= cc
CFLAGS ?= -O2 -g

.PHONY: all test clean
all: lo-debug

lo-debug: lo_debug.c debug_info.c debug_info.h
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror lo_debug.c debug_info.c -o $@ -ldw -lelf -lcapstone

test: lo-debug
	python3 ../../test/debugger/test_stepi.py ./lo-debug
	python3 ../../test/debugger/test_commands.py ./lo-debug

clean:
	rm -f lo-debug
