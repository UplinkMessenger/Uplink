package main

// Thread actions are explicit user requests. Neither a directory lookup nor
// opening a message joins, unarchives, or sends anything to a thread.

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/bwmarrin/discordgo"
)

type threadClient interface {
	StartThread(context.Context, string, string, string, bool) (*discordgo.Channel, error)
	FetchThread(context.Context, string) (*discordgo.Channel, error)
	ReopenThread(context.Context, string) (*discordgo.Channel, error)
	CacheThread(*discordgo.Channel) error
	ArchivedThreads(context.Context, string, bool, string) (*discordgo.ThreadsList, error)
}

func (c *discordClient) StartThread(ctx context.Context, parent, message, name string, private bool) (*discordgo.Channel, error) {
	data := &discordgo.ThreadStart{Name: name}
	if private && message != "" {
		return nil, errThreadAccess
	}
	if message != "" {
		return c.s.MessageThreadStartComplex(parent, message, data, discordgo.WithContext(ctx))
	}
	// Always supply the visibility explicitly, independent of Discord's default.
	data.Type = discordgo.ChannelTypeGuildPublicThread
	if private {
		data.Type = discordgo.ChannelTypeGuildPrivateThread
	}
	ch, err := c.s.ThreadStartComplex(parent, data, discordgo.WithContext(ctx))
	if err == nil && private && ch != nil && ch.Type == discordgo.ChannelTypeGuildPrivateThread && ch.Member == nil {
		// Discord omits the creator's member on some create responses.
		return c.FetchThread(ctx, ch.ID)
	}
	return ch, err
}

func (c *discordClient) FetchThread(ctx context.Context, id string) (*discordgo.Channel, error) {
	ch, err := c.s.Channel(id, discordgo.WithContext(ctx))
	if err == nil && ch != nil && ch.Type == discordgo.ChannelTypeGuildPrivateThread && ch.Member == nil {
		me := c.Me()
		if me == nil {
			return nil, errThreadAccess
		}
		ch.Member, err = c.s.ThreadMember(id, me.ID, false, discordgo.WithContext(ctx))
	}
	return ch, err
}

func (c *discordClient) ReopenThread(ctx context.Context, id string) (*discordgo.Channel, error) {
	archived := false
	return c.s.ChannelEdit(id, &discordgo.ChannelEdit{Archived: &archived}, discordgo.WithContext(ctx))
}

func (c *discordClient) CacheThread(ch *discordgo.Channel) error {
	// Keep the response snapshot separate from gateway updates to the cached channel.
	cached := *ch
	return c.s.State.ChannelAdd(&cached)
}

func (c *discordClient) ArchivedThreads(ctx context.Context, parent string, private bool, before string) (*discordgo.ThreadsList, error) {
	// The SDK serializes both cursors as whole-second timestamps. Public
	// archives need subsecond precision and joined private archives use IDs.
	endpoint := discordgo.EndpointChannelPublicArchivedThreads(parent)
	if private {
		endpoint = discordgo.EndpointChannelJoinedPrivateArchivedThreads(parent)
	}
	args := url.Values{"limit": {"25"}}
	if before != "" {
		args.Set("before", before)
	}
	b, err := c.s.RequestWithBucketID("GET", endpoint+"?"+args.Encode(), nil, endpoint, discordgo.WithContext(ctx))
	if err != nil {
		return nil, err
	}
	var page discordgo.ThreadsList
	if err = json.Unmarshal(b, &page); err != nil {
		return nil, err
	}
	return &page, nil
}

var errThreadAccess = errors.New("This thread or channel is unavailable, or you no longer have permission.")
var errThreadChanged = errors.New("The thread changed. Refresh the channel before trying again.")

func permits(p, required int64) bool {
	return p&discordgo.PermissionAdministrator != 0 || p&required == required
}

func mayStartThread(p int64, private bool) bool {
	create := int64(discordgo.PermissionCreatePublicThreads)
	if private {
		create = discordgo.PermissionCreatePrivateThreads
	}
	return permits(p, discordgo.PermissionViewChannel|create|discordgo.PermissionSendMessages)
}

