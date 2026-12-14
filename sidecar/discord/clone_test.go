package main

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/bwmarrin/discordgo"
)

// The Discord cloner's ops (clone.go), against the stand-in for Discord (main_test.go).

// layoutOf asks clone_layout of [team] and reads its answer back as the app would.
func layoutOf(t *testing.T, team string) layoutOut {
	t.Helper()
	res, err := do(request{ID: 5, Op: "clone_layout", Team: team})
	if err != nil {
		t.Fatal(err)
	}
	var out layoutOut
	if err := json.Unmarshal([]byte(encode(t, res)), &out); err != nil {
		t.Fatal(err)
	}
	return out
}

func TestCloneLayout(t *testing.T) {
	h := setup(t)
	h.signIn()
	g := h.f.guilds[serverID]
	g.Roles = append(g.Roles, &discordgo.Role{ID: idAt(t0 - 2.7e9), Name: "Bot", Position: 2, Managed: true, Permissions: discordgo.PermissionSendMessages, Color: 0x5865f2})
	g.Roles[0].Permissions = discordgo.PermissionViewChannel | discordgo.PermissionSendMessages | discordgo.PermissionVoiceConnect
	g.Description = "We read books"

	l := layoutOf(t, serverID)
	if l.ID != serverID || l.Name != "Book Club" || l.Description != "We read books" || l.Owner != annID || !strings.HasPrefix(l.Icon, "https://cdn.discordapp.com/icons/"+serverID+"/bc1.png") {
		t.Fatalf("server: %+v", l)
	}
	var roles []string
	for _, r := range l.Roles {
		roles = append(roles, r.Name)
	}
	if strings.Join(roles, ",") != "Mods,Bot,Readers,@everyone" {
		t.Fatalf("roles, highest first: %v", roles)
	}
	if l.Roles[0].Permissions != "8" || !l.Roles[0].Hoist || !l.Roles[1].Managed || l.Roles[1].Color != 0x5865f2 || !l.Roles[3].Everyone || l.Roles[3].Permissions != "1051648" {
		t.Fatalf("role fields: %+v", l.Roles)
	}

	by := map[string]layoutChannel{}
	var order []string
	for _, c := range l.Channels {
		by[c.ID] = c
		order = append(order, c.Type+":"+c.Name)
	}
	// The category first, then every channel by its place, then the threads (open and archived alike, as known).
	if order[0] != "category:Clubs" || !strings.HasPrefix(order[len(order)-1], "thread:") {
		t.Fatalf("order: %v", order)
	}
	if c := by[chanID]; c.Type != "text" || c.Chat != chatID(serverID, chanID) || c.Topic != "say hi" || !c.Visible || c.Private || c.Parent != "" {
		t.Fatalf("general: %+v", c)
	}
	if c := by[modsID]; !c.Private || c.Parent != catID || len(c.Overwrites) != 1 || c.Overwrites[0] != (overwriteOut{ID: serverID, Type: "role", Allow: "0", Deny: "1024"}) {
		t.Fatalf("mods: %+v", c)
	}
	if c := by[secretID]; c.Visible {
		t.Fatalf("a channel the person can't see is said to be seen: %+v", c)
	}
	if by[voiceID].Type != "voice" || by[newsID].Type != "announce" || by[forumID].Type != "forum" || by[catID].Chat != "" {
		t.Fatalf("kinds: %+v %+v %+v %+v", by[voiceID], by[newsID], by[forumID], by[catID])
	}
	if c := by[threadID]; c.Type != "thread" || c.Parent != chanID || c.Archived {
		t.Fatalf("thread: %+v", c)
	}
	if c := by[idAt(t0-2.95e9)]; !c.Archived {
		t.Fatalf("archived thread: %+v", c)
	}

	if _, err := do(request{ID: 6, Op: "clone_layout"}); err == nil {
		t.Fatal("a layout with no server named")
	}
	if _, err := do(request{ID: 7, Op: "clone_layout", Team: "123"}); err == nil {
		t.Fatal("a layout of a server the person is not in")
	}
}

// pageOf asks one page of clone_messages.
func pageOf(t *testing.T, r request) (msgs []archivedOut, more bool, next string) {
	t.Helper()
	r.ID, r.Op = 9, "clone_messages"
	res, err := do(r)
	if err != nil {
		t.Fatal(err)
	}
	var out struct {
		Messages []archivedOut `json:"messages"`
		More     bool          `json:"more"`
		Next     string        `json:"next"`
	}
	if err := json.Unmarshal([]byte(encode(t, res)), &out); err != nil {
		t.Fatal(err)
	}
	return out.Messages, out.More, out.Next
}

