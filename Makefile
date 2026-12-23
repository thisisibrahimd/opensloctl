# Entry point. Namespaced targets live in tasks/Makefile.*; see `make help`.
.DEFAULT_GOAL := default

GO ?= go
WEAVER ?= weaver
GOLANGCI_LINT ?= golangci-lint
BINARY ?= opensloctl
REGISTRY_DIR ?= semconv/registry
FILE ?= examples/api-latency-slo
OUTPUT ?= output/
BASE ?=

-include tasks/Makefile.*

.PHONY: default all deps build install help
.PHONY: lint test tidy generate load validate
.PHONY: semconv-generate semconv-check semconv-stats semconv-json semconv-diff

default: help

### Install the tools declared in mise.toml
deps:
	@mise install

### Run lint, tests, and a build
all: deps go/lint go/test go/build

### Build the CLI binary
build: go/build

### Install the CLI binary into GOBIN
install: go/install

### Show this help screen
help:
	@printf "Available targets:\n\n"
	@awk '/^[a-zA-Z0-9_:%\/-]+/ { \
	  if (match(lastLine, /^##+ /)) { \
	    helpCommand = $$1; \
	    helpMessage = lastLine; \
	    sub(/^##+ /, "", helpMessage); \
	    gsub(":+$$", "", helpCommand); \
	    printf "  \x1b[32;01m%-35s\x1b[0m %s\n", helpCommand, helpMessage; \
	  } \
	} \
	{ lastLine = $$0 }' $(MAKEFILE_LIST) | sort -u
	@printf "\n"

# Legacy aliases. The canonical namespaced targets are in tasks/Makefile.*.
semconv-generate: semconv/generate
semconv-check: semconv/check
semconv-stats: semconv/stats
semconv-json: semconv/json
semconv-diff: semconv/diff
lint: go/lint
test: go/test
tidy: go/tidy
generate: go/generate
load: go/load
validate: go/validate