func mayReopen(p int64, locked bool) bool {
	return permits(p, discordgo.PermissionViewChannel|discordgo.PermissionManageThreads) ||
		!locked && permits(p, discordgo.PermissionViewChannel|discordgo.PermissionSendMessagesInThreads)
}

// Bind every operation to the expected server, parent and signed-in account.
// Never fall back to the first server or to a DM.
func (a *account) threadParent(r request) (*discordgo.Channel, int64, error) {
	mu.Lock()
	active := acct == a && connected
	mu.Unlock()
	ref, err := parseChat(r.To)
	if err != nil || ref.Guild == "" || ref.Guild != r.Team || a.me == "" || a.me != r.Actor ||
		a.leftOut(r.Team) || a.cli.Guild(r.Team) == nil || !active {
		return nil, 0, errThreadAccess
	}
	parent := a.cli.Channel(ref.Channel)
	if parent == nil || parent.GuildID != ref.Guild || parent.ID != ref.Channel ||
		!(textChannel(parent) || parent.Type == discordgo.ChannelTypeGuildForum) {
		return nil, 0, errThreadAccess
	}
	p, ok := a.cli.Permissions(parent.ID)
	if !ok || !permits(p, discordgo.PermissionViewChannel) {
		return nil, 0, errThreadAccess
	}
	return parent, p, nil
}

func underParent(ch, parent *discordgo.Channel) bool {
	if !thread(ch) || !snowflake(ch.ID) || ch.GuildID != parent.GuildID || ch.ParentID != parent.ID {
		return false
	}
	switch ch.Type {
	case discordgo.ChannelTypeGuildPrivateThread:
		return parent.Type == discordgo.ChannelTypeGuildText
	case discordgo.ChannelTypeGuildNewsThread:
		return parent.Type == discordgo.ChannelTypeGuildNews
	default:
		return parent.Type == discordgo.ChannelTypeGuildText || parent.Type == discordgo.ChannelTypeGuildForum
	}
}

func (a *account) joinedPrivateThread(ch *discordgo.Channel) bool {
	member := ch.Member
	return member != nil && (member.ID == "" || member.ID == ch.ID) && (member.UserID == "" || member.UserID == a.me)
}

func (a *account) threadAction(ctx context.Context, r request) (any, error) {
	parent, p, err := a.threadParent(r)
	if err != nil {
		return nil, err
	}
	var ch *discordgo.Channel
	switch r.Op {
	case "archived_threads":
		return a.archivedThreads(ctx, r, parent, p)
	case "start_thread", "start_private_thread", "start_message_thread":
		private := r.Op == "start_private_thread"
		if !textChannel(parent) || !mayStartThread(p, private) || r.Private {
			return nil, errThreadAccess
		}
		name := strings.TrimSpace(r.Name)
		if name == "" || utf8.RuneCountInString(name) > 100 || strings.IndexFunc(name, unicode.IsControl) >= 0 {
			return nil, errors.New("Choose a thread name with 1 to 100 characters on one line.")
		}
		if r.Op == "start_message_thread" {
			if !snowflake(r.Target) || r.Target == "0" {
				return nil, errors.New("The original message is unavailable.")
			}
			if thread(a.cli.Channel(r.Target)) {
				return nil, errors.New("This message already has a thread. Check Threads & forums or Archived threads.")
			}
		} else if r.Target != "" || parent.Type != discordgo.ChannelTypeGuildText {
			return nil, errThreadAccess
		}
		ch, err = a.cli.StartThread(ctx, parent.ID, r.Target, name, private)
		if err != nil {
			return nil, err
		}
		if !underParent(ch, parent) || (ch.Type == discordgo.ChannelTypeGuildPrivateThread) != private || r.Target != "" && ch.ID != r.Target {
			return nil, errThreadChanged
		}
	case "reopen_thread":
		if !snowflake(r.Target) || !mayReopen(p, false) {
			return nil, errThreadAccess
		}
		// A directory row may have gone stale. Check the latest lock state and
		// membership before making a change, even if the local copy is open.
		original, err := a.cli.FetchThread(ctx, r.Target)
		if err != nil {
			return nil, err
		}
		if !underParent(original, parent) || original.ID != r.Target || original.ThreadMetadata == nil ||
			(original.Type == discordgo.ChannelTypeGuildPrivateThread && !a.joinedPrivateThread(original)) {
			return nil, errThreadAccess
		}
		ch = original
		if original.ThreadMetadata.Archived {
			_, p, err = a.threadParent(r)
			if err != nil || !mayReopen(p, original.ThreadMetadata.Locked) {
				return nil, errThreadAccess
			}
			ch, err = a.cli.ReopenThread(ctx, r.Target)
			if err != nil {
				return nil, err
			}
			if !underParent(ch, parent) || ch.ID != r.Target || ch.Type != original.Type {
				return nil, errThreadChanged
			}
			if ch.Member == nil {
				ch.Member = original.Member
			}
		}
	default:
		return nil, errThreadAccess
	}
	if _, _, err = a.threadParent(r); err != nil {
		return nil, err
	}
	if ch.ThreadMetadata == nil || ch.ThreadMetadata.Archived || !a.visibleThread(ch) ||
		ch.Type == discordgo.ChannelTypeGuildPrivateThread && !a.joinedPrivateThread(ch) {
		return nil, errThreadChanged
	}
	// The REST response can beat THREAD_CREATE / THREAD_UPDATE. Make the child
	// available for history and replies before returning its chat to Flutter.
	if err = a.cli.CacheThread(ch); err != nil {
		return nil, errThreadChanged
	}
	row := a.chatOfChannel(ctx, ch, false)
	seen.toldChat(row.ID)
	return a.serverChat(row, ch), nil
}

