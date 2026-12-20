export DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer

APP := build/Outlook2iCloudCal.app

.PHONY: test app dmg install cert release-patch release-minor release-major

test:
	swift test $(if $(FILTER),--filter '$(FILTER)')

app:
	scripts/build_app.sh

dmg: app
	scripts/build_dmg.sh

install: app
	mkdir -p $(HOME)/Applications
	ditto $(APP) $(HOME)/Applications/Outlook2iCloudCal.app
	open $(HOME)/Applications/Outlook2iCloudCal.app

cert:
	scripts/create_signing_identity.sh

release-patch:
	scripts/bump_version.sh patch --push

release-minor:
	scripts/bump_version.sh minor --push

release-major:
	scripts/bump_version.sh major --push
