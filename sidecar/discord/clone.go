package main

// The Discord cloner's side of the helper (Matt, 2026-12-13: "add a 'discord cloner' plugin as well that allows us to
// quickly clone a discord into uplink and port over all messages within a selected time range, setup the same roles
// and permissions etc"). Two ops, both read-only, both of a server the person is in:
//
//   - clone_layout: the server as it is laid out: its name and picture, its roles with their colours, places and
//     permission bits, and its categories, channels and open threads with their kinds, places, topics and
//     permission overwrites. Uplink maps these to a circle (lib/discord_clone/mapping.dart).
//   - clone_messages: one page of a channel's messages between two times, newest first in Discord's paging, given
//     oldest first, with all an archive keeps of each: its author, time, words, files, the message it answers, when
//     it was edited, its reactions with their counts, and whether it is pinned.
//
// Discord's rate limits: discordgo waits out a 429 by itself (Retry-After) and says so with a RateLimit event, which
// is passed on as `clone_wait` so the app can say why a channel stalls. Besides that each page waits [clonePace]
// first, as a person scrolling back would not ask faster.

import (
	"cmp"
	"context"
	"errors"
	"regexp"
	"slices"
	"strconv"
	"time"

	"github.com/bwmarrin/discordgo"
)

var (
	// clonePace is the wait before each page of clone_messages; the tests set it to nothing.
	clonePace = 400 * time.Millisecond
	// clonePage is how many messages a page of clone_messages asks Discord for: the most it gives at once.
	clonePage = 100
)

// discordEpoch is the first moment of Discord's ids, in ms since 1970.
const discordEpoch = 1420070400000

// snowflakeAt is the smallest id Discord could give at [ms]: paging "before" it starts from that moment.
func snowflakeAt(ms int64) string {
	if ms <= discordEpoch {
		return "0"
	}
	return strconv.FormatInt((ms-discordEpoch)<<22, 10)
}

// --- the layout -----------------------------------------------------------------------------------------------------

// roleOut is one of a server's roles. Permissions is Discord's bit field as a decimal string, as Discord writes it,
// so no reader loses its high bits. Everyone is the server's @everyone (its id is the server's); Managed a role
// Discord gives by itself (a bot's, a booster's, an integration's).
type roleOut struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Color       int    `json:"color"`
	Position    int    `json:"position"`
	Permissions string `json:"permissions"`
	Hoist       bool   `json:"hoist"`
	Managed     bool   `json:"managed"`
	Everyone    bool   `json:"everyone"`
}

// overwriteOut is one of a channel's permission overwrites: for a role (its id; the server's for @everyone) or one
// member, what it allows and denies, as bit fields in decimal strings.
type overwriteOut struct {
	ID    string `json:"id"`
	Type  string `json:"type"`
	Allow string `json:"allow"`
	Deny  string `json:"deny"`
}

// layoutChannel is a category, a channel or an open thread of a server.
type layoutChannel struct {
	ID string `json:"id"`
	// Chat is the chat id clone_messages takes ("guild:<server>:<channel>"); "" for a category.
	Chat string `json:"chat"`
	Name string `json:"name"`
	// Type is one of category, text, announce, forum, media, voice, stage, thread, other; RawType Discord's number.
	Type     string `json:"type"`
	RawType  int    `json:"raw_type"`
	Position int    `json:"position"`
	// Parent is a channel's category, or a thread's channel; "" for none.
	Parent     string         `json:"parent"`
	Topic      string         `json:"topic"`
	NSFW       bool           `json:"nsfw"`
	Overwrites []overwriteOut `json:"overwrites"`
	// Visible is whether the person may see it (as servers.go works it out; true where that can't be).
	Visible bool `json:"visible"`
	// Private is closed to @everyone (its @everyone overwrite denies seeing it).
	Private  bool `json:"private"`
	Archived bool `json:"archived"`
}

// layoutOut answers clone_layout.
type layoutOut struct {
	ID          string          `json:"id"`
	Name        string          `json:"name"`
	Icon        string          `json:"icon"`
	Description string          `json:"description"`
	Owner       string          `json:"owner"`
	Roles       []roleOut       `json:"roles"`
	Channels    []layoutChannel `json:"channels"`
}

// channelKind is a channel's type as clone_layout says it.
func channelKind(t discordgo.ChannelType) string {
	switch t {
	case discordgo.ChannelTypeGuildCategory:
		return "category"
	case discordgo.ChannelTypeGuildText:
		return "text"
	case discordgo.ChannelTypeGuildNews:
		return "announce"
	case discordgo.ChannelTypeGuildForum:
		return "forum"
	case discordgo.ChannelTypeGuildMedia:
		return "media"
	case discordgo.ChannelTypeGuildVoice:
		return "voice"
	case discordgo.ChannelTypeGuildStageVoice:
		return "stage"
	case discordgo.ChannelTypeGuildNewsThread, discordgo.ChannelTypeGuildPublicThread, discordgo.ChannelTypeGuildPrivateThread:
		return "thread"
	}
	return "other"
}

