# Default target compiles the entry point; bin/pdl runs it.
RACO ?= raco

.PHONY: all test demo accepted repl verify-python catalog supplement clean
all:
	$(RACO) make src/main.rkt

test: all
	$(RACO) make tests/*.rkt
	$(RACO) test tests

# The strongest verified player session (about 15 seconds).
demo: all
	./bin/pdl run examples/demo.pdl

# The five accepted examples as ordinary player programs.
accepted: all
	./bin/pdl run examples/accepted.pdl

repl: all
	./bin/pdl repl

# Optional: independent Python derivation of the exact opening results.
verify-python:
	python3 tests/independent/real.py

# Regenerate the Standard catalog from the pinned public dataset (needs network once;
# normal builds and queries are offline and read the committed data/catalog file).
catalog:
	python3 tools/build_catalog.py

# Re-fetch the supplement (Limitless pages for printings the dataset lacks); needs network.
supplement:
	python3 tools/fetch_supplement.py

clean:
	find . -name compiled -type d -prune -exec rm -rf {} +
