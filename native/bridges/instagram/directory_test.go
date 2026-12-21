package main

import (
	"go.mau.fi/mautrix-meta/pkg/instameow/slidetypes"
	"testing"
)

func TestLookupUsesMessagingID(t *testing.T) {
	got := userMatches(1, []*slidetypes.SearchResult{nil, {InteropMessagingUserFBID: 1}, {PK: "999"}, {PK: "44", InteropMessagingUserFBID: 42, Username: "nia", FullName: "Nia Rose"}})
	if len(got) != 1 || got[0]["id"] != "42" || got[0]["handle"] != "nia" {
		t.Fatalf("%v", got)
	}
}