func bits(v int64) string { return strconv.FormatInt(v, 10) }

// layoutChannelOf is [ch] of server [guild] as clone_layout gives it.
func (a *account) layoutChannelOf(guild string, ch *discordgo.Channel) layoutChannel {
	out := layoutChannel{
		ID:         ch.ID,
		Name:       ch.Name,
		Type:       channelKind(ch.Type),
		RawType:    int(ch.Type),
		Position:   ch.Position,
		Parent:     ch.ParentID,
		Topic:      ch.Topic,
		NSFW:       ch.NSFW,
		Overwrites: []overwriteOut{},
		Private:    hiddenFromEveryone(guild, ch),
		Visible:    ch.Type == discordgo.ChannelTypeGuildCategory || a.canSee(ch),
	}
	if ch.Type != discordgo.ChannelTypeGuildCategory {
		out.Chat = chatID(guild, ch.ID)
	}
	if ch.ThreadMetadata != nil {
		out.Archived = ch.ThreadMetadata.Archived
	}
	for _, o := range ch.PermissionOverwrites {
		if o == nil {
			continue
		}
		kind := "role"
		if o.Type == discordgo.PermissionOverwriteTypeMember {
			kind = "member"
		}
		out.Overwrites = append(out.Overwrites, overwriteOut{ID: o.ID, Type: kind, Allow: bits(o.Allow), Deny: bits(o.Deny)})
	}
	return out
}

// cloneLayout answers clone_layout: server [team] as it is laid out, its roles highest first and its channels in
// Discord's order (categories by place, then channels by place, then threads), as READY and the events since said it.
func (a *account) cloneLayout(team string) (any, error) {
	if team == "" {
		return nil, errors.New("no Discord server was named")
	}
	g, err := a.server(team)
	if err != nil {
		return nil, err
	}
	out := layoutOut{ID: g.ID, Name: g.Name, Description: g.Description, Owner: g.OwnerID, Roles: []roleOut{}, Channels: []layoutChannel{}}
	if pic := guildIcon(g); pic.URL != "" {
		out.Icon = pic.URL
	}
	for _, r := range g.Roles {
		if r == nil {
			continue
		}
		out.Roles = append(out.Roles, roleOut{ID: r.ID, Name: r.Name, Color: r.Color, Position: r.Position, Permissions: bits(r.Permissions), Hoist: r.Hoist, Managed: r.Managed, Everyone: r.ID == g.ID})
	}
	// Highest first, as Discord's role list shows them; ids settle a tie, as Discord's do.
	slices.SortStableFunc(out.Roles, func(x, y roleOut) int {
		return cmp.Or(cmp.Compare(y.Position, x.Position), cmp.Compare(len(x.ID), len(y.ID)), cmp.Compare(x.ID, y.ID))
	})
	for _, ch := range g.Channels {
		if ch != nil {
			out.Channels = append(out.Channels, a.layoutChannelOf(g.ID, ch))
		}
	}
	for _, ch := range g.Threads {
		if ch != nil {
			out.Channels = append(out.Channels, a.layoutChannelOf(g.ID, ch))
		}
	}
	rank := func(c layoutChannel) int {
		switch c.Type {
		case "category":
			return 0
		case "thread":
			return 2
		}
		return 1
	}
	slices.SortStableFunc(out.Channels, func(x, y layoutChannel) int {
		return cmp.Or(cmp.Compare(rank(x), rank(y)), cmp.Compare(x.Position, y.Position), cmp.Compare(len(x.ID), len(y.ID)), cmp.Compare(x.ID, y.ID))
	})
	return out, nil
}

// --- the messages ---------------------------------------------------------------------------------------------------

// archivedAuthor is who wrote an archived message: Avatar is their picture's address on Discord's servers ("" for
// Discord's default picture), which `download` fetches.
type archivedAuthor struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Handle string `json:"handle"`
	Avatar string `json:"avatar"`
	Bot    bool   `json:"bot"`
}

// archivedReaction is one emoji under a message and how many gave it.
type archivedReaction struct {
	Emoji string `json:"emoji"`
	Count int    `json:"count"`
}

// archivedOut is one message as clone_messages gives it. Edited is when its words last changed (ms; 0 for never),
// ReplyTo the id of the message it answers, Reply what Discord sent of that one. Attachments are its files and
// stickers as `message` gives them (each with the pointer `download` takes).
type archivedOut struct {
	ID          string             `json:"id"`
	TS          int64              `json:"ts"`
	Author      archivedAuthor     `json:"author"`
	Text        string             `json:"text"`
	Edited      int64              `json:"edited,omitempty"`
	ReplyTo     string             `json:"reply_to,omitempty"`
	Reply       *quoteOut          `json:"reply,omitempty"`
	Attachments []mediaOut         `json:"attachments"`
	Reactions   []archivedReaction `json:"reactions,omitempty"`
	Pinned      bool               `json:"pinned,omitempty"`
	Cards       []cardOut          `json:"cards,omitempty"`
}

