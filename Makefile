EMACS ?= emacs
ELPA ?= $(HOME)/.config/emacs/elpa
NERD_ICONS ?= $(lastword $(sort $(wildcard $(ELPA)/nerd-icons-2*)))
BATCH = $(EMACS) -Q --batch -L . -L "$(NERD_ICONS)"

.PHONY: all compile test clean

all: compile test

compile: ## Byte-compile, treating warnings as errors
	$(BATCH) --eval "(setq byte-compile-error-on-warn t)" -f batch-byte-compile spiceline.el

test: ## Run the tests
	$(BATCH) -l test/spiceline-test.el -f ert-run-tests-batch-and-exit

clean:
	rm -f *.elc
