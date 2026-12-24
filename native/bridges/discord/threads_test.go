// Tests native/bridges/discord/threads.go: starting, reopening and listing Discord's threads, against a stand-in for
// Discord. A private thread never becomes a public one, and a thread is looked at again before it is reopened.

package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/bwmarrin/discordgo"
)

type testThreads struct {
	start, fetch, reopen, cached *discordgo.Channel
	parent, message, name, next  string
	private                      bool
	page                         *discordgo.ThreadsList
	writes                       int
	onFetch                      func()
	fail                         error
}

func (f *testThreads) StartThread(_ context.Context, parent, message, name string, private bool) (*discordgo.Channel, error) {
	f.parent, f.message, f.name, f.private = parent, message, name, private
	f.writes++
	return f.start, f.fail
}
func (f *testThreads) FetchThread(_ context.Context, id string) (*discordgo.Channel, error) {
	if f.fetch == nil || id != f.fetch.ID {
		return nil, errors.New("unknown thread")
	}
	if f.onFetch != nil {
		f.onFetch()
	}
	return f.fetch, nil
}
func (f *testThreads) ReopenThread(_ context.Context, id string) (*discordgo.Channel, error) {
	f.writes++
	if f.fetch == nil || id != f.fetch.ID {
		return nil, errors.New("wrong thread")
	}
	return f.reopen, f.fail
}
func (f *testThreads) CacheThread(ch *discordgo.Channel) error { f.cached = ch; return nil }
func (f *testThreads) ArchivedThreads(_ context.Context, parent string, private bool, before string) (*discordgo.ThreadsList, error) {
	f.parent, f.private, f.next = parent, private, before
	return f.page, f.fail
}

func threadHarness(t *testing.T) (*fake, *testThreads, request) {
	t.Helper()
	h := setup(t)
	ops := &testThreads{}
	h.f.threadClient = ops
	h.f.perms[chanID] |= discordgo.PermissionReadMessageHistory | discordgo.PermissionCreatePublicThreads
	h.signIn()
	return h.f, ops, request{Op: "start_message_thread", Team: serverID, Actor: meID, To: chatID(serverID, chanID), Target: msg1, Name: "  Chapter one  "}
}

func sampleThread(archived, locked bool) *discordgo.Channel {
	return &discordgo.Channel{ID: msg1, Name: "Chapter one", ParentID: chanID, GuildID: serverID, Type: discordgo.ChannelTypeGuildPublicThread,
		ThreadMetadata: &discordgo.ThreadMetadata{Archived: archived, Locked: locked, ArchiveTimestamp: time.Unix(1788000000, 123456000).UTC()}}
}

func TestStartDiscordThread(t *testing.T) {
	f, ops, r := threadHarness(t)
	ops.start = sampleThread(false, false)
	result, err := do(r)
	if err != nil {
		t.Fatal(err)
	}
	row := result.(map[string]any)
	if row["id"] != chatID(serverID, msg1) || row["parent"] != r.To || row["member"] != true || row["thread"] != true ||
		ops.cached != ops.start || ops.parent != chanID || ops.message != msg1 || ops.name != "Chapter one" {
		t.Fatalf("row=%v ops=%+v", row, ops)
	}
	r.Op = "start_thread"
	r.Target = ""
	ops.start.ID = msg2
	if _, err := do(r); err != nil || ops.message != "" || ops.writes != 2 {
		t.Fatalf("standalone: %v, %+v", err, ops)
	}
	delete(f.perms, chanID)
	if _, err := do(r); err == nil || ops.writes != 2 {
		t.Fatal("allowed unknown permissions")
	}
}

func TestPrivateStartCannotFallBackToPublic(t *testing.T) {
	f, ops, r := threadHarness(t)
	r.Op, r.Target = "start_private_thread", ""
	ops.start = sampleThread(false, false)
	if _, err := do(r); err == nil || ops.writes != 0 {
		t.Fatal("allowed private creation with only public permission")
	}
	f.perms[chanID] |= discordgo.PermissionCreatePrivateThreads
	if _, err := do(r); err == nil || ops.cached != nil {
		t.Fatal("accepted public thread")
	}
	ops.start.Type = discordgo.ChannelTypeGuildPrivateThread
	ops.start.Member = &discordgo.ThreadMember{ID: msg1, UserID: meID}
	got, err := do(r)
	if err != nil || !ops.private || got.(map[string]any)["kind"] != "private" {
		t.Fatalf("private thread: %v, %v", got, err)
	}
	r.Target = msg2
	if _, err := do(r); err == nil || ops.writes != 2 {
		t.Fatal("private thread started from message")
	}
}

