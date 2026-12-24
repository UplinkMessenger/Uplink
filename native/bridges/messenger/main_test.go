// Tests the Messenger helper with rows made by hand and stand-ins for Meta's pages, nothing online: requests, the kept
// session, the shapes given to the app, encrypted chats, signing in and being refused, and asking for messages Meta
// does not send by itself (native/bridges/messenger/moved.go).

package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"go.mau.fi/whatsmeow/proto/waCommon"
	"go.mau.fi/whatsmeow/proto/waConsumerApplication"
	waTypes "go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/proto"

	"go.mau.fi/mautrix-meta/pkg/messagix"
	"go.mau.fi/mautrix-meta/pkg/messagix/dgw"
	"go.mau.fi/mautrix-meta/pkg/messagix/httpclient"
	"go.mau.fi/mautrix-meta/pkg/messagix/methods"
	"go.mau.fi/mautrix-meta/pkg/messagix/table"
	"go.mau.fi/mautrix-meta/pkg/messagix/types"
)

const (
	me    = int64(100000000000001)
	ada   = int64(100000000000002)
	grace = int64(100000000000003)
	group = int64(7000000000000001)
)

// noNetwork refuses every request. The chats made here have pictures at addresses on Meta's file servers, which taking
// them in would fetch.
type noNetwork struct{}

func (noNetwork) RoundTrip(*http.Request) (*http.Response, error) {
	return nil, errors.New("nothing is fetched in a test")
}

// Nothing in the tests reaches Meta.
func TestMain(m *testing.M) {
	fileClient.Transport = noNetwork{}
	os.Exit(m.Run())
}

func TestParseRequest(t *testing.T) {
	r, err := parseRequest([]byte(`{"id":2,"op":"sign_in","cookies":{"c_user":"1","xs":"a","datr":"b"}}`))
	if err != nil || r.ID != 2 || r.Op != "sign_in" || r.Cookies["xs"] != "a" || len(r.Cookies) != 3 {
		t.Fatalf("sign_in: %+v %v", r, err)
	}
	r, err = parseRequest([]byte(`{"id":2,"op":"sign_in","cookies":{"c_user":"1"},"site":"facebook","agent":"Mozilla/5.0"}`))
	if err != nil || r.Site != "facebook" || r.Agent != "Mozilla/5.0" {
		t.Fatalf("sign_in from a page: %+v %v", r, err)
	}
	r, err = parseRequest([]byte(`{"id":6,"op":"send","to":"100000000000002","text":"hi","quote":{"id":"mid.$abc"}}`))
	if err != nil || r.To != "100000000000002" || r.Text != "hi" || r.Quote == nil || r.Quote.ID != "mid.$abc" {
		t.Fatalf("send: %+v %v", r, err)
	}
	// The newest message read is "upto": "id" is always the request's own number.
	r, err = parseRequest([]byte(`{"id":8,"op":"read","to":"100000000000002","upto":"mid.$abc"}`))
	if err != nil || r.ID != 8 || r.To != "100000000000002" || r.Upto != "mid.$abc" {
		t.Fatalf("read: %+v %v", r, err)
	}
	r, err = parseRequest([]byte(`{"id":9,"op":"react","to":"1","target":"mid.$abc","emoji":"👍","remove":true}`))
	if err != nil || r.Target != "mid.$abc" || r.Emoji != "👍" || !r.Remove {
		t.Fatalf("react: %+v %v", r, err)
	}
	r, err = parseRequest([]byte(`{"id":11,"op":"download","pointer":{"url":"https://scontent.xx.fbcdn.net/a.jpg"},"path":"/tmp/a"}`))
	if err != nil || r.Path != "/tmp/a" || !strings.Contains(string(r.Pointer), "fbcdn") {
		t.Fatalf("download: %+v %v", r, err)
	}
	r, err = parseRequest([]byte(`{"id":5,"op":"history","chat":"1","before":"mid.$abc"}`))
	if err != nil || r.Chat != "1" || r.Before != "mid.$abc" {
		t.Fatalf("history: %+v %v", r, err)
	}
	if _, err := parseRequest([]byte(`{"id":1}`)); err == nil {
		t.Fatal("a request without op was taken")
	}
	if _, err := parseRequest([]byte(`not json`)); err == nil {
		t.Fatal("a broken line was taken")
	}
}

func TestAnswerEncoding(t *testing.T) {
	b, _ := json.Marshal(answer(1, nil, nil))
	if string(b) != `{"id":1,"ok":true,"result":null}` {
		t.Fatalf("null result: %s", b)
	}
	b, _ = json.Marshal(answer(3, nil, errors.New("no")))
	if string(b) != `{"error":"no","id":3,"ok":false}` {
		t.Fatalf("error: %s", b)
	}
}

func TestMissingCookies(t *testing.T) {
	if err := missingCookies(map[string]string{"c_user": "1", "xs": "a", "datr": "b", "sb": "c"}); err != nil {
		t.Fatalf("a whole set was refused: %v", err)
	}
	err := missingCookies(map[string]string{"c_user": "1"})
	if err == nil || !strings.HasPrefix(err.Error(), "These cookies are missing: datr, xs.") {
		t.Fatalf("two missing: %v", err)
	}
	// An empty value is as good as none.
	err = missingCookies(map[string]string{"c_user": "1", "xs": "a", "datr": " "})
	if err == nil || !strings.HasPrefix(err.Error(), "This cookie is missing: datr.") {
		t.Fatalf("one missing: %v", err)
	}
}

func TestRefusalWords(t *testing.T) {
	words, fatal, _ := refusal(httpclient.ErrCheckpointRequired, "messenger.com")
	if !fatal || !strings.Contains(words, "confirm it is you") || !strings.Contains(words, "messenger.com") {
		t.Fatalf("checkpoint: %q %v", words, fatal)
	}
	words, fatal, _ = refusal(httpclient.ErrTokenInvalidatedRedirect, "facebook.com")
	if !fatal || !strings.Contains(words, "copy the cookies again") || !strings.Contains(words, "facebook.com") {
		t.Fatalf("signed out: %q %v", words, fatal)
	}
	if _, fatal, _ = refusal(httpclient.ErrUserIDIsZero, "messenger.com"); !fatal {
		t.Fatal("a page with nobody signed in was not taken as signed out")
	}
	if _, fatal, _ = refusal(httpclient.ErrConsentRequired, "messenger.com"); !fatal {
		t.Fatal("consent was not taken as needing the browser")
	}
	if _, fatal, _ = refusal(&types.ErrorResponse{ErrorCode: 1357053}, "messenger.com"); !fatal {
		t.Fatal("Messenger's own signed-out answer was not taken as one")
	}
	// Where Meta wants something first the sign-in is kept, and the words say so; where the session is over they do not.
	for _, e := range []error{httpclient.ErrChallengeRequired, httpclient.ErrCheckpointRequired, httpclient.ErrConsentRequired, httpclient.ErrAccountSuspended} {
		if w := heldWords(e, "facebook.com"); !strings.Contains(w, "facebook.com") || !strings.Contains(w, "kept here") || strings.Contains(w, "copy the cookies") {
			t.Fatalf("%v: %q", e, w)
		}
	}
	if w := heldWords(httpclient.ErrTokenInvalidatedRedirect, "messenger.com"); w != "" {
		t.Fatalf("signed out, and said to be kept: %q", w)
	}
	// The network being down is no reason to forget the session.
	if words, fatal, _ = refusal(errors.New("dial tcp: no route"), "messenger.com"); fatal || !strings.Contains(words, "could not be reached") {
		t.Fatalf("network: %q %v", words, fatal)
	}
}

