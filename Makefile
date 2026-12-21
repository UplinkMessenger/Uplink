.PHONY: bootstrap website run analyze test web

bootstrap:
	cd apps/uplink && flutter pub get --enforce-lockfile

website:
	git submodule update --init -- apps/website

run:
	cd apps/uplink && flutter run $(ARGS)

analyze:
	cd apps/uplink && flutter analyze --no-pub lib test integration_test

test:
	@test -f apps/website/public/stats.js || $(MAKE) website
	cd apps/uplink && flutter test --no-pub $(ARGS)

web:
	node tool/build/build-web.mjs $(ARGS)
