// Tests who native/bridges/messenger/directory.go offers from Messenger's search: each person once, and no group,
// blocked person or the account itself.

package main

import (
	"go.mau.fi/mautrix-meta/pkg/messagix/table"
	"testing"
)

func TestLookupOnlyDirectPeople(t *testing.T) {
	person := &table.LSInsertSearchResult{ThreadType: table.ONE_TO_ONE, OtherUserId: 2, DisplayName: "Nia"}
	got := userMatches(1, []*table.LSInsertSearchResult{nil, person, person, {OtherUserId: 1, ThreadType: table.ONE_TO_ONE}, {OtherUserId: 3, ThreadType: table.GROUP_THREAD}, {OtherUserId: 4, BlockedByViewerStatus: 1, ThreadType: table.ONE_TO_ONE}})
	if len(got) != 1 || got[0]["id"] != "2" || got[0]["name"] != "Nia" {
		t.Fatalf("%v", got)
	}
}