func TestSessionKeptPrivately(t *testing.T) {
	d := t.TempDir()
	if loadSession(d) != nil {
		t.Fatal("a session where there is none")
	}
	s := &session{Platform: "messenger", Cookies: map[string]string{"xs": "a", "c_user": "1", "datr": "b"}, Me: "1", Name: "Matt",
		State: json.RawMessage(`{"PacketsSent":3}`), WADevice: 7, Kinds: map[string]int64{"2": 15}}
	if err := saveSession(d, s); err != nil {
		t.Fatal(err)
	}
	if runtime.GOOS != "windows" {
		st, err := os.Stat(sessionPath(d))
		if err != nil || st.Mode().Perm() != 0o600 {
			t.Fatalf("mode: %v %v", st.Mode().Perm(), err)
		}
	}
	if _, err := os.Stat(sessionPath(d) + ".part"); err == nil {
		t.Fatal("the half-written file was left")
	}
	got := loadSession(d)
	if got == nil || got.Cookies["xs"] != "a" || got.Me != "1" || got.Name != "Matt" || got.WADevice != 7 || got.Kinds["2"] != 15 || string(got.State) != `{"PacketsSent":3}` {
		t.Fatalf("read back: %+v", got)
	}
	if err := dropSession(d); err != nil || loadSession(d) != nil {
		t.Fatalf("forget: %v", err)
	}
	if err := dropSession(d); err != nil {
		t.Fatalf("forgetting twice: %v", err)
	}
	// A file that is not a session is no session.
	_ = os.WriteFile(sessionPath(d), []byte("{"), 0o600)
	if loadSession(d) != nil {
		t.Fatal("a broken file was taken")
	}
}

// find is the events of one name, in order.
func find(list []ev, name string) []map[string]any {
	var out []map[string]any
	for _, e := range list {
		if e.Name == name {
			out = append(out, e.Fields)
		}
	}
	return out
}

