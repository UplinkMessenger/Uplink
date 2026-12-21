package main

import (
	"go.mau.fi/mautrix-signal/pkg/signalmeow/protobuf/signalpb"
)

// Only explicitly durable text can be suggested later. Older helpers
// omit this field, so clients must treat a missing value as unknown.
func durableText(dm *signalpb.DataMessage) bool {
	return dm.GetBody() != "" && dm.GetExpireTimer() == 0 && !dm.GetIsViewOnce() && len(dm.GetAttachments()) == 0 && dm.GetSticker() == nil
}
