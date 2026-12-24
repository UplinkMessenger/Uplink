.PHONY: bootstrap website examples run analyze test web

bootstrap:
	cd apps/uplink && flutter pub get --enforce-lockfile

examples:
	git submodule update --init -- docs/plugins

website: examples
	git submodule update --init -- apps/website

run:
	cd apps/uplink && flutter run $(ARGS)

analyze:
	cd apps/uplink && flutter analyze --no-pub lib test integration_test

test:
	@test -d docs/plugins/examples || $(MAKE) examples
	@test -f apps/website/public/stats.js || git submodule update --init -- apps/website
	cd apps/uplink && flutter test --no-pub $(ARGS)

web:
	node tool/build/build-web.mjs $(ARGS)

.PHONY: doctor check dev run-low-memory
export AREA

doctor:
	@bash tool/dev/doctor.sh

check:
	@bash tool/dev/check.sh

dev:
	@node tool/dev/desktop.mjs

run-low-memory:
	cd apps/uplink && MALLOC_ARENA_MAX=2 MALLOC_TRIM_THRESHOLD_=131072 flutter run --no-pub -d linux --release --dart-define=UPLINK_LOW_MEMORY=true $(ARGS)
