# Default target compiles the entry point; bin/pdl runs it.
RACO ?= raco

.PHONY: all test demo clean
all:
	$(RACO) make src/main.rkt

test: all
	$(RACO) make tests/*.rkt
	$(RACO) test tests

demo: all
	./bin/pdl repl < examples/session1.in

clean:
	find . -name compiled -type d -prune -exec rm -rf {} +