func TestDiscordThreadTargetNeverFallsBack(t *testing.T) {
	f, ops, r := threadHarness(t)
	for _, change := range []func(*request){
		func(q *request) { q.Target = "" },
		func(q *request) { q.Target = threadID },
		func(q *request) { q.Op = "start_thread" },
		func(q *request) { q.To = dmID },
		func(q *request) { q.To = chatID(serverID, forumID) },
		func(q *request) { q.To = chatID(serverID, threadID) },
		func(q *request) { q.Team = server2ID },
		func(q *request) { q.Actor = annID },
		func(q *request) { q.Name = "  " },
		func(q *request) { q.Name = strings.Repeat("界", 101) },
		func(q *request) { q.Name = "a\nb" },
	} {
		q := r
		change(&q)
		if _, err := do(q); err == nil {
			t.Fatalf("accepted %+v", q)
		}
	}
	f.perms[chanID] = discordgo.PermissionViewChannel | discordgo.PermissionSendMessages
	if _, err := do(r); err == nil {
		t.Fatal("accepted missing create permission")
	}
	f.perms[chanID] = discordgo.PermissionAdministrator
	current().leaveOut([]string{serverID})
	if _, err := do(r); err == nil || ops.writes != 0 {
		t.Fatal("dispatch despite invalid scope")
	}
}

func TestDiscordReopenAbortsAfterAccessLoss(t *testing.T) {
	f, ops, r := threadHarness(t)
	r.Op = "reopen_thread"
	ops.fetch = sampleThread(true, false)
	ops.onFetch = func() { delete(f.perms, chanID) }
	if _, err := do(r); err == nil || ops.writes != 0 || ops.cached != nil {
		t.Fatal("reopen continued after parent access was revoked")
	}
}

func TestDiscordReopenRechecksCurrentThread(t *testing.T) {
	f, ops, r := threadHarness(t)
	r.Op = "reopen_thread"
	ops.fetch = sampleThread(true, true)
	ops.reopen = sampleThread(false, true)
	if _, err := do(r); err == nil || ops.writes != 0 {
		t.Fatal("locked thread reopened by non-moderator")
	}
	f.perms[chanID] |= discordgo.PermissionManageThreads
	if _, err := do(r); err != nil || ops.writes != 1 || !ops.cached.ThreadMetadata.Locked {
		t.Fatalf("reopen: %v", err)
	}
	ops.fetch = sampleThread(false, false)
	if _, err := do(r); err != nil || ops.writes != 1 {
		t.Fatal("already open thread should not be changed")
	}
	ops.fetch = sampleThread(true, false)
	ops.fetch.ParentID = clubID
	if _, err := do(r); err == nil || ops.writes != 1 {
		t.Fatal("reopened in wrong channel")
	}
	ops.fetch = sampleThread(true, false)
	ops.fetch.Type = discordgo.ChannelTypeGuildPrivateThread
	if _, err := do(r); err == nil || ops.writes != 1 {
		t.Fatal("reopened private thread after losing membership")
	}
	f.perms[chanID] = discordgo.PermissionViewChannel | discordgo.PermissionSendMessagesInThreads
	ops.fetch.Member = &discordgo.ThreadMember{UserID: meID, ID: msg1}
	ops.reopen = sampleThread(false, false)
	ops.reopen.Type = discordgo.ChannelTypeGuildPrivateThread
	if _, err := do(r); err != nil || ops.writes != 2 || ops.cached.Member == nil {
		t.Fatalf("joined thread: %v", err)
	}
	ops.reopen = sampleThread(false, false)
	ops.reopen.ID = msg2
	if _, err := do(r); err == nil || ops.cached == ops.reopen {
		t.Fatal("cached incorrect child")
	}
}