func asJSON(t *testing.T, v any) string {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func firstTable() *table.LSTable {
	return &table.LSTable{
		LSVerifyContactRowExists: []*table.LSVerifyContactRowExists{
			{ContactId: ada, Name: "Ada Lovelace", SecondaryName: "ada.l", ProfilePictureUrl: "https://scontent.xx.fbcdn.net/v/t1/ada.jpg?oh=1"},
			{ContactId: me, Name: "Matt"},
		},
		LSDeleteThenInsertContact: []*table.LSDeleteThenInsertContact{
			{Id: grace, Name: "Grace Hopper", ProfilePictureUrl: "https://scontent.xx.fbcdn.net/v/t1/grace.jpg"},
		},
		LSDeleteThenInsertThread: []*table.LSDeleteThenInsertThread{
			{ThreadKey: ada, ThreadType: table.ONE_TO_ONE, FolderName: "inbox", LastActivityTimestampMs: 2000, LastReadWatermarkTimestampMs: 1000,
				Snippet: "see you there", SnippetSenderContactId: ada},
			{ThreadKey: group, ThreadType: table.GROUP_THREAD, FolderName: "inbox", ThreadName: "Engines", ThreadPictureUrl: "https://scontent.xx.fbcdn.net/v/t1/engines.jpg",
				LastActivityTimestampMs: 3000, LastReadWatermarkTimestampMs: 3000, Snippet: "ok", SnippetSenderContactId: me, UnreadMessageCount: 0},
			{ThreadKey: 5, ThreadType: table.FOLDER, FolderName: "inbox", ThreadName: "Marketplace"},
		},
		LSAddParticipantIdToGroupThread: []*table.LSAddParticipantIdToGroupThread{
			{ThreadKey: group, ContactId: me}, {ThreadKey: group, ContactId: ada}, {ThreadKey: group, ContactId: grace},
		},
	}
}

func TestThreadsAndContactsBecomeChatsAndNames(t *testing.T) {
	b := newBook(me)
	b.avatar = func(owner, address string) string {
		if address == "" {
			return ""
		}
		return "/avatars/" + owner
	}
	res := b.apply(firstTable())

	names := find(res.Events, "name")
	if len(names) != 3 {
		t.Fatalf("names: %v", names)
	}
	// People first (Messenger's own order of tables is not kept; who is said before the chats they are in).
	if res.Events[0].Name != "name" || res.Events[len(res.Events)-1].Name != "chat" {
		t.Fatalf("order: %v", res.Events)
	}
	var adaName map[string]any
	for _, n := range names {
		if n["id"] == "100000000000002" {
			adaName = n
		}
	}
	if got := asJSON(t, adaName); got != `{"avatar":"/avatars/u100000000000002","handle":"ada.l","id":"100000000000002","name":"Ada Lovelace"}` {
		t.Fatalf("name: %s", got)
	}

	chats := find(res.Events, "chat")
	if len(chats) != 2 {
		t.Fatalf("a folder was said as a chat, or one is missing: %v", chats)
	}
	// Newest first: the group, then Ada.
	if got := asJSON(t, chats[0]); got != `{"avatar":"/avatars/t7000000000000001","encrypted":false,"folder":"inbox","group":true,"id":"7000000000000001","last":3000,"members":[{"id":"100000000000002","name":"Ada Lovelace"},{"id":"100000000000003","name":"Grace Hopper"}],"snippet":"ok","snippet_mine":true,"title":"Engines","unread":0}` {
		t.Fatalf("group: %s", got)
	}
	// With one other person the chat takes their name and picture, and what waits is at least one.
	if got := asJSON(t, chats[1]); got != `{"avatar":"/avatars/u100000000000002","encrypted":false,"folder":"inbox","group":false,"id":"100000000000002","last":2000,"members":[{"id":"100000000000002","name":"Ada Lovelace"}],"snippet":"see you there","snippet_mine":false,"title":"Ada Lovelace","unread":1}` {
		t.Fatalf("one to one: %s", got)
	}
	if list := b.chats(); len(list) != 2 || list[0]["id"] != "7000000000000001" {
		t.Fatalf("chats: %v", list)
	}

	// The same rows again say nothing new about people.
	if again := find(b.apply(&table.LSTable{LSVerifyContactRowExists: firstTable().LSVerifyContactRowExists}).Events, "name"); len(again) != 0 {
		t.Fatalf("said again: %v", again)
	}
	// A group with no name of its own is called by who is in it.
	b.threads[group].Name = ""
	if title := b.chatJSON(b.threads[group])["title"]; title != "Ada Lovelace, Grace Hopper" {
		t.Fatalf("unnamed group: %v", title)
	}
}

func TestMessageWithAttachment(t *testing.T) {
	b := newBook(me)
	b.apply(firstTable())
	res := b.apply(&table.LSTable{
		LSInsertMessage: []*table.LSInsertMessage{{
			ThreadKey: group, MessageId: "mid.$gAAA", SenderId: ada, TimestampMs: 4000, Text: "the plans",
			ReplySourceId: "mid.$gOLD", ReplyMessageText: "send them",
		}},
		LSInsertBlobAttachment: []*table.LSInsertBlobAttachment{
			{MessageId: "mid.$gAAA", AttachmentFbid: "900", Filename: "plans.jpg", Filesize: 2048, AttachmentType: table.AttachmentTypeImage,
				PreviewUrl: "https://scontent.xx.fbcdn.net/v/plans.jpg?oe=1", PreviewUrlMimeType: "image/jpeg", PreviewWidth: 800, PreviewHeight: 600},
			// Messenger sometimes sends the same row twice.
			{MessageId: "mid.$gAAA", AttachmentFbid: "900", Filename: "plans.jpg", PreviewUrl: "https://scontent.xx.fbcdn.net/v/plans.jpg?oe=1"},
		},
	})
	msgs := find(res.Events, "message")
	if len(msgs) != 1 {
		t.Fatalf("messages: %v", res.Events)
	}
	want := `{"chat":"7000000000000001","from":"100000000000002","group":true,"id":"mid.$gAAA","media":[{"height":600,"mime":"image/jpeg","name":"plans.jpg","pointer":{"mime":"image/jpeg","url":"https://scontent.xx.fbcdn.net/v/plans.jpg?oe=1"},"size":2048,"width":800}],"mine":false,"name":"Ada Lovelace","quote":{"id":"mid.$gOLD","text":"send them"},"text":"the plans","ts":4000}`
	if got := asJSON(t, msgs[0]); got != want {
		t.Fatalf("message:\n got %s\nwant %s", got, want)
	}
	// No chat event for a new message (the app counts it), but `chats` is kept current.
	if len(find(res.Events, "chat")) != 0 {
		t.Fatalf("a chat was said for a message: %v", res.Events)
	}
	if c := b.chatJSON(b.threads[group]); c["unread"] != int64(1) || c["last"] != int64(4000) || c["snippet"] != "the plans" || c["snippet_mine"] != false {
		t.Fatalf("chat after: %v", c)
	}

	// The person's own message, a video (a playable address wins over its preview), and the thumbs-up.
	res = b.apply(&table.LSTable{
		LSInsertMessage: []*table.LSInsertMessage{
			{ThreadKey: ada, MessageId: "mid.$cBBB", SenderId: me, TimestampMs: 5000},
			{ThreadKey: ada, MessageId: "mid.$cCCC", SenderId: ada, TimestampMs: 5001, StickerId: 369239263222822},
			{ThreadKey: ada, MessageId: "mid.$cDDD", SenderId: ada, TimestampMs: 5002, IsUnsent: true},
		},
		LSInsertAttachment: []*table.LSInsertAttachment{{
			MessageId: "mid.$cBBB", AttachmentFbid: "901", Filename: "clip.mp4", Filesize: 9000, AttachmentType: table.AttachmentTypeVideo,
			PlayableUrl: "https://video.xx.fbcdn.net/v/clip.mp4", PlayableUrlMimeType: "video/mp4", PreviewUrl: "https://scontent.xx.fbcdn.net/v/clip.jpg",
		}},
		LSInsertStickerAttachment: []*table.LSInsertStickerAttachment{{MessageId: "mid.$cCCC", PreviewUrl: "https://scontent.xx.fbcdn.net/v/thumb.png"}},
	})
	msgs = find(res.Events, "message")
	if len(msgs) != 2 {
		t.Fatalf("an unsent message was said, or one is missing: %v", msgs)
	}
	if m := msgs[0]; m["mine"] != true || m["group"] != false || m["chat"] != "100000000000002" || m["text"] != "" ||
		asJSON(t, m["media"]) != `[{"height":0,"mime":"video/mp4","name":"clip.mp4","pointer":{"mime":"video/mp4","url":"https://video.xx.fbcdn.net/v/clip.mp4"},"size":9000,"width":0}]` {
		t.Fatalf("own video: %s", asJSON(t, m))
	}
	if m := msgs[1]; m["text"] != "👍" || asJSON(t, m["media"]) != `[]` {
		t.Fatalf("thumbs up: %s", asJSON(t, m))
	}
}

func TestLinkPreviewAndShare(t *testing.T) {
	b := newBook(me)
	b.apply(firstTable())
	res := b.apply(&table.LSTable{
		LSInsertMessage: []*table.LSInsertMessage{
			{ThreadKey: ada, MessageId: "mid.$cLINK", SenderId: ada, TimestampMs: 6000, Text: "look https://example.com/a"},
			{ThreadKey: ada, MessageId: "mid.$cPOST", SenderId: ada, TimestampMs: 6001},
			{ThreadKey: ada, MessageId: "mid.$cWEB", SenderId: ada, TimestampMs: 6002},
		},
		LSInsertXmaAttachment: []*table.LSInsertXmaAttachment{
			{MessageId: "mid.$cLINK", AttachmentFbid: "1", TitleText: "Example", PreviewUrl: "https://external.xx.fbcdn.net/p.jpg"},
			{MessageId: "mid.$cPOST", AttachmentFbid: "2", TitleText: "A post", PreviewUrl: "https://scontent.xx.fbcdn.net/post.jpg", PreviewUrlMimeType: "image/jpeg"},
			{MessageId: "mid.$cWEB", AttachmentFbid: "3", TitleText: "Example"},
		},
		LSInsertAttachmentCta: []*table.LSInsertAttachmentCta{
			{AttachmentFbid: "1", Type_: "xma_web_url", ActionUrl: "https://l.facebook.com/l.php?u=https%3A%2F%2Fexample.com%2Fa&h=x"},
			{AttachmentFbid: "2", Type_: "xma_open_native", ActionUrl: "https://www.facebook.com/posts/2", TargetId: 2},
			{AttachmentFbid: "3", Type_: "xma_web_url", ActionUrl: "https://web.facebook.com/l.php?u=https%3A%2F%2Fexample.com%2Fb&h=x"},
		},
	})
	msgs := find(res.Events, "message")
	if len(msgs) != 3 {
		t.Fatalf("messages: %v", res.Events)
	}
	// A link's preview adds nothing where the words hold the link already.
	if m := msgs[0]; m["text"] != "look https://example.com/a" || asJSON(t, m["media"]) != `[]` {
		t.Fatalf("link: %s", asJSON(t, m))
	}
	// The same from web.facebook.com, as Facebook is called in some countries.
	if m := msgs[2]; m["text"] != "https://example.com/b" {
		t.Fatalf("link by way of web.facebook.com: %s", asJSON(t, m))
	}
	// Something shared: its picture, its title and where it leads.
	if m := msgs[1]; m["text"] != "A post\nhttps://www.facebook.com/posts/2" || len(m["media"].([]map[string]any)) != 1 {
		t.Fatalf("share: %s", asJSON(t, m))
	}
}

func TestReactionEditDeleteAndReadMark(t *testing.T) {
	b := newBook(me)
	b.apply(firstTable())
	sent := (&methods.MetaMessageID{ChatType: 'c', ChatID: ada ^ me, Time: time.UnixMilli(1700000000000), TxnID: 1}).String()
	b.apply(&table.LSTable{LSInsertMessage: []*table.LSInsertMessage{
		{ThreadKey: ada, MessageId: "mid.$cONE", SenderId: me, TimestampMs: 7000, Text: "one"},
		{ThreadKey: ada, MessageId: "mid.$cTWO", SenderId: me, TimestampMs: 8000, Text: "two"},
	}})
	res := b.apply(&table.LSTable{
		LSUpsertReaction:    []*table.LSUpsertReaction{{ThreadKey: ada, MessageId: "mid.$cONE", ActorId: ada, Reaction: "❤"}},
		LSDeleteReaction:    []*table.LSDeleteReaction{{ThreadKey: ada, MessageId: "mid.$cTWO", ActorId: ada}},
		LSEditMessage:       []*table.LSEditMessage{{MessageID: "mid.$cTWO", Text: "two!"}, {MessageID: sent, Text: "from its id"}, {MessageID: "unknown", Text: "x"}},
		LSDeleteMessage:     []*table.LSDeleteMessage{{ThreadKey: ada, MessageId: "mid.$cONE"}},
		LSUpdateReadReceipt: []*table.LSUpdateReadReceipt{{ThreadKey: ada, ContactId: ada, ReadWatermarkTimestampMs: 7500}},
		LSDeleteThenInsertMessage: []*table.LSDeleteThenInsertMessage{
			{ThreadKey: ada, MessageId: "mid.$cTWO", IsUnsent: true},
			{ThreadKey: ada, MessageId: "mid.$cKEPT"},
		},
	})
	reactions := find(res.Events, "reaction")
	if len(reactions) != 2 ||
		asJSON(t, reactions[0]) != `{"chat":"100000000000002","emoji":"❤","from":"100000000000002","remove":false,"target":"mid.$cONE"}` ||
		asJSON(t, reactions[1]) != `{"chat":"100000000000002","emoji":"","from":"100000000000002","remove":true,"target":"mid.$cTWO"}` {
		t.Fatalf("reactions: %s", asJSON(t, reactions))
	}
	edits := find(res.Events, "edited")
	// An edit names no chat: it is the one the message was seen in, or the one Meta's id for it says, or unknown.
	if len(edits) != 3 || asJSON(t, edits[0]) != `{"chat":"100000000000002","target":"mid.$cTWO","text":"two!"}` ||
		edits[1]["chat"] != "100000000000002" || edits[2]["chat"] != "" {
		t.Fatalf("edits: %s", asJSON(t, edits))
	}
	deleted := find(res.Events, "deleted")
	if len(deleted) != 2 || asJSON(t, deleted[0]) != `{"chat":"100000000000002","target":"mid.$cONE"}` || deleted[1]["target"] != "mid.$cTWO" {
		t.Fatalf("deleted: %s", asJSON(t, deleted))
	}
	// Read up to a time between the two messages: the first is the one reached.
	receipts := find(res.Events, "receipt")
	if len(receipts) != 1 || asJSON(t, receipts[0]) != `{"chat":"100000000000002","from":"100000000000002","id":"mid.$cONE","kind":"read","ts":7500}` {
		t.Fatalf("receipts: %s", asJSON(t, receipts))
	}

	// The person reads the chat on their phone: nothing waits any more, and the chat is said.
	b.threads[ada].Unread, b.threads[ada].Last = 3, 9000
	res = b.apply(&table.LSTable{LSMarkThreadReadV2: []*table.LSMarkThreadReadV2{{ThreadKey: ada, LastReadWatermarkTimestampMs: 9000}}})
	if chats := find(res.Events, "chat"); len(chats) != 1 || chats[0]["unread"] != int64(0) {
		t.Fatalf("read elsewhere: %v", res.Events)
	}
	if r := find(res.Events, "receipt"); len(r) != 1 || r[0]["from"] != "100000000000001" {
		t.Fatalf("own read mark: %v", r)
	}
}

func TestHistoryIsKeptNotSaid(t *testing.T) {
	b := newBook(me)
	b.apply(firstTable())
	res := b.apply(&table.LSTable{
		LSInsertNewMessageRange: []*table.LSInsertNewMessageRange{{ThreadKey: ada, MinTimestampMs: 100, MaxTimestampMs: 300, MinMessageId: "mid.$cH1", MaxMessageId: "mid.$cH3", HasMoreBefore: true}},
		LSUpsertMessage: []*table.LSUpsertMessage{
			{ThreadKey: ada, MessageId: "mid.$cH3", SenderId: ada, TimestampMs: 300, Text: "three"},
			{ThreadKey: ada, MessageId: "mid.$cH1", SenderId: me, TimestampMs: 100, Text: "one"},
			{ThreadKey: ada, MessageId: "mid.$cH2", SenderId: ada, TimestampMs: 200, Text: "two", IsUnsent: true},
		},
	})
	if len(find(res.Events, "message")) != 0 {
		t.Fatalf("history was said as new messages: %v", res.Events)
	}
	if up := res.Upserts[ada]; up == nil || len(up.Messages) != 3 {
		t.Fatalf("the stretch was not handed on: %v", res.Upserts)
	}
	list, more, ok := b.history(ada, "")
	if !ok || !more || len(list) != 2 || list[0]["id"] != "mid.$cH1" || list[1]["id"] != "mid.$cH3" || list[0]["mine"] != true {
		t.Fatalf("history: %v %v %v", list, more, ok)
	}
	list, _, ok = b.history(ada, "mid.$cH3")
	if !ok || len(list) != 1 || list[0]["id"] != "mid.$cH1" {
		t.Fatalf("before the newest: %v %v", list, ok)
	}
	// Nothing older is kept and Messenger has more: it has to be asked.
	if _, _, ok = b.history(ada, "mid.$cH1"); ok {
		t.Fatal("answered from nothing")
	}
	if _, _, ok = b.history(group, ""); ok {
		t.Fatal("a chat with no history kept was answered")
	}
	// A stretch Messenger sends in answer is given straight on, older than the message asked about.
	list, more = b.stretch(&table.UpsertMessages{
		Range:    &table.LSInsertNewMessageRange{ThreadKey: ada, HasMoreBefore: false},
		Messages: []*table.WrappedMessage{{LSInsertMessage: &table.LSInsertMessage{ThreadKey: ada, MessageId: "mid.$cH0", SenderId: ada, TimestampMs: 50, Text: "zero"}}},
	}, "mid.$cH1")
	if more || len(list) != 1 || list[0]["text"] != "zero" {
		t.Fatalf("stretch: %v %v", list, more)
	}
}

func TestEncryptedThreadsAreKnown(t *testing.T) {
	b := newBook(me)
	res := b.apply(&table.LSTable{
		LSVerifyContactRowExists:   []*table.LSVerifyContactRowExists{{ContactId: ada, Name: "Ada Lovelace"}},
		LSVerifyHybridThreadExists: []*table.LSVerifyHybridThreadExists{{ThreadKey: 555, ThreadJID: ada, ThreadType: table.ENCRYPTED_OVER_WA_ONE_TO_ONE}},
		LSDeleteThenInsertThread: []*table.LSDeleteThenInsertThread{
			{ThreadKey: 555, ThreadType: table.ONE_TO_ONE, FolderName: "inbox", LastActivityTimestampMs: 10},
			{ThreadKey: grace, ThreadType: table.ONE_TO_ONE, FolderName: "e2ee_cutover", LastActivityTimestampMs: 5},
		},
	})
	chats := find(res.Events, "chat")
	// A thread Messenger keeps under another number on its own list is known by its encrypted-side number.
	if len(chats) != 2 || chats[0]["id"] != "100000000000002" || chats[0]["encrypted"] != true || chats[0]["title"] != "Ada Lovelace" {
		t.Fatalf("hybrid: %s", asJSON(t, chats))
	}
	if chats[1]["id"] != "100000000000003" || chats[1]["encrypted"] != true {
		t.Fatalf("cut over: %s", asJSON(t, chats))
	}
	if th := b.threadCopy(ada); th.FBKey != 555 || !th.Type.IsWhatsApp() {
		t.Fatalf("thread: %+v", th)
	}
	if b.kinds[grace] != table.ENCRYPTED_OVER_WA_ONE_TO_ONE {
		t.Fatalf("kinds: %v", b.kinds)
	}
}

func textMessage(text string) *waConsumerApplication.ConsumerApplication {
	return consumerContent(&waConsumerApplication.ConsumerApplication_Content{
		Content: &waConsumerApplication.ConsumerApplication_Content_MessageText{MessageText: &waCommon.MessageText{Text: proto.String(text)}},
	})
}

func TestEncryptedMessages(t *testing.T) {
	b := newBook(me)
	b.apply(&table.LSTable{LSVerifyContactRowExists: []*table.LSVerifyContactRowExists{{ContactId: ada, Name: "Ada Lovelace"}}})
	adaJID := waTypes.JID{User: idString(ada), Server: waTypes.MessengerServer}
	meJID := waTypes.JID{User: idString(me), Device: 3, Server: waTypes.MessengerServer}
	info := waTypes.MessageInfo{MessageSource: waTypes.MessageSource{Chat: adaJID, Sender: adaJID}, ID: "3EB0ABC", Timestamp: time.UnixMilli(12000)}

	met, out := b.sealed(&events.FBMessage{Info: info, Message: textMessage("hello")})
	if !met || len(out) != 1 || out[0].Name != "message" {
		t.Fatalf("text: %v %v", met, out)
	}
	want := `{"chat":"100000000000002","encrypted":true,"from":"100000000000002","group":false,"id":"wa:100000000000002:3EB0ABC","media":[],"mine":false,"name":"Ada Lovelace","text":"hello","ts":12000}`
	if got := asJSON(t, out[0].Fields); got != want {
		t.Fatalf("text:\n got %s\nwant %s", got, want)
	}
	if !b.threadCopy(ada).Type.IsWhatsApp() {
		t.Fatal("the chat was not marked encrypted")
	}

	// The person's own message from their phone, reacting to Ada's: in the key "from me" is false, so between two
	// people the target is the other one's.
	own := waTypes.MessageInfo{MessageSource: waTypes.MessageSource{Chat: adaJID, Sender: meJID, IsFromMe: true}, ID: "R1", Timestamp: time.UnixMilli(13000)}
	met, out = b.sealed(&events.FBMessage{Info: own, Message: consumerContent(&waConsumerApplication.ConsumerApplication_Content{
		Content: &waConsumerApplication.ConsumerApplication_Content_ReactionMessage{ReactionMessage: &waConsumerApplication.ConsumerApplication_ReactionMessage{
			Key: &waCommon.MessageKey{ID: proto.String("3EB0ABC")}, Text: proto.String("👍"),
		}},
	})})
	if met || len(out) != 1 || asJSON(t, out[0].Fields) != `{"chat":"100000000000002","emoji":"👍","from":"100000000000001","remove":false,"target":"wa:100000000000002:3EB0ABC"}` {
		t.Fatalf("reaction: %v %s", met, asJSON(t, out))
	}
	// Ada edits her own message, then unsends it.
	_, out = b.sealed(&events.FBMessage{Info: info, Message: consumerContent(&waConsumerApplication.ConsumerApplication_Content{
		Content: &waConsumerApplication.ConsumerApplication_Content_EditMessage{EditMessage: &waConsumerApplication.ConsumerApplication_EditMessage{
			Key: &waCommon.MessageKey{ID: proto.String("3EB0ABC"), FromMe: proto.Bool(true)}, Message: &waCommon.MessageText{Text: proto.String("hello!")},
		}},
	})})
	if len(out) != 1 || asJSON(t, out[0].Fields) != `{"chat":"100000000000002","target":"wa:100000000000002:3EB0ABC","text":"hello!"}` {
		t.Fatalf("edit: %s", asJSON(t, out))
	}
	_, out = b.sealed(&events.FBMessage{Info: info, Message: &waConsumerApplication.ConsumerApplication{Payload: &waConsumerApplication.ConsumerApplication_Payload{
		Payload: &waConsumerApplication.ConsumerApplication_Payload_ApplicationData{ApplicationData: &waConsumerApplication.ConsumerApplication_ApplicationData{
			ApplicationContent: &waConsumerApplication.ConsumerApplication_ApplicationData_Revoke{Revoke: &waConsumerApplication.ConsumerApplication_RevokeMessage{
				Key: &waCommon.MessageKey{ID: proto.String("3EB0ABC"), FromMe: proto.Bool(true)},
			}},
		}},
	}}})
	if len(out) != 1 || out[0].Name != "deleted" || out[0].Fields["target"] != "wa:100000000000002:3EB0ABC" {
		t.Fatalf("unsend: %s", asJSON(t, out))
	}
	// A setting of the chat is not a message.
	if _, out = b.sealed(&events.FBMessage{Info: info}); len(out) != 0 {
		t.Fatalf("a setting was said: %v", out)
	}

	// Ada's devices say she read the person's message.
	r := b.sealedReceipt(&events.Receipt{MessageSource: waTypes.MessageSource{Chat: adaJID, Sender: adaJID}, MessageIDs: []string{"A", "B"}, Timestamp: time.UnixMilli(14000), Type: waTypes.ReceiptTypeRead})
	if len(r) != 1 || asJSON(t, r[0].Fields) != `{"chat":"100000000000002","from":"100000000000002","id":"wa:100000000000001:B","kind":"read","ts":14000}` {
		t.Fatalf("receipt: %s", asJSON(t, r))
	}

	// Pointing back at a message, for a reaction or an unsend of the helper's own.
	key, err := keyFor(me, chatJID(b.threadCopy(ada)), "wa:100000000000001:99")
	if err != nil || key.GetID() != "99" || !key.GetFromMe() || key.GetRemoteJID() != "100000000000002@msgr" || key.Participant != nil {
		t.Fatalf("key: %v %v", key, err)
	}
	if _, err = keyFor(me, adaJID, "mid.$cONE"); err == nil {
		t.Fatal("an ordinary message's id was taken for an encrypted one's")
	}
	if s, id, ok := parseSealedID("wa:1:a:b"); !ok || s != "1" || id != "a:b" {
		t.Fatalf("id: %q %q %v", s, id, ok)
	}
}

func TestOnlyMetaAddressesAreFetched(t *testing.T) {
	for address, want := range map[string]bool{
		"https://scontent.xx.fbcdn.net/v/a.jpg":  true,
		"https://video.xx.fbcdn.net/v/a.mp4":     true,
		"https://lookaside.fbsbx.com/file/a.pdf": true,
		"https://web.facebook.com/a.jpg":         true,
		"http://scontent.xx.fbcdn.net/v/a.jpg":   false,
		"https://fbcdn.net.example.com/a.jpg":    false,
		"https://example.com/a.jpg":              false,
		"file:///etc/passwd":                     false,
	} {
		if metaAddress(address) != want {
			t.Errorf("%s: wanted %v", address, want)
		}
	}
	// A picture's file is named by whose it is and its own name, not by the rest of its address, which changes.
	a := avatarName("u1", "https://scontent.xx.fbcdn.net/v/t1/ada.jpg?oh=1&oe=2")
	if a != avatarName("u1", "https://scontent-lhr.xx.fbcdn.net/v/t2/ada.jpg?oh=3") || a == avatarName("u2", "https://scontent.xx.fbcdn.net/v/t1/ada.jpg") {
		t.Fatal("avatar names")
	}
	if filepath.Base(a) != a || len(a) != 24 {
		t.Fatalf("avatar name: %q", a)
	}
}

func TestSentID(t *testing.T) {
	id, err := sentID(&table.LSTable{LSReplaceOptimsiticMessage: []*table.LSReplaceOptimsiticMessage{
		{OfflineThreadingId: "1", MessageId: "mid.$other"}, {OfflineThreadingId: "42", MessageId: "mid.$mine"},
	}}, 42)
	if err != nil || id != "mid.$mine" {
		t.Fatalf("sent: %q %v", id, err)
	}
	_, err = sentID(&table.LSTable{LSMarkOptimisticMessageFailed: []*table.LSMarkOptimisticMessageFailed{{Message: "You can't message this person"}}}, 42)
	if err == nil || !strings.Contains(err.Error(), "You can't message this person") {
		t.Fatalf("refused: %v", err)
	}
	if _, err = sentID(nil, 42); err == nil || !strings.Contains(err.Error(), "may or may not") {
		t.Fatalf("unconfirmed: %v", err)
	}
}

// The encrypted chats' key store opens (and makes its tables) with whichever SQLite this build has.
func TestKeyStoreOpens(t *testing.T) {
	old := dir
	dir = t.TempDir()
	defer func() { closeKeys(); dir = old }()
	c, err := openKeys(bg())
	if err != nil {
		t.Fatal(err)
	}
	dev := c.NewDevice()
	if dev == nil || dev.IdentityKey == nil {
		t.Fatal("no device keys")
	}
	if all, err := c.GetAllDevices(bg()); err != nil || len(all) != 0 {
		t.Fatalf("devices: %v %v", all, err)
	}
	if runtime.GOOS != "windows" {
		if st, err := os.Stat(keysPath()); err != nil || st.Mode().Perm() != 0o600 {
			t.Fatalf("mode: %v", err)
		}
	}
}

// A picture over the cap is refused and nothing of it kept; one of exactly the cap is kept whole.
func TestAtMostRefusesTheLonger(t *testing.T) {
	d := t.TempDir()
	dest := filepath.Join(d, "u1")
	if err := writeWhole(dest, &atMost{r: strings.NewReader(strings.Repeat("x", 9)), left: 8}); err == nil {
		t.Fatal("a picture past the cap was kept")
	}
	for _, name := range []string{dest, dest + ".part"} {
		if _, err := os.Stat(name); !os.IsNotExist(err) {
			t.Fatalf("%s is left: %v", name, err)
		}
	}
	if err := writeWhole(dest, &atMost{r: strings.NewReader(strings.Repeat("x", 8)), left: 8}); err != nil {
		t.Fatal(err)
	}
	if st, err := os.Stat(dest); err != nil || st.Size() != 8 {
		t.Fatalf("kept: %v %v", st, err)
	}
}

// --- signing in and being refused, with pages made here in place of Messenger's -------------------------------------

// spoken is what the helper has said on standard output, in a test.
type spoken struct {
	mu   sync.Mutex
	data bytes.Buffer
}

func (s *spoken) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.data.Write(p)
}

