package main

import (
	"testing"

	"go.mau.fi/mautrix-signal/pkg/signalmeow/protobuf/signalpb"
	"google.golang.org/protobuf/proto"
)

func TestDurableText(t *testing.T) {
	if !durableText(&signalpb.DataMessage{Body: proto.String("meet at eight")}) {
		t.Fatal("ordinary text should be eligible")
	}
	for _, dm := range []*signalpb.DataMessage{
		{Body: proto.String("temporary"), ExpireTimer: proto.Uint32(60)},
		{Body: proto.String("single"), IsViewOnce: proto.Bool(true)},
		{Body: proto.String("caption"), Attachments: []*signalpb.AttachmentPointer{{}}},
	} {
		if durableText(dm) {
			t.Fatal("temporary or media message marked durable")
		}
	}
}
