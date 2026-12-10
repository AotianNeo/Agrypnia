CC         := clang
VERSION    := 1.1.0
ARCHFLAGS  ?= -arch arm64 -arch x86_64
CFLAGS     := -O2 -std=c11 $(ARCHFLAGS) -Wall -Wextra -Werror -Wpedantic
OBJCFLAGS  := -O2 -fobjc-arc $(ARCHFLAGS) -Wall -Wextra -Werror
FRAMEWORKS := -framework Cocoa -framework Carbon -framework CoreGraphics -framework QuartzCore -framework CoreFoundation -framework IOKit

APP_DIR    := build/Agrypnia.app
BIN_PATH   := $(APP_DIR)/Contents/MacOS/Agrypnia
RES_DIR    := $(APP_DIR)/Contents/Resources
ICNS_PATH  := $(RES_DIR)/Agrypnia.icns
CORE_OBJ   := build/agrypnia_core.o
VDISP_OBJ  := build/agrypnia_vdisp.o
APP_OBJ    := build/agrypnia_app.o
ICON_TOOL  := build/gen_icon
DIST_ZIP   := dist/Agrypnia-$(VERSION).zip

.PHONY: all app release check status preview install-app install-daemon uninstall clean

all: app

app: $(BIN_PATH) $(ICNS_PATH) $(APP_DIR)/Contents/Info.plist
	codesign --force --deep --sign - --entitlements entitlements.plist $(APP_DIR)

build:
	@mkdir -p build

$(CORE_OBJ): src/agrypnia_core.c src/agrypnia_core.h | build
	$(CC) $(CFLAGS) -c -o $@ src/agrypnia_core.c

$(VDISP_OBJ): src/agrypnia_vdisp.m src/agrypnia_vdisp.h src/agrypnia_core.h | build
	$(CC) $(OBJCFLAGS) -c -o $@ src/agrypnia_vdisp.m

$(APP_OBJ): src/agrypnia_app.m src/agrypnia_core.h src/agrypnia_vdisp.h | build
	$(CC) $(OBJCFLAGS) -c -o $@ src/agrypnia_app.m

$(BIN_PATH): $(CORE_OBJ) $(VDISP_OBJ) $(APP_OBJ)
	@mkdir -p $(APP_DIR)/Contents/MacOS
	$(CC) -O2 $(ARCHFLAGS) $(FRAMEWORKS) -o $@ $(CORE_OBJ) $(VDISP_OBJ) $(APP_OBJ)

$(APP_DIR)/Contents/Info.plist: Info.plist
	@mkdir -p $(APP_DIR)/Contents
	cp Info.plist $@

$(ICON_TOOL): tools/gen_icon.m | build
	$(CC) -O2 -fobjc-arc -Wall -Wextra -Werror -framework Cocoa -o $@ tools/gen_icon.m

$(ICNS_PATH): $(ICON_TOOL)
	@mkdir -p $(RES_DIR)
	$(ICON_TOOL) build/Agrypnia.iconset
	iconutil -c icns -o $@ build/Agrypnia.iconset

release: app
	@mkdir -p dist
	rm -f $(DIST_ZIP)
	ditto -c -k --sequesterRsrc --keepParent $(APP_DIR) $(DIST_ZIP)
	shasum -a 256 $(DIST_ZIP)

check: app
	$(BIN_PATH) --check

status: app
	$(BIN_PATH) --status

preview: app
	@mkdir -p assets
	$(BIN_PATH) --preview-appearance light --render-preview assets/preview-light.png
	$(BIN_PATH) --preview-appearance dark --render-preview assets/preview-dark.png

install-app: app
	./install.sh --app

install-daemon: app
	./install.sh --daemon

uninstall:
	./uninstall.sh

clean:
	rm -rf build dist
