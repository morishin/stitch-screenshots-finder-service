PREFIX ?= $(HOME)/.local
SERVICES ?= $(HOME)/Library/Services
WORKFLOW = Stitch Screenshots.workflow

.PHONY: build test install uninstall workflow

build:
	swift build -c release

test:
	swift test

# Regenerate the workflow from scripts/service.sh after editing it.
workflow:
	python3 scripts/build_workflow.py

install: build
	mkdir -p "$(PREFIX)/bin"
	cp .build/release/screenshot-stitch "$(PREFIX)/bin/"
	rm -rf "$(SERVICES)/$(WORKFLOW)"
	cp -R "$(WORKFLOW)" "$(SERVICES)/"
	/System/Library/CoreServices/pbs -flush

uninstall:
	rm -f "$(PREFIX)/bin/screenshot-stitch"
	rm -rf "$(SERVICES)/$(WORKFLOW)"
	/System/Library/CoreServices/pbs -flush