func TestCloneMessagesPagesBetweenTwoTimes(t *testing.T) {
	h := setup(t)
	clonePace = 0
	t.Cleanup(func() { clonePace = 400 * time.Millisecond })
	h.signIn()
	// 250 messages a second apart, newest first as Discord gives them, with a pin note among them.
	var all []*discordgo.Message
	for i := 249; i >= 0; i-- {
		m := &discordgo.Message{ID: idAt(t0 + int64(i)*1000), ChannelID: chanID, GuildID: serverID, Author: ann, Content: "n" + time.UnixMilli(int64(i)).UTC().Format("05"), Timestamp: time.UnixMilli(t0 + int64(i)*1000)}
		if i == 120 {
			m.Type = discordgo.MessageTypeChannelPinnedMessage
		}
		all = append(all, m)
	}
	h.f.messages[chanID] = all
	chat := chatID(serverID, chanID)

	first, more, next := pageOf(t, request{Chat: chat, AfterTS: t0 + 50_000, BeforeTS: t0 + 200_500})
	if len(first) != 99 || !more || next != idAt(t0+101_000) {
		t.Fatalf("first page: %d %v %s", len(first), more, next)
	}
	if first[0].ID != idAt(t0+101_000) || first[len(first)-1].ID != idAt(t0+200_000) {
		t.Fatalf("not oldest first: %s .. %s", first[0].ID, first[len(first)-1].ID)
	}
	second, more, next := pageOf(t, request{Chat: chat, AfterTS: t0 + 50_000, Before: next})
	if len(second) != 51 || more || next != "" || second[0].ID != idAt(t0+50_000) || second[50].ID != idAt(t0+100_000) {
		t.Fatalf("second page: %d %v %q", len(second), more, next)
	}
	if !h.f.called("messages " + chat + " 100 " + snowflakeAt(t0+200_500)) {
		t.Fatalf("the first page did not start at the end of the range: %v", h.f.calls)
	}
	// No range at all: from the newest.
	newest, more, _ := pageOf(t, request{Chat: chat})
	if len(newest) != 100 || !more || newest[99].ID != idAt(t0+249_000) {
		t.Fatalf("newest: %d %v", len(newest), more)
	}

	if _, err := do(request{ID: 10, Op: "clone_messages", Chat: dmID}); err == nil || !strings.Contains(err.Error(), "server") {
		t.Fatalf("a direct message cloned: %v", err)
	}
	if _, err := do(request{ID: 11, Op: "clone_messages", Chat: chat, Before: "nope"}); err == nil {
		t.Fatal("a cursor that is no message id")
	}
}