func TestDiscordArchivesAreReadOnlyAndScoped(t *testing.T) {
	f, ops, r := threadHarness(t)
	r.Op = "archived_threads"
	archived := sampleThread(true, false)
	other := sampleThread(true, false)
	other.ParentID = clubID
	private := sampleThread(true, false)
	private.Type = discordgo.ChannelTypeGuildPrivateThread
	ops.page = &discordgo.ThreadsList{Threads: []*discordgo.Channel{archived, other, private, sampleThread(false, false)}, HasMore: true}
	got, err := do(r)
	if err != nil {
		t.Fatal(err)
	}
	page := got.(map[string]any)
	items := page["threads"].([]map[string]any)
	if len(items) != 1 || items[0]["can_reopen"] != true || ops.parent != chanID || page["next"] != archived.ThreadMetadata.ArchiveTimestamp.Format(time.RFC3339Nano) {
		t.Fatalf("page: %v", page)
	}
	r.Private = true
	r.Cursor = msg2
	got, err = do(r)
	if err != nil || got.(map[string]any)["next"] != msg1 || !ops.private || ops.next != msg2 {
		t.Fatalf("private archive: %v, %v", got, err)
	}
	f.perms[chanID] = discordgo.PermissionViewChannel
	if _, err := do(r); err == nil || ops.writes != 0 || ops.cached != nil {
		t.Fatal("archive access")
	}
}

// Exercise the actual discordgo JSON encoding without contacting Discord.
type threadTransport func(*http.Request) (*http.Response, error)

func (transport threadTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	return transport(r)
}

func TestDiscordThreadHTTP(t *testing.T) {
	s, err := discordgo.New("")
	if err != nil {
		t.Fatal(err)
	}
	c := &discordClient{s: s}
	ctx := context.Background()
	var method, path, before string
	var payload map[string]any
	seen := 0
	s.Client = &http.Client{Transport: threadTransport(func(r *http.Request) (*http.Response, error) {
		seen++
		if method != r.Method || !strings.HasSuffix(r.URL.Path, "/channels/"+path) ||
			r.URL.Query().Get("before") != before {
			t.Fatalf("unexpected request: %s %s", r.Method, r.URL)
		}
		var body map[string]any
		if r.Body != nil && r.Body != http.NoBody {
			defer r.Body.Close()
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Fatal(err)
			}
		}
		if !reflect.DeepEqual(body, payload) {
			t.Fatalf("got %v, want %v", body, payload)
		}
		return &http.Response{StatusCode: http.StatusOK, Header: make(http.Header), Body: io.NopCloser(strings.NewReader("{}"))}, nil
	})}
	method, path, payload = "POST", "10/messages/20/threads", map[string]any{"name": "Discuss"}
	if _, err := c.StartThread(ctx, "10", "20", "Discuss", false); err != nil {
		t.Fatal(err)
	}
	path = "10/threads"
	payload["type"] = float64(discordgo.ChannelTypeGuildPublicThread)
	if _, err := c.StartThread(ctx, "10", "", "Discuss", false); err != nil {
		t.Fatal(err)
	}
	payload["type"] = float64(discordgo.ChannelTypeGuildPrivateThread)
	if _, err := c.StartThread(ctx, "10", "", "Discuss", true); err != nil {
		t.Fatal(err)
	}
	method, path, payload = "PATCH", "20", map[string]any{"archived": false}
	if _, err := c.ReopenThread(ctx, "20"); err != nil {
		t.Fatal(err)
	}
	method, path, before, payload = "GET", "10/threads/archived/public", "2026-11-02T02:02:00.123456+01:00", nil
	if _, err := c.ArchivedThreads(ctx, "10", false, before); err != nil {
		t.Fatal(err)
	}
	path, before = "10/users/@me/threads/archived/private", "123456789"
	if _, err := c.ArchivedThreads(ctx, "10", true, before); err != nil {
		t.Fatal(err)
	}
	if seen != 6 {
		t.Fatalf("unexpected request count %d", seen)
	}
}