// events is the events said, in order, whose names are among [names].
func (s *spoken) events(t *testing.T, names ...string) []map[string]any {
	t.Helper()
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []map[string]any
	for _, line := range strings.Split(strings.TrimSpace(s.data.String()), "\n") {
		var m map[string]any
		if line != "" && json.Unmarshal([]byte(line), &m) != nil {
			t.Fatalf("not a line of JSON: %s", line)
		}
		if name, _ := m["ev"].(string); slices.Contains(names, name) {
			out = append(out, m)
		}
	}
	return out
}

// pages stands in for Messenger's page: load answers for each site, and tried is the sites asked, in order.
type pages struct {
	mu    sync.Mutex
	load  func(platform types.Platform) (int64, error)
	tried []string
}

func (p *pages) answer(load func(platform types.Platform) (int64, error)) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.load, p.tried = load, nil
}

func (p *pages) asked() []string {
	p.mu.Lock()
	defer p.mu.Unlock()
	return slices.Clone(p.tried)
}

// someone is the account a page says is signed in.
type someone int64

func (s someone) GetUsername() string  { return "" }
func (s someone) GetName() string      { return "Someone" }
func (s someone) GetAvatarURL() string { return "" }
func (s someone) GetFBID() int64       { return int64(s) }

func signedInAs(id int64) func(types.Platform) (int64, error) {
	return func(types.Platform) (int64, error) { return id, nil }
}

