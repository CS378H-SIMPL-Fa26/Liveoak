CC ?= cc
CFLAGS ?= -O2 -g

.PHONY: all test clean
all: lo-debug

lo-debug: lo_debug.c
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror $< -o $@

test: lo-debug
	python3 ../../test/debugger/test_stepi.py ./lo-debug

clean:
	rm -f lo-debug