// archivedOf is [m], of [chat], as clone_messages gives it.
func archivedOf(chat string, m *discordgo.Message) archivedOut {
	out := archivedOut{ID: m.ID, Text: messageText(m), Attachments: mediaOf(chat, m), Cards: cardsOf(m), Pinned: m.Pinned}
	out.TS = snowflakeMS(m.ID)
	if !m.Timestamp.IsZero() {
		out.TS = m.Timestamp.UnixMilli()
	}
	if m.EditedTimestamp != nil && !m.EditedTimestamp.IsZero() {
		out.Edited = m.EditedTimestamp.UnixMilli()
	}
	if m.Author != nil {
		who := personOf(m.Author, m.Member)
		out.Author = archivedAuthor{ID: who.ID, Name: who.Name, Handle: who.Handle, Avatar: userIcon(who).URL, Bot: m.Author.Bot}
	}
	if ref := m.MessageReference; ref != nil && ref.Type == discordgo.MessageReferenceTypeDefault && ref.MessageID != "" {
		out.ReplyTo = ref.MessageID
		if q := m.ReferencedMessage; q != nil {
			out.Reply = quoteOf(chat, q)
			out.Reply.ID = ref.MessageID
		}
	}
	for _, r := range m.Reactions {
		if r != nil && r.Emoji != nil && r.Count > 0 {
			out.Reactions = append(out.Reactions, archivedReaction{Emoji: emojiText(*r.Emoji), Count: r.Count})
		}
	}
	return out
}

// cloneMessages answers clone_messages: one page of server channel [r.Chat]'s messages older than [r.Before] (a
// message id: where the last page ended), or than [r.BeforeTS] (ms) on the first page, or the newest; none older than
// [r.AfterTS] (ms; 0 for no limit). `more` says whether to ask again with `next` as `before`. Discord's own notes (a
// pin, someone joined) are left out, as `history` leaves them.
func (a *account) cloneMessages(ctx context.Context, r request) (any, error) {
	c, err := parseChat(r.Chat)
	if err != nil {
		return nil, err
	}
	if c.Guild == "" {
		return nil, errors.New("only a server's channels are cloned")
	}
	if a.leftOut(c.Guild) {
		return nil, errors.New("that server is left out of Uplink")
	}
	cursor := r.Before
	if cursor == "" && r.BeforeTS > 0 {
		cursor = snowflakeAt(r.BeforeTS)
	}
	if cursor != "" && !snowflake(cursor) {
		return nil, errors.New("that is not a Discord message")
	}
	if clonePace > 0 {
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(clonePace):
		}
	}
	msgs, err := a.cli.Messages(ctx, c, clonePage, cursor, "")
	if err != nil {
		return nil, err
	}
	list := []archivedOut{}
	next, started := "", false
	for _, m := range msgs {
		if m == nil {
			continue
		}
		if next == "" || newer(next, m.ID) {
			next = m.ID
		}
		ts := snowflakeMS(m.ID)
		if !m.Timestamp.IsZero() {
			ts = m.Timestamp.UnixMilli()
		}
		if r.AfterTS > 0 && ts < r.AfterTS {
			started = true
			continue
		}
		if shown(m) {
			list = append(list, archivedOf(c.id(), m))
		}
	}
	slices.SortStableFunc(list, func(x, y archivedOut) int {
		switch {
		case newer(y.ID, x.ID):
			return -1
		case newer(x.ID, y.ID):
			return 1
		}
		return 0
	})
	more := len(msgs) == clonePage && !started && next != ""
	if !more {
		next = ""
	}
	return map[string]any{"messages": list, "more": more, "next": next}, nil
}

// --- Discord's rate limits ------------------------------------------------------------------------------------------

// channelInURL finds the channel a request of Discord's API was about: /channels/<id>/…
var channelInURL = regexp.MustCompile(`/channels/([0-9]+)`)

// cloneWait says that Discord asked for a wait ([rl], a 429 the library is waiting out before it asks again): how
// long, and which channel's request it was where the address says.
func cloneWait(rl *discordgo.RateLimit) {
	if rl == nil || rl.TooManyRequests == nil {
		return
	}
	fields := map[string]any{"seconds": rl.RetryAfter.Seconds()}
	if m := channelInURL.FindStringSubmatch(rl.URL); m != nil {
		fields["channel"] = m[1]
	}
	event("clone_wait", fields)
}
