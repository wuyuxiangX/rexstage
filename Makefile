APP := build/RexStage.app
PREFIX ?= $(HOME)/.local
APPDIR ?= $(HOME)/Applications
ARCH := $(shell uname -m)
SOURCES := $(wildcard Sources/*.swift)
VENDOR_FILES := $(wildcard Resources/vendor/* Resources/vendor/fonts/*)

.PHONY: build install release-archive uninstall clean
build: $(APP)

$(APP): $(SOURCES) Info.plist bin/rexstage-pane bin/rexstage uninstall.sh AGENTS.md THIRD_PARTY_NOTICES.md lua/init.lua Resources/AppIcon.icns Resources/icon.png $(VENDOR_FILES)
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	swiftc -O -swift-version 5 -target $(ARCH)-apple-macos14 $(SOURCES) -o "$(APP)/Contents/MacOS/RexStage"
	cp Info.plist "$(APP)/Contents/Info.plist"
	cp bin/rexstage-pane bin/rexstage uninstall.sh AGENTS.md THIRD_PARTY_NOTICES.md lua/init.lua "$(APP)/Contents/Resources/"
	if [ -d Resources/vendor ]; then rm -rf "$(APP)/Contents/Resources/vendor" && cp -R Resources/vendor "$(APP)/Contents/Resources/vendor"; fi
	cp Resources/AppIcon.icns "$(APP)/Contents/Resources/AppIcon.icns"
	cp Resources/icon.png "$(APP)/Contents/Resources/icon.png"
	chmod +x "$(APP)/Contents/Resources/rexstage" "$(APP)/Contents/Resources/rexstage-pane" "$(APP)/Contents/Resources/uninstall.sh"
	codesign --force --sign - "$(APP)"
	touch "$(APP)"

install: build
	mkdir -p "$(APPDIR)" "$(PREFIX)/bin"
	rm -rf "$(APPDIR)/.RexStage.app.staging" "$(APPDIR)/.RexStage.app.old"
	cp -R "$(APP)" "$(APPDIR)/.RexStage.app.staging"
	@pkill -x RexStage 2>/dev/null || true
	@pkill -x RexWeb 2>/dev/null || true
	@for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x RexStage >/dev/null 2>&1 || break; sleep 0.05; done
	if [ -d "$(APPDIR)/RexWeb.app" ]; then \
	  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$(APPDIR)/RexWeb.app" 2>/dev/null || true; \
	  rm -rf "$(APPDIR)/RexWeb.app"; \
	fi
	if [ -d "$(APPDIR)/RexStage.app" ]; then mv "$(APPDIR)/RexStage.app" "$(APPDIR)/.RexStage.app.old"; fi
	mv "$(APPDIR)/.RexStage.app.staging" "$(APPDIR)/RexStage.app"
	rm -rf "$(APPDIR)/.RexStage.app.old"
	ln -sf "$(APPDIR)/RexStage.app/Contents/Resources/rexstage" "$(PREFIX)/bin/rexstage"
	ln -sf "$(PREFIX)/bin/rexstage" "$(PREFIX)/bin/rexweb"
	@echo "installed $(APPDIR)/RexStage.app, $(PREFIX)/bin/rexstage (and rexweb compat alias)"

uninstall:
	@pkill -x RexStage 2>/dev/null || true
	@pkill -x RexWeb 2>/dev/null || true
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$(APPDIR)/RexStage.app" 2>/dev/null || true
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$(APPDIR)/RexWeb.app" 2>/dev/null || true
	rm -rf "$(APPDIR)/RexStage.app" "$(APPDIR)/RexWeb.app" "$(PREFIX)/bin/rexstage"
	@if [ -L "$(PREFIX)/bin/rexweb" ]; then \
	  case "$$(readlink "$(PREFIX)/bin/rexweb" 2>/dev/null || true)" in \
	    *rexstage*|*RexStage*|*RexWeb*) rm -f "$(PREFIX)/bin/rexweb" ;; \
	  esac; \
	fi

release-archive: build
	COPYFILE_DISABLE=1 tar -czf "build/RexStage-macos-$(ARCH).tar.gz" -C build RexStage.app
	@echo "built build/RexStage-macos-$(ARCH).tar.gz"

clean:
	rm -rf build
