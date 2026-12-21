.PHONY: bootstrap run analyze test web

bootstrap:
	cd apps/uplink && flutter pub get --enforce-lockfile

run:
	cd apps/uplink && flutter run $(ARGS)

analyze:
	cd apps/uplink && flutter analyze --no-pub lib test integration_test

test:
	cd apps/uplink && flutter test --no-pub $(ARGS)

web:
	node tool/build-web.mjs $(ARGS)
