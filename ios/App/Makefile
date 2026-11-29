# The iOS app, built on mac-host. Run from ios/App on the laptop.
#   make build                        copy the sources to the Mac and build for the simulator
#   make sim                          install on the simulator
#   make seed                         copy the Mac's content test dir into the app
#   make run ARGS="-BarName tester"      launch in the simulator
#   make profile [CREATE_APP_ID=1]    check the App ID and make the development profile
#   make device DEVICE=<udid|name>    build for iPhone, sign and install on that phone
#   make ipa                          build for iPhone and sign; no install
#   make publish                      make ipa, then publish it for install
#   make perf DEVICE=<udid> NAME=<run> performance run on a phone, prints GO or NO-GO
# Signing needs the Apple team's id in signing.env here (gitignored), one line:
#   BAR_TEAM_ID=<team id>
MAC ?= mac-host
ENGINE ?= gfx
REMOTE = build/bar/ios/app-src
IPA_DIR = build/bar/ios/ipa
ROOT = ../..
-include signing.env
SIGN_ENV = BAR_TEAM_ID=$(BAR_TEAM_ID) $(if $(CREATE_APP_ID),CREATE_APP_ID=1) $(if $(DEVICES),DEVICES="$(DEVICES)")

.PHONY: push build sim seed run team profile device ipa publish perf
push:
	@# The commit the build comes from; an export without .git keeps the one written into it.
	@c=$$(git -C $(ROOT) describe --always --dirty 2>/dev/null) && echo "$$c" > .source-commit || [ -s .source-commit ] || echo unknown > .source-commit
	ssh $(MAC) 'mkdir -p $(REMOTE)/ios $(REMOTE)/config'
	rsync -a --delete --exclude Bar.xcodeproj --exclude Config/Engine.generated.xcconfig --exclude signing.env ./ $(MAC):$(REMOTE)/ios/App/
	rsync -a --delete --exclude .build $(ROOT)/ios/BarContent/ $(MAC):$(REMOTE)/ios/BarContent/
	rsync -a --delete $(ROOT)/config/phone/ $(MAC):$(REMOTE)/config/phone/

build: push
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/build.sh sim'

sim:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh install'

seed:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh seed'

run:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh launch $(ARGS)'

# Refuse before copying anything when the team is not set.
team:
	@[ -n "$(BAR_TEAM_ID)" ] || { echo "set BAR_TEAM_ID=<Apple team id> in ios/App/signing.env"; exit 1; }

profile: team push
	@ssh $(MAC) '$(SIGN_ENV) $(REMOTE)/ios/App/scripts/profile.sh'

# One command: copy, build for iPhone, sign, install.
device: team push
	@[ -n "$(DEVICE)" ] || { echo "usage: make device DEVICE=<udid or name> (xcrun devicectl list devices on the Mac)"; exit 1; }
	@ssh $(MAC) '$(SIGN_ENV) ENGINE=$(ENGINE) DEVICE="$(DEVICE)" $(REMOTE)/ios/App/scripts/device.sh'

# Build for iPhone and sign, without touching a phone. Writes Bar-Release.ipa.
ipa: team push
	@ssh $(MAC) '$(SIGN_ENV) ENGINE=$(ENGINE) $(REMOTE)/ios/App/scripts/build.sh dev && $(SIGN_ENV) $(REMOTE)/ios/App/scripts/sign.sh'

# Builds and signs first, so what is published is what is in the tree.
# The repo's publish.conf goes next to the IPA, with its icon when there is one.
publish: ipa
	ssh $(MAC) 'mkdir -p $(IPA_DIR)'
	rsync -a $(ROOT)/publish.conf $(MAC):$(IPA_DIR)/publish.conf
	@icon=$$(sed -nE 's/^icon: *//p' $(ROOT)/publish.conf); \
	if [ -n "$$icon" ] && [ -f "$(ROOT)/$$icon" ]; then \
	  ssh $(MAC) "mkdir -p $(IPA_DIR)/$$(dirname "$$icon")" && rsync -a "$(ROOT)/$$icon" "$(MAC):$(IPA_DIR)/$$icon"; \
	else echo "no install icon at $$icon yet; publishing without one"; fi
	@ssh $(MAC) '$(SIGN_ENV) $(REMOTE)/ios/App/scripts/publish.sh'

# Performance run (docs/ios-app.md, Performance runs): the bench widget, the reference
# demo and the two scripts go to ~/build/bar/ios/perf on the Mac; nothing in app-src
# changes. DEVICE=<udid> for a phone, or SIM=<simulator name>. MODE=live joins a BARb
# game on game-host instead of replaying the demo.
PERF = build/bar/ios/perf
perf:
	@[ -n "$(NAME)" ] && [ -n "$(DEVICE)$(SIM)" ] || { echo "usage: make perf DEVICE=<udid> NAME=<run> [MODE=live] [HUD=1]"; exit 1; }
	ssh $(MAC) 'mkdir -p $(PERF)/assets $(PERF)/bin'
	rsync -a $(ROOT)/widgets/perf_bench.lua $(ROOT)/fixtures/demos/$(or $(DEMO),redcomet-mobile-barb-mobile012.sdfz) $(MAC):$(PERF)/assets/
	rsync -a scripts/perf-run.sh scripts/perf-report.py $(MAC):$(PERF)/bin/
	@ssh $(MAC) '$(if $(DEVICE),DEVICE=$(DEVICE)) $(if $(SIM),SIM=$(SIM)) $(if $(MODE),MODE=$(MODE)) $(if $(HUD),HUD=$(HUD)) $(if $(FIGHT),FIGHT=$(FIGHT)) $(if $(OVERVIEW),OVERVIEW=$(OVERVIEW)) $(if $(BASE),BASE=$(BASE)) $(if $(DEMO),DEMO=$(DEMO)) $(if $(SEGS),SEGS="$(SEGS)") $(if $(MVKPERF),MVKPERF=$(MVKPERF)) \
	  $(if $(SIM),$(BAR_WRAP) sim-game --) \
	  $(PERF)/bin/perf-run.sh $(NAME)'
