# Short names for everyday work: make bootstrap, run, test, analyze, doctor, and check AREA=chat for one area's tests.
# make test first fetches the docs/plugins and website submodules, because some tests read them.
.PHONY: bootstrap parts website examples run analyze test web

bootstrap: parts
	flutter pub get --enforce-lockfile

# The parts kept in repositories of their own, at the commits this one pins (docs/REPOS.md).
parts:
	git submodule update --init -- native packages services

examples:
	git submodule update --init -- docs/plugins

website: examples
	git submodule update --init -- website

run:
	flutter run $(ARGS)

analyze:
	flutter analyze --no-pub lib test integration_test

test:
	@test -d docs/plugins/examples || $(MAKE) examples
	@test -f website/public/stats.js || git submodule update --init -- website
	flutter test --no-pub $(ARGS)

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
	MALLOC_ARENA_MAX=2 MALLOC_TRIM_THRESHOLD_=131072 flutter run --no-pub -d linux --release --dart-define=UPLINK_LOW_MEMORY=true $(ARGS)
