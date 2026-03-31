APP_NAME = VoiceInput
BUILD_DIR = .build/release
APP_BUNDLE = $(BUILD_DIR)/$(APP_NAME).app
INSTALL_DIR = ~/Applications

# Mac mini SSH config
REMOTE_HOST = wanmao@frp-dry.com
REMOTE_PORT = 47679
REMOTE_SSH = ssh -p $(REMOTE_PORT) -o ConnectTimeout=10 $(REMOTE_HOST)
REMOTE_DIR = ~/Projects/VoiceInput
REMOTE_APP = ~/Applications/$(APP_NAME).app

.PHONY: build run install clean deploy

build:
	swift build -c release
	mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	mkdir -p "$(APP_BUNDLE)/Contents/Resources"
	cp "$(BUILD_DIR)/$(APP_NAME)" "$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"
	cp Info.plist "$(APP_BUNDLE)/Contents/Info.plist"
	codesign --force --sign - --entitlements VoiceInput.entitlements "$(APP_BUNDLE)"
	@echo "✓ Built $(APP_BUNDLE)"

run: build
	"$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"

install: build
	mkdir -p "$(INSTALL_DIR)"
	cp -R "$(APP_BUNDLE)" "$(INSTALL_DIR)/"
	@echo "✓ Installed to $(INSTALL_DIR)/$(APP_NAME).app"

clean:
	swift package clean
	rm -rf "$(APP_BUNDLE)"
	@echo "✓ Cleaned"

# One-command deploy to Mac mini: sync → build → install → restart
deploy:
	@echo "→ Syncing source to Mac mini..."
	rsync -avz --exclude='.build' --exclude='.swiftpm' --exclude='Server/venv' \
		-e "ssh -p $(REMOTE_PORT)" \
		./ $(REMOTE_HOST):$(REMOTE_DIR)/ --quiet
	@echo "→ Building on Mac mini..."
	$(REMOTE_SSH) "cd $(REMOTE_DIR) && swift build -c release 2>&1 | tail -2"
	@echo "→ Installing and restarting..."
	$(REMOTE_SSH) "\
		pkill -f $(APP_NAME) 2>/dev/null; sleep 1; \
		mkdir -p ~/Applications; \
		rm -rf $(REMOTE_APP); \
		cp -R $(REMOTE_DIR)/.build/release/$(APP_NAME).app $(REMOTE_APP); \
		codesign --force --sign - --entitlements $(REMOTE_DIR)/VoiceInput.entitlements $(REMOTE_APP); \
		open $(REMOTE_APP); \
		sleep 2; \
		cat /tmp/voiceinput_debug.log 2>/dev/null | tail -5"
	@echo "✓ Deployed to Mac mini"