func refusedWith(err error) func(types.Platform) (int64, error) {
	return func(types.Platform) (int64, error) { return 0, err }
}

// alone runs the helper in a folder of its own, with nothing asked of Meta: a client whose page was not loaded by the
// library does not connect.
func alone(t *testing.T) (*spoken, *pages) {
	t.Helper()
	oldDir, oldOut, oldLoad := dir, out, loadPage
	s, p := &spoken{}, &pages{}
	dir = t.TempDir()
	outLock.Lock()
	out = json.NewEncoder(s)
	outLock.Unlock()
	loadPage = func(_ context.Context, platform types.Platform, values map[string]string) (*conn, types.UserInfo, *table.LSTable, error) {
		p.mu.Lock()
		p.tried = append(p.tried, siteOf(platform))
		id, err := p.load(platform)
		p.mu.Unlock()
		if err != nil {
			return nil, nil, nil, err
		}
		ctx, cancel := context.WithCancel(bg())
		return &conn{cli: newClient(platform, values), ctx: ctx, cancel: cancel}, someone(id), firstTable(), nil
	}
	t.Cleanup(func() {
		mu.Lock()
		c := cur
		cur = nil
		mu.Unlock()
		if c != nil {
			c.stop()
		}
		_ = wipe()
		loadPage, dir = oldLoad, oldDir
		outLock.Lock()
		out = oldOut
		outLock.Unlock()
	})
	return s, p
}

