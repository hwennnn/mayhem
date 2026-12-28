.PHONY: app test check ci run dogfood self-test rehearse screenshots shots clean

APP := build/Mayhem.app
BIN := $(APP)/Contents/MacOS/Mayhem

app:
	Scripts/make_app.sh

test:
	$(WRAP) swift test

run: app
	open $(APP)

# Opens the app that is already built, with the field trace and the full diagnostics log switched on.
# It does not rebuild: a rebuilt app is a new app to macOS and loses its Screen Recording permission.
dogfood:
	open --env MAYHEM_TRACE=1 --env MAYHEM_FULL_LOG=1 $(APP)

# The readiness checks as text. Exit 0 only when nothing failed.
self-test: app
	$(BIN) --self-test

# Drives the built app through a scripted match with a fake Live Client and a drawn game window.
rehearse: app
	$(BIN) --rehearse --report build/rehearsal.json

# Content and docs checks, the same ones the CI workflow runs first.
check:
	python3 Scripts/check_content.py
	python3 Scripts/check_docs.py

# What CI runs, in the same order.
ci: check
	$(WRAP) swift build --build-tests
	$(WRAP) swift test --skip-build --skip ReaderMatrix

# The README images. They go into a public repository, so they are drawn without any downloaded
# artwork (letter placeholders only), at one pixel per point.
screenshots: app
	mkdir -p docs/assets
	$(BIN) --screenshot picker docs/assets/picker.png --no-art
	$(BIN) --screenshot picker-four docs/assets/picker-four.png --no-art
	$(BIN) --screenshot main-play docs/assets/main-window.png --no-art
	$(BIN) --screenshot champ-select docs/assets/champion-select.png --no-art

# The same views with real icons, for a pull request. Never committed: build/ is not in git.
shots: app
	mkdir -p build/shots
	for view in picker picker-light picker-long picker-partial builds-missing-icons champ-select champ-select-crowded champ-select-unranked main-play main-champions main-setup; do \
		$(BIN) --screenshot $$view build/shots/$$view.png || exit 1; \
	done

clean:
	rm -rf .build build
