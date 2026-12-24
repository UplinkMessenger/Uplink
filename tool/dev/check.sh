#!/usr/bin/env bash
# Runs the tests of one area of the app instead of the whole suite. Use it as make check AREA=chat.
set -euo pipefail
if [[ "${AREA:-}" == plugins && ! -d docs/plugins/examples ]]; then
  make examples
fi
case "${AREA:-}" in
  chat) suites=(chat_pending_reconciliation thread_pending thread_actions) ;;
  settings) suites=(settings settings_modular settings_cache settings_navigation_actions settings_shell_actions) ;;
  inbox) suites=(inbox_{telegram,whatsapp,matrix,signal,account_helper,bluesky,mastodon} perf_audit6_inboxcore) ;;
  files) suites=(files_sha files_stream files_body_sha files_space file_cache_manager disk_cache) ;;
  plugins) suites=(pack_examples market_review_summary market_submit) ;;
  desktop) suites=(desk_store desk_cache desk_link desktop_profile_isolation desktop_launch development_defaults) ;;
  memory) suites=(memory_policy memory_sampler pictures_away_adaptive fx_cache perf_audit6_memory2 standalone standalone_history_memory history_handover) ;;
  *) echo 'Usage: make check AREA=chat|settings|inbox|files|plugins|desktop|memory' >&2; exit 2 ;;
esac
if [[ ! -f .dart_tool/package_config.json ]]; then
  echo 'Run make bootstrap in this worktree first.' >&2
  exit 1
fi
tests=()
for suite in "${suites[@]}"; do
  found=$(find test -name "${suite}_test.dart")
  [[ -n "$found" ]] || { echo "No test named ${suite}_test.dart" >&2; exit 1; }
  while IFS= read -r test; do tests+=("$test"); done <<< "$found"
done
flutter test --no-pub "${tests[@]}"
if [[ "$AREA" == memory ]]; then
  flutter test --no-pub --dart-define=UPLINK_LOW_MEMORY=true test/perf/perf_audit6_memory2_test.dart
fi
