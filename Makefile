.PHONY: app test run self-test rehearse demo-screenshot clean

APP := build/Mayhem.app
BIN := $(APP)/Contents/MacOS/Mayhem

app:
	Scripts/make_app.sh

test:
	$(WRAP) swift test

run: app
	open $(APP)

# The readiness checks as text. Exit 0 only when nothing failed.
self-test: app
	$(BIN) --self-test

# Drives the built app through a scripted match with a fake Live Client and a drawn game window.
rehearse: app
	$(BIN) --rehearse --report build/rehearsal.json

demo-screenshot: app
	$(BIN) --demo-screenshot docs/demo.png

clean:
	rm -rf .build build
