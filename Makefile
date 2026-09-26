# Relay developer commands. Run `make` for the list.
.DEFAULT_GOAL := help
.PHONY: help build test app install run deploy read render render-check check clean

help:
	@echo "make test     run the unit tests"
	@echo "make build    compile everything (debug)"
	@echo "make app      build and sign build/Relay.app"
	@echo "make install  build and install to /Applications"
	@echo "make run      open the installed app"
	@echo "make deploy   test, install and relaunch (the usual loop)"
	@echo "make read     relay-read the saved dashboard screenshots with OCR (SHOTS=dir)"
	@echo "make render   draw every screen offscreen to build/renders (no window, app not launched)"
	@echo "make check    unit tests and render-check"
	@echo "make clean    remove build output"

build:
	swift build

# Swift Testing's macro plugin occasionally fails to load with the Command Line
# Tools; a retry succeeds, so allow up to three attempts.
test:
	@for i in 1 2 3; do \
		out=$$(swift test 2>&1); status=$$?; \
		if echo "$$out" | grep -q "plugin for module 'TestingMacros' not found"; then \
			echo "Swift Testing plugin failed to load, retrying ($$i)"; continue; fi; \
		echo "$$out" | grep -E "✘|error:|Test run" ; exit $$status; \
	done; exit 1

app:
	./scripts/build-app.sh

install:
	./scripts/install.sh

run:
	@open -a /Applications/Relay.app || (sleep 2 && open -a /Applications/Relay.app)

deploy: test install run

SHOTS ?= shots
read:
	swift run relay-read --ocr $(wildcard $(SHOTS)/*.png)

render:
	swift run relay-render --out build/renders

# Fails on a missing or blank render.
render-check:
	swift run relay-render --out build/renders --check

check: test render-check

clean:
	rm -rf .build build