// until waits for something another goroutine does.
func until(t *testing.T, what string, done func() bool) {
	t.Helper()
	for end := time.Now().Add(5 * time.Second); time.Now().Before(end); time.Sleep(5 * time.Millisecond) {
		if done() {
			return
		}
	}
	t.Fatalf("it did not come to it: %s", what)
}

func inUse() *conn {
	mu.Lock()
	defer mu.Unlock()
	return cur
}

func wholeSet() map[string]string {
	return map[string]string{"c_user": idString(me), "xs": "a", "datr": "b"}
}

func TestSignInTriesTheSiteNamedFirst(t *testing.T) {
	_, page := alone(t)
	both := []string{"messenger.com", "facebook.com"}
	turned := []string{"facebook.com", "messenger.com"}
	for site, want := range map[string][]string{"": both, "messenger": both, "facebook": turned, "https://web.facebook.com/": turned} {
		page.answer(refusedWith(httpclient.ErrTokenInvalidatedRedirect))
		_, err := do(request{Op: "sign_in", Cookies: wholeSet(), Site: site})
		if got := page.asked(); !slices.Equal(got, want) {
			t.Errorf("%q: tried %v", site, got)
		}
		// Neither site knows them: the person is sent to the one tried first.
		if err == nil || !strings.Contains(err.Error(), want[0]) || strings.Contains(err.Error(), want[1]) {
			t.Errorf("%q: %v", site, err)
		}
	}
	// A check is asked for by the site it is on, and the other one is not tried after it.
	page.answer(refusedWith(httpclient.ErrCheckpointRequired))
	if _, err := do(request{Op: "sign_in", Cookies: wholeSet(), Site: "facebook"}); err == nil || !strings.Contains(err.Error(), "facebook.com") || len(page.asked()) != 1 {
		t.Fatalf("check: %v %v", err, page.asked())
	}
	page.answer(func(platform types.Platform) (int64, error) {
		if platform == types.Facebook {
			return 0, httpclient.ErrTokenInvalidated
		}
		return 0, httpclient.ErrCheckpointRequired
	})
	if _, err := do(request{Op: "sign_in", Cookies: wholeSet(), Site: "facebook"}); err == nil || !strings.Contains(err.Error(), "messenger.com") {
		t.Fatalf("check on the second site: %v", err)
	}
	if loadSession(dir) != nil {
		t.Fatal("a sign-in that was refused was kept")
	}

	// The second one takes them: the session is that site's. The browser's name is taken and goes nowhere.
	page.answer(func(platform types.Platform) (int64, error) {
		if platform == types.Messenger {
			return 0, httpclient.ErrTokenInvalidated
		}
		return me, nil
	})
	who, err := do(request{Op: "sign_in", Cookies: wholeSet(), Site: "messenger", Agent: "Mozilla/5.0 (a browser)"})
	if err != nil || asJSON(t, who) != `{"handle":"","me":"100000000000001","name":"Someone"}` {
		t.Fatalf("signed in: %v %v", asJSON(t, who), err)
	}
	s := loadSession(dir)
	if s == nil || platformOf(s.Platform) != types.Facebook || s.Cookies["xs"] != "a" {
		t.Fatalf("session: %+v", s)
	}
	if data, _ := os.ReadFile(sessionPath(dir)); strings.Contains(string(data), "Mozilla") {
		t.Fatalf("the browser's name was kept: %s", data)
	}
}

// signedIn signs in as [id] and gives it a device for encrypted chats, as connectKeys would.
func signedIn(t *testing.T, page *pages, id int64, device uint16) {
	t.Helper()
	page.answer(signedInAs(id))
	if _, err := do(request{Op: "sign_in", Cookies: wholeSet()}); err != nil {
		t.Fatal(err)
	}
	if device == 0 {
		return
	}
	mu.Lock()
	sess.WADevice = device
	mu.Unlock()
	keep(inUse(), true)
	if err := os.WriteFile(keysPath(), []byte("keys"), 0o600); err != nil {
		t.Fatal(err)
	}
}

func haveKeys() bool {
	_, err := os.Stat(keysPath())
	return err == nil
}

func TestKeysStayForTheSameAccount(t *testing.T) {
	said, page := alone(t)
	signedIn(t, page, me, 7)

	// The page says the session is over: the cookies go, the encrypted chats' keys do not.
	page.answer(refusedWith(httpclient.ErrTokenInvalidatedRedirect))
	reload(inUse(), "a test")
	if ended := said.events(t, "unlinked"); len(ended) != 1 || !strings.Contains(ended[0]["error"].(string), "signed out") {
		t.Fatalf("unlinked: %v", ended)
	}
	if status()["linked"] != false || loadSession(dir) != nil {
		t.Fatalf("still signed in: %v", status())
	}
	data, _ := os.ReadFile(sessionPath(dir))
	if s := lastSession(dir); s == nil || s.Me != idString(me) || s.WADevice != 7 || len(s.Cookies) != 0 || strings.Contains(string(data), "xs") || !haveKeys() {
		t.Fatalf("left: %s, keys %v", data, haveKeys())
	}

	// The same account signs in again: its device is the one it had.
	signedIn(t, page, me, 0)
	if s := loadSession(dir); s == nil || s.WADevice != 7 || len(s.Kinds) == 0 || !haveKeys() {
		t.Fatalf("the same account: %+v, keys %v", s, haveKeys())
	}
	// Pasting its cookies anew while it is signed in does not cost it its device either.
	signedIn(t, page, me, 0)
	if s := loadSession(dir); s == nil || s.WADevice != 7 || !haveKeys() {
		t.Fatalf("the same account again: %+v, keys %v", s, haveKeys())
	}

	// Another account's sign-in removes them.
	signedIn(t, page, ada, 0)
	if s := loadSession(dir); s == nil || s.Me != idString(ada) || s.WADevice != 0 || haveKeys() {
		t.Fatalf("another account: %+v, keys %v", s, haveKeys())
	}

	// So does signing out here, and also after Meta ended the session.
	signedIn(t, page, ada, 9)
	page.answer(refusedWith(httpclient.ErrUserIDIsZero))
	reload(inUse(), "a test")
	if !haveKeys() || lastSession(dir) == nil {
		t.Fatal("the keys went with a session Meta ended")
	}
	if _, err := do(request{Op: "unlink"}); err != nil || haveKeys() || lastSession(dir) != nil {
		t.Fatalf("signing out: %v, keys %v, session %v", err, haveKeys(), lastSession(dir))
	}
}