func TestCloneMessageCarriesWhatAnArchiveKeeps(t *testing.T) {
	h := setup(t)
	clonePace = 0
	t.Cleanup(func() { clonePace = 400 * time.Millisecond })
	h.signIn()
	edited := time.UnixMilli(t0 + 9000)
	bot := &discordgo.User{ID: benID, Username: "ben", Discriminator: "4321", Bot: true}
	h.f.messages[chanID] = []*discordgo.Message{
		{ID: msg2, ChannelID: chanID, GuildID: serverID, Author: ann, Member: &discordgo.Member{Nick: "Annie"}, Content: "**yes** <@" + benID + ">", Mentions: []*discordgo.User{bot},
			Timestamp: time.UnixMilli(t0 + 2000), EditedTimestamp: &edited, Pinned: true, Type: discordgo.MessageTypeReply,
			MessageReference:  &discordgo.MessageReference{MessageID: msg1},
			ReferencedMessage: &discordgo.Message{ID: msg1, Author: bot, Content: "ready?"},
			Reactions:         []*discordgo.MessageReactions{{Count: 3, Emoji: &discordgo.Emoji{Name: "👍"}}, {Count: 1, Emoji: &discordgo.Emoji{ID: "61", Name: "wave"}}},
			Attachments:       []*discordgo.MessageAttachment{{ID: "88", URL: "https://cdn.discordapp.com/attachments/1/88/map.png?ex=1", Filename: "map.png", ContentType: "image/png", Size: 2048, Width: 640, Height: 480}}},
		{ID: msg1, ChannelID: chanID, GuildID: serverID, Author: bot, Content: "ready?", Timestamp: time.UnixMilli(t0 + 1000)},
	}
	msgs, more, _ := pageOf(t, request{Chat: chatID(serverID, chanID)})
	if len(msgs) != 2 || more {
		t.Fatalf("page: %d %v", len(msgs), more)
	}
	if a := msgs[0].Author; a.ID != benID || !a.Bot || a.Handle != "ben#4321" || a.Avatar != "" {
		t.Fatalf("a bot's message: %+v", a)
	}
	m := msgs[1]
	if m.Author != (archivedAuthor{ID: annID, Name: "Annie", Handle: "ann", Avatar: "https://cdn.discordapp.com/avatars/" + annID + "/a1b2.png?size=128"}) {
		t.Fatalf("author: %+v", m.Author)
	}
	if m.TS != t0+2000 || m.Edited != t0+9000 || !m.Pinned || m.Text != "**yes** @ben" {
		t.Fatalf("message: %+v", m)
	}
	if m.ReplyTo != msg1 || m.Reply == nil || m.Reply.Text != "ready?" || m.Reply.From != benID {
		t.Fatalf("reply: %+v %+v", m.ReplyTo, m.Reply)
	}
	if len(m.Reactions) != 2 || m.Reactions[0] != (archivedReaction{"👍", 3}) || m.Reactions[1] != (archivedReaction{":wave:", 1}) {
		t.Fatalf("reactions: %+v", m.Reactions)
	}
	if len(m.Attachments) != 1 || m.Attachments[0].Name != "map.png" || m.Attachments[0].Size != 2048 || m.Attachments[0].Width != 640 || m.Attachments[0].Pointer.Attachment != "88" || m.Attachments[0].Pointer.Message != msg2 {
		t.Fatalf("attachments: %+v", m.Attachments)
	}
}

func TestCloneWaitSaysDiscordsRateLimit(t *testing.T) {
	h := setup(t)
	h.signIn()
	// As discordgo says it while it waits out a 429 (restapi.go: the RateLimit event, then it sleeps RetryAfter).
	h.f.handler(&discordgo.RateLimit{TooManyRequests: &discordgo.TooManyRequests{RetryAfter: 1500 * time.Millisecond}, URL: "https://discord.com/api/v9/channels/" + chanID + "/messages?limit=100"})
	e := h.waitFor("clone_wait", nil)
	if e["seconds"] != 1.5 || e["channel"] != chanID {
		t.Fatalf("clone_wait: %v", e)
	}
	cloneWait(&discordgo.RateLimit{URL: "x"})
	if len(h.events("clone_wait")) != 1 {
		t.Fatal("a rate limit with no wait was said")
	}
}

// The permission bits the app maps (lib/discord_clone/mapping.dart) are Discord's, as its documentation lists them
// (discord.com/developers/docs/topics/permissions) and discordgo names them.
func TestPermissionBitsAreDiscords(t *testing.T) {
	for name, c := range map[string][2]int64{
		"CREATE_INSTANT_INVITE": {discordgo.PermissionCreateInstantInvite, 1 << 0},
		"ADMINISTRATOR":         {discordgo.PermissionAdministrator, 1 << 3},
		"MANAGE_CHANNELS":       {discordgo.PermissionManageChannels, 1 << 4},
		"MANAGE_GUILD":          {discordgo.PermissionManageGuild, 1 << 5},
		"VIEW_CHANNEL":          {discordgo.PermissionViewChannel, 1 << 10},
		"SEND_MESSAGES":         {discordgo.PermissionSendMessages, 1 << 11},
		"ATTACH_FILES":          {discordgo.PermissionAttachFiles, 1 << 15},
		"CONNECT":               {discordgo.PermissionVoiceConnect, 1 << 20},
		"SPEAK":                 {discordgo.PermissionVoiceSpeak, 1 << 21},
		"MANAGE_ROLES":          {discordgo.PermissionManageRoles, 1 << 28},
	} {
		if c[0] != c[1] {
			t.Errorf("%s is %d in discordgo, %d in Discord's documentation", name, c[0], c[1])
		}
	}
	if snowflakeAt(t0) != idAt(t0) || snowflakeAt(0) != "0" {
		t.Fatalf("snowflakeAt: %s %s", snowflakeAt(t0), idAt(t0))
	}
}
