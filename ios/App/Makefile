# The iOS app, built on mac-host. Run from ios/App on the laptop.
#   make build [CONFIG=Dev|Release]   copy the sources to the Mac and build for the simulator
#   make sim                          install on the simulator
#   make seed                         copy the Mac's content test dir into the app
#   make run ARGS="-BarName tester"      launch in the simulator
MAC ?= mac-host
CONFIG ?= Dev
REMOTE = build/bar/ios/app-src
ROOT = ../..

.PHONY: push build sim seed run
push:
	ssh $(MAC) 'mkdir -p $(REMOTE)/ios $(REMOTE)/config'
	rsync -a --delete --exclude Bar.xcodeproj --exclude Config/Engine.generated.xcconfig ./ $(MAC):$(REMOTE)/ios/App/
	rsync -a --delete --exclude .build $(ROOT)/ios/BarContent/ $(MAC):$(REMOTE)/ios/BarContent/
	rsync -a --delete $(ROOT)/config/phone/ $(MAC):$(REMOTE)/config/phone/

build: push
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/build.sh $(CONFIG) sim'

sim:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh install $(CONFIG)'

seed:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh seed'

run:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh launch $(ARGS)'