func TestACheckKeepsTheSignIn(t *testing.T) {
	said, page := alone(t)
	signedIn(t, page, me, 7)
	inUse().stop()
	// start is the helper starting with what it keeps, once the page answers as it now does.
	start := func() {
		mu.Lock()
		sess, cur = loadSession(dir), nil
		mu.Unlock()
		resume()
	}
	for i, wants := range []error{
		httpclient.RedirectedError{Type: httpclient.ErrCheckpointRequired, URL: "https://www.facebook.com/checkpoint/1"},
		httpclient.ErrConsentRequired, httpclient.ErrAccountSuspended,
	} {
		page.answer(refusedWith(wants))
		start()
		ended := said.events(t, "unlinked")
		if len(ended) != i+1 || !strings.Contains(ended[i]["error"].(string), "kept here") {
			t.Fatalf("%v: %v", wants, ended)
		}
		if i == 0 && ended[0]["url"] != "https://www.facebook.com/checkpoint/1" {
			t.Fatalf("where to go: %v", ended[0])
		}
		if s := loadSession(dir); s == nil || s.Cookies["xs"] != "a" || s.WADevice != 7 || !haveKeys() {
			t.Fatalf("%v: %+v, keys %v", wants, s, haveKeys())
		}
		if status()["linked"] != false {
			t.Fatalf("%v: %v", wants, status())
		}
	}
	// The next start tries it again, and the check has been done.
	page.answer(signedInAs(me))
	start()
	if s := status(); s["linked"] != true || s["me"] != idString(me) || inUse() == nil {
		t.Fatalf("after the check: %v", s)
	}
}

func TestARefusedConnectionIsCheckedBeforeItIsBelieved(t *testing.T) {
	said, page := alone(t)
	signedIn(t, page, me, 7)
	refused := &messagix.PermanentErrorEvent{Err: fmt.Errorf("closed: %w", dgw.ErrUnauthorized)}

	// The first refusal loads the page once more, and the page says all is well.
	first := inUse()
	page.answer(signedInAs(me))
	first.onEvent(bg(), refused)
	until(t, "the page loaded again", func() bool { c := inUse(); return c != nil && c != first && !reloading.Load() })
	if len(page.asked()) != 1 || len(said.events(t, "unlinked")) != 0 || loadSession(dir) == nil {
		t.Fatalf("after one: %v %v", page.asked(), said.events(t, "unlinked"))
	}
	// A second within the hour is believed, with no page loaded: signed out, but for the keys.
	inUse().onEvent(bg(), refused)
	until(t, "the session ended", func() bool { return len(said.events(t, "unlinked")) == 1 })
	if len(page.asked()) != 1 || loadSession(dir) != nil || lastSession(dir).WADevice != 7 || !haveKeys() {
		t.Fatalf("after two: %v %+v", page.asked(), lastSession(dir))
	}

	// After the hour the page is asked again.
	now := time.Now()
	if !checkRefusal(now) || checkRefusal(now.Add(59*time.Minute)) || !checkRefusal(now.Add(61*time.Minute)) {
		t.Fatal("not once an hour")
	}
}

// Cookies Messenger has just taken the sign-in out of do not take the place of the ones kept.
func TestCookiesWithoutTheSignInAreNotKept(t *testing.T) {
	_, page := alone(t)
	signedIn(t, page, me, 0)
	c := inUse()
	c.cli.GetCookies().Set("xs", "newer")
	c.onEvent(bg(), &messagix.CookiesUpdatedEvent{})
	if s := loadSession(dir); s == nil || s.Cookies["xs"] != "newer" {
		t.Fatalf("a cookie Messenger renewed was not kept: %+v", s)
	}
	c.cli.GetCookies().Set("xs", "")
	keep(c, true)
	if s := loadSession(dir); s == nil || s.Cookies["xs"] != "newer" {
		t.Fatalf("the sign-in was lost: %+v", s)
	}
}

// --- messages Meta does not send by themselves ----------------------------------------------------------------------

// asking stands in for Messenger's answers about a chat's messages (ask): what it gives, what was asked of it, and how
// many were asked at one time at most.
type asking struct {
	mu     sync.Mutex
	give   func(k int64, before string) (*table.UpsertMessages, error)
	asked  []string
	now    int
	most   int
	inChat map[int64]int
	twice  bool
}

func (a *asking) all() []string {
	a.mu.Lock()
	defer a.mu.Unlock()
	return slices.Clone(a.asked)
}

// asksHere has the helper ask [a] and wait next to nothing between askings, and gives a connection to take rows with, to
// an account whose page has just listed firstTable.
func asksHere(t *testing.T, a *asking) (*spoken, *conn, *book) {
	t.Helper()
	said, page := alone(t)
	oldAsk, oldWait, oldApart, oldRest, oldSlots := askStretch, movedWait, movedApart, movedRest, movedSlots
	movedWait, movedApart, movedRest, movedSlots = 20*time.Millisecond, 20*time.Millisecond, time.Millisecond, make(chan struct{}, 2)
	a.inChat = map[int64]int{}
	askStretch = func(_ context.Context, _ *conn, th thread, before string, _ int64) (*table.UpsertMessages, error) {
		a.mu.Lock()
		a.asked = append(a.asked, idString(th.Key)+" "+before)
		a.now++
		a.most = max(a.most, a.now)
		a.inChat[th.Key]++
		a.twice = a.twice || a.inChat[th.Key] > 1
		a.mu.Unlock()
		time.Sleep(5 * time.Millisecond)
		a.mu.Lock()
		defer a.mu.Unlock()
		a.now--
		a.inChat[th.Key]--
		return a.give(th.Key, before)
	}
	signedIn(t, page, me, 0)
	c := inUse()
	t.Cleanup(func() {
		c.stop()
		until(t, "nothing being asked", func() bool { return idle(c) && len(movedSlots) == 0 })
		askStretch, movedWait, movedApart, movedRest, movedSlots = oldAsk, oldWait, oldApart, oldRest, oldSlots
	})
	mu.Lock()
	b := bk
	// The page is taken as loaded at the time its newest chat was, for times as small as these.
	b.begun = 3000
	b.marks = map[int64]*mark{}
	mu.Unlock()
	b.pageRead(0)
	return said, c, b
}

func idle(c *conn) bool {
	c.fetchMu.Lock()
	defer c.fetchMu.Unlock()
	return len(c.fetching) == 0
}

// row is a chat's row saying it has activity as late as [last].
func row(k, last, unread int64) *table.LSTable {
	return &table.LSTable{LSDeleteThenInsertThread: []*table.LSDeleteThenInsertThread{{
		ThreadKey: k, ThreadType: table.GROUP_THREAD, FolderName: "inbox", ThreadName: "Engines",
		LastActivityTimestampMs: last, LastReadWatermarkTimestampMs: 3000, UnreadMessageCount: unread,
	}}}
}

// theirs is a message of Ada's in a chat, and stretch some of them as Messenger answers a request for history.
func theirs(k int64, id string, ts int64) *table.LSInsertMessage {
	return &table.LSInsertMessage{ThreadKey: k, MessageId: id, SenderId: ada, TimestampMs: ts, Text: id}
}

func stretch(more bool, list ...*table.LSInsertMessage) *table.UpsertMessages {
	up := &table.UpsertMessages{Range: &table.LSInsertNewMessageRange{ThreadKey: list[0].ThreadKey, HasMoreBefore: more}}
	for _, m := range list {
		up.Messages = append(up.Messages, &table.WrappedMessage{LSInsertMessage: m})
	}
	return up
}

func idsOf(list []map[string]any) []string {
	out := []string{}
	for _, m := range list {
		out = append(out, fmt.Sprint(m["id"]))
	}
	return out
}