func threadEntry(ch *discordgo.Channel, p int64) map[string]any {
	archived := ch.ThreadMetadata != nil && ch.ThreadMetadata.Archived
	locked := ch.ThreadMetadata != nil && ch.ThreadMetadata.Locked
	return map[string]any{"kind": "thread", "id": ch.ID, "name": ch.Name, "parent": ch.ParentID,
		"private": ch.Type == discordgo.ChannelTypeGuildPrivateThread, "archived": archived,
		"locked": locked, "can_reopen": archived && mayReopen(p, locked)}
}

func (a *account) archivedThreads(ctx context.Context, r request, parent *discordgo.Channel, p int64) (any, error) {
	if !permits(p, discordgo.PermissionReadMessageHistory) || (r.Private && parent.Type != discordgo.ChannelTypeGuildText) {
		return nil, errThreadAccess
	}
	if r.Cursor != "" {
		_, badTime := time.Parse(time.RFC3339Nano, r.Cursor)
		if r.Private && !snowflake(r.Cursor) || !r.Private && badTime != nil {
			return nil, errors.New("Invalid archive cursor.")
		}
	}
	page, err := a.cli.ArchivedThreads(ctx, parent.ID, r.Private, r.Cursor)
	if err != nil {
		return nil, err
	}
	_, p, err = a.threadParent(r)
	if err != nil || page == nil || !permits(p, discordgo.PermissionReadMessageHistory) {
		return nil, errThreadAccess
	}
	entries := []map[string]any{}
	next := ""
	for _, ch := range page.Threads {
		if !underParent(ch, parent) || ch.ThreadMetadata == nil || !ch.ThreadMetadata.Archived ||
			(ch.Type == discordgo.ChannelTypeGuildPrivateThread) != r.Private {
			continue
		}
		entries = append(entries, threadEntry(ch, p))
		if r.Private {
			next = ch.ID
		} else if !ch.ThreadMetadata.ArchiveTimestamp.IsZero() {
			next = ch.ThreadMetadata.ArchiveTimestamp.Format(time.RFC3339Nano)
		}
	}
	if !page.HasMore {
		next = ""
	} else if next == "" || r.Cursor == next {
		return nil, errors.New("Discord returned an incomplete archive page.")
	}
	return map[string]any{"threads": entries, "next": next}, nil
}
