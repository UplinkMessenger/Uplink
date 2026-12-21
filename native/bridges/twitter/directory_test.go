package main

import (
	"go.mau.fi/mautrix-twitter/pkg/twittermeow/data/types"
	"testing"
)

func TestLookupSkipsBlockedAndSelf(t *testing.T) {
	got := userMatches("1", []types.User{{IDStr: "1"}, {IDStr: "2", Name: "Nia", ScreenName: "nia"}, {IDStr: "3", Blocking: true}, {IDStr: "4", IsBlocked: true}})
	if len(got) != 1 || got[0]["id"] != "2" || got[0]["handle"] != "nia" {
		t.Fatalf("%v", got)
	}
}
