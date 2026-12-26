# Short names for everyday work: make bootstrap, run, test, analyze, doctor, and check AREA=chat for one area's tests.
# make test first fetches the plugin examples, because some tests read them. make website clones the website's own
# repository beside the app, which its docs builder and the tests in test/site need.
.PHONY: bootstrap parts website examples run analyze test web

bootstrap: parts
	flutter pub get --enforce-lockfile

# The parts kept in repositories of their own, at the commits this one pins (docs/development/repos.md).
parts:
	git submodule update --init -- native packages services

examples:
	git submodule update --init -- docs/plugins

website: examples
	@bash tool/dev/website.sh

run:
	flutter run $(ARGS)

analyze:
	flutter analyze --no-pub lib test integration_test

test:
	@test -d docs/plugins/examples || $(MAKE) examples
	flutter test --no-pub $(ARGS)

web:
	node tool/build/build-web.mjs $(ARGS)

# The Rust core (native/core): its Dart side written again (dart/lib/src/core.g.dart), and its own tests.
.PHONY: core
core:
	cd native/core && cargo run --quiet --bin bindings && cargo test --quiet

.PHONY: doctor check dev run-low-memory
export AREA

doctor:
	@bash tool/dev/doctor.sh

check:
	@bash tool/dev/check.sh

dev:
	@node tool/dev/desktop.mjs

run-low-memory:
	MALLOC_ARENA_MAX=2 MALLOC_TRIM_THRESHOLD_=131072 flutter run --no-pub -d linux --release --dart-define=UPLINK_LOW_MEMORY=true $(ARGS)