func TestMovedMessagesAreAskedFor(t *testing.T) {
	a := &asking{give: func(k int64, _ string) (*table.UpsertMessages, error) {
		// Newest first, as Messenger sends them; "old" was there when the page was loaded.
		return stretch(true, theirs(k, "mid.$gTWO", 5000), theirs(k, "mid.$gSENT", 4500), theirs(k, "mid.$gONE", 4000), theirs(k, "mid.$gOLD", 2500)), nil
	}}
	said, c, b := asksHere(t, a)
	before := len(said.events(t, "chat"))
	b.sentHere(group, "mid.$gSENT", 4500)

	c.take(row(group, 5000, 2), false)
	c.take(row(group, 5000, 2), false)
	until(t, "the messages said", func() bool { return len(said.events(t, "message")) == 2 && idle(c) })
	if got := a.all(); !slices.Equal(got, []string{idString(group) + " "}) {
		t.Fatalf("asked: %q", got)
	}
	// Oldest first, each as any other message, and neither the one from before nor the one sent from here.
	msgs := said.events(t, "message")
	if got := idsOf(msgs); !slices.Equal(got, []string{"mid.$gONE", "mid.$gTWO"}) {
		t.Fatalf("said: %v", got)
	}
	if got := asJSON(t, msgs[0]); got != `{"chat":"7000000000000001","ev":"message","from":"100000000000002","group":true,"id":"mid.$gONE","media":[],"mine":false,"name":"Ada Lovelace","text":"mid.$gONE","ts":4000}` {
		t.Fatalf("message: %s", got)
	}
	// The chat comes last, with the count the row gave: the app has counted both messages on top of it.
	last := said.events(t, "message", "chat")
	if chats := said.events(t, "chat"); len(chats) != before+3 || last[len(last)-1]["ev"] != "chat" || last[len(last)-1]["unread"] != 2.0 {
		t.Fatalf("chat: %v", last)
	}

	// One of them comes by itself after all, and the row again: nothing is said twice, or asked.
	c.take(&table.LSTable{LSInsertMessage: []*table.LSInsertMessage{theirs(group, "mid.$gTWO", 5000)}}, false)
	c.take(row(group, 5000, 2), false)
	time.Sleep(60 * time.Millisecond)
	if len(said.events(t, "message")) != 2 || len(a.all()) != 1 {
		t.Fatalf("again: %v, asked %q", idsOf(said.events(t, "message")), a.all())
	}
}

func TestNothingIsAskedForWithoutNeed(t *testing.T) {
	a := &asking{give: func(int64, string) (*table.UpsertMessages, error) { return nil, errors.New("asked") }}
	said, c, b := asksHere(t, a)
	// The page's own rows, loaded again: what came meanwhile is in the chats and their history.
	c.take(row(group, 9000, 1), true)
	b.pageRead(0)
	c.take(row(group, 9000, 1), false)
	time.Sleep(60 * time.Millisecond)
	if len(a.all()) != 0 {
		t.Fatalf("asked for what the page listed: %q", a.all())
	}
	// A message with its chat's row, in either order: it came by itself.
	both := row(group, 9500, 1)
	both.LSInsertMessage = []*table.LSInsertMessage{theirs(group, "mid.$gA", 9500)}
	c.take(both, false)
	c.take(row(group, 9600, 2), false)
	c.take(&table.LSTable{LSInsertMessage: []*table.LSInsertMessage{theirs(group, "mid.$gB", 9600)}}, false)
	// An older chat the page did not list; a folder; an encrypted chat, whose messages come another way.
	c.take(row(77, 2900, 0), false)
	c.take(&table.LSTable{LSDeleteThenInsertThread: []*table.LSDeleteThenInsertThread{
		{ThreadKey: 5, ThreadType: table.FOLDER, FolderName: "inbox", LastActivityTimestampMs: 9900},
		{ThreadKey: 78, ThreadType: table.GROUP_THREAD, FolderName: "spam", LastActivityTimestampMs: 9900},
		{ThreadKey: grace, ThreadType: table.ENCRYPTED_OVER_WA_ONE_TO_ONE, FolderName: "e2ee_cutover", LastActivityTimestampMs: 9900},
	}}, false)
	time.Sleep(60 * time.Millisecond)
	if len(a.all()) != 0 || !slices.Equal(idsOf(said.events(t, "message")), []string{"mid.$gA", "mid.$gB"}) {
		t.Fatalf("asked %q, said %v", a.all(), idsOf(said.events(t, "message")))
	}
	// A stretch Messenger sends with the row is used as it is.
	with := row(group, 9800, 3)
	with.LSInsertNewMessageRange = []*table.LSInsertNewMessageRange{{ThreadKey: group, MinTimestampMs: 9600, MaxTimestampMs: 9800, HasMoreBefore: true}}
	with.LSUpsertMessage = []*table.LSUpsertMessage{
		{ThreadKey: group, MessageId: "mid.$gC", SenderId: ada, TimestampMs: 9800, Text: "c"},
		{ThreadKey: group, MessageId: "mid.$gB", SenderId: ada, TimestampMs: 9600, Text: "b"},
	}
	c.take(with, false)
	until(t, "the message sent with the row", func() bool { return len(said.events(t, "message")) == 3 && idle(c) })
	if got := idsOf(said.events(t, "message")); got[2] != "mid.$gC" || len(a.all()) != 0 {
		t.Fatalf("said %v, asked %q", got, a.all())
	}
}

func TestAskingGoesBackOnlyAsFarAsNeeded(t *testing.T) {
	a := &asking{give: func(k int64, before string) (*table.UpsertMessages, error) {
		// Each stretch is two messages, a hundred apart, back from 6000.
		at := int64(6000)
		if before != "" {
			_, _ = fmt.Sscanf(before, "mid.$g%d", &at)
			at -= 100
		}
		return stretch(true, theirs(k, fmt.Sprintf("mid.$g%d", at), at), theirs(k, fmt.Sprintf("mid.$g%d", at-100), at-100)), nil
	}}
	said, c, _ := asksHere(t, a)
	// The app has been told as far as 5750: two stretches reach it.
	c.take(&table.LSTable{LSInsertMessage: []*table.LSInsertMessage{theirs(group, "mid.$gX", 5750)}}, false)
	c.take(row(group, 6000, 0), false)
	until(t, "the messages since", func() bool { return len(said.events(t, "message")) > 1 && idle(c) })
	if got := a.all(); !slices.Equal(got, []string{idString(group) + " ", idString(group) + " mid.$g5900"}) {
		t.Fatalf("asked: %q", got)
	}
	// 5700 is older than the last one the app was told of, but not one it had: it was missed before it.
	if got := idsOf(said.events(t, "message")); !slices.Equal(got, []string{"mid.$gX", "mid.$g5700", "mid.$g5800", "mid.$g5900", "mid.$g6000"}) {
		t.Fatalf("said: %v", got)
	}
	// A chat much further behind: a few stretches, and no more.
	c.take(row(78, 6000, 0), false)
	until(t, "the other chat's", func() bool { return len(a.all()) >= 2+movedStretches && idle(c) })
	if got := len(a.all()); got != 2+movedStretches {
		t.Fatalf("asked %d times: %q", got, a.all())
	}
}

func TestAskingIsHeldBack(t *testing.T) {
	a := &asking{give: func(k int64, _ string) (*table.UpsertMessages, error) {
		return stretch(false, theirs(k, fmt.Sprintf("mid.$g%d", k), 5000)), nil
	}}
	said, c, _ := asksHere(t, a)
	// Many chats at once, each told of over and over.
	for range 5 {
		for k := int64(100); k < 112; k++ {
			go c.take(row(k, 5000, 1), false)
		}
	}
	until(t, "every chat's message", func() bool { return len(said.events(t, "message")) == 12 && idle(c) })
	a.mu.Lock()
	asked, most, twice := len(a.asked), a.most, a.twice
	a.mu.Unlock()
	if asked != 12 || most > 2 || twice {
		t.Fatalf("asked %d times, %d at once, twice at once for a chat: %v", asked, most, twice)
	}

	// Messenger gives no answer: a few tries, then the chat's next row begins again.
	a.mu.Lock()
	give := a.give
	a.asked, a.give = nil, func(int64, string) (*table.UpsertMessages, error) { return nil, errors.New("no answer") }
	a.mu.Unlock()
	c.take(row(100, 6000, 1), false)
	until(t, "the tries", func() bool { return len(a.all()) == movedTries && idle(c) })
	time.Sleep(60 * time.Millisecond)
	if len(a.all()) != movedTries || len(said.events(t, "message")) != 12 {
		t.Fatalf("tried: %q", a.all())
	}
	a.mu.Lock()
	a.give = func(k int64, before string) (*table.UpsertMessages, error) {
		up, err := give(k, before)
		up.Messages[0].MessageId, up.Messages[0].TimestampMs = "mid.$gLATE", 6000
		return up, err
	}
	a.mu.Unlock()
	c.take(row(100, 6000, 1), false)
	until(t, "the late one", func() bool { return len(said.events(t, "message")) == 13 && idle(c) })
}
