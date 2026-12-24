// Tests native/bridges/slack/recap.go, what a recap reads from Slack: chats that are not archived or with a deleted
// person, and the older messages that new replies belong to, found through search.

package main

import (
	"github.com/slack-go/slack"
	"testing"
)

func TestRecapDirectoryAndOlderParent(t *testing.T) {
	rows := make([]slack.Channel, 24)
	for i := range rows {
		rows[i].IsIM = true
		rows[i].User = "UANN"
		rows[i].ID = "D1"
	}
	rows[0].IsUserDeleted = true
	rows[1].IsArchived = true
	got := recapRows(testView(), rows)
	if len(got) != 22 || got[0].Title != "Ann Lee" || got[0].ID != "T1-D1" {
		t.Fatal(got)
	}
	m := slack.SearchMessage{Timestamp: "1700000002.000000", Permalink: "https://example.test/archives/C1/p1700000002000000?thread_ts=1690000001.000000&cid=C1"}
	m.Channel.ID = "C1"
	roots := recapParents("T1", 1700000001000, []slack.SearchMessage{m})
	if len(roots["T1-C1"]) != 1 || roots["T1-C1"][0] != "1690000001.000000" {
		t.Fatal(roots)
	}
	if len(recapParents("T1", 1700000003000, []slack.SearchMessage{m})) != 0 {
		t.Fatal("included old reply")
	}
}
