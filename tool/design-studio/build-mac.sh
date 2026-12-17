#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."

# Use the same Telegram app registration as the Mac release when available.
telegram="$HOME/.config/ghostmessaging/telegram.env"
if [ -f "$telegram" ]; then
  set -- "--dart-define-from-file=$telegram" "$@"
fi

# Keep local review builds separate from the release packaging directory.
flutter build macos --release --dart-define=GHOST_DESK_UPDATES=off "$@"
mkdir -p build/design
folder=$(mktemp -d "$PWD/build/design/mac-XXXXXX")
ditto build/macos/Build/Products/Release/Uplink.app "$folder/Uplink Design.app"
printf 'Local design build (updates disabled)\n%s\n' "$folder/Uplink Design.app"
