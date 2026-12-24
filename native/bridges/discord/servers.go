package main

// A person's Discord servers as workspaces. The app lays each out as it does a Slack workspace (Uplink's
// lib/inbox/workspaces.dart): a face on its navigation rail, the server's text channels under their categories, read
// and written as any chat. PROTOCOL.md, Servers, says what the app is given.
//
// One token is every server the person is in, so a server is not signed in to on its own: `workspaces` lists the
// servers READY named, and channels lists visible text channels, active threads and forum posts.
// Archive pages are fetched separately for the chosen parent (threads.go).

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"maps"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/bwmarrin/discordgo"
)

// subscribePace is how long apart servers are subscribed to as the gateway connects, so a person in many servers does
// not send Discord a burst the website never would.
var subscribePace = 2 * time.Second

// inOrder is [guilds] in the order [order] names them; those it leaves out follow, in their own order.
func inOrder(guilds []*discordgo.Guild, order []string) []*discordgo.Guild {
	at := make(map[string]int, len(order))
	for i, id := range order {
		at[id] = i
	}
	out := make([]*discordgo.Guild, 0, len(guilds))
	for _, g := range guilds {
		if g != nil && g.ID != "" && !g.Unavailable {
			out = append(out, g)
		}
	}
	slices.SortStableFunc(out, func(a, b *discordgo.Guild) int {
		ia, oka := at[a.ID]
		ib, okb := at[b.ID]
		switch {
		case oka && okb:
			return ia - ib
		case oka:
			return -1
		case okb:
			return 1
		}
		return 0
	})
	return out
}

// --- muted servers and channels -------------------------------------------------------------------------------------

// What the person has muted in Discord: whole servers, and channels (a category's mute covers its channels, a
// channel's its threads). Each mute is kept as Discord said it, with its end, and judged when asked, so a mute for an
// hour ends when the hour is up; a timer says the chats again then (armMutes). Direct messages are muted under the
// server id "" (READY's entry with no guild_id), as Discord keeps them.

// muteState is one mute: on, until [until] (zero for no end).
type muteState struct {
	on    bool
	until time.Time
}

func muteOf(muted bool, cfg *discordgo.MuteConfig) muteState {
	s := muteState{on: muted}
	if muted && cfg != nil && cfg.EndTime != nil && !cfg.EndTime.IsZero() {
		s.until = *cfg.EndTime
	}
	return s
}

// now is whether the mute is in force at [t]: on, and not run out.
func (s muteState) now(t time.Time) bool {
	return s.on && (s.until.IsZero() || s.until.After(t))
}

// serverMutes is one server's settings: the server itself, and its channels' overrides by channel id.
type serverMutes struct {
	self     muteState
	channels map[string]muteState
}

// mutes is every server's settings, by server id.
type mutes struct {
	sync.Mutex
	servers map[string]serverMutes
	// Fires when the next timed mute runs out.
	timer *time.Timer
}

// take notes one server's settings (READY's, or a USER_GUILD_SETTINGS_UPDATE, which says the server whole), in place
// of what was known of it: an override no longer said is gone.
func (m *mutes) take(s *discordgo.UserGuildSettings) {
	if s == nil {
		return
	}
	sm := serverMutes{self: muteOf(s.Muted, s.MuteConfig), channels: map[string]muteState{}}
	for _, o := range s.ChannelOverrides {
		if o != nil && o.ChannelID != "" {
			sm.channels[o.ChannelID] = muteOf(o.Muted, o.MuteConfig)
		}
	}
	m.Lock()
	defer m.Unlock()
	if m.servers == nil {
		m.servers = map[string]serverMutes{}
	}
	m.servers[s.GuildID] = sm
}

// of is whether a server's chat is muted now, and until when (zero: for as long as it is left so, or not muted):
// muted where the server, or any of [ids] (the channel, its category, a thread's channel and that one's category),
// is. Where several mutes are in force, it is muted until the last of them ends.
func (m *mutes) of(guild string, ids ...string) (bool, time.Time) {
	now := time.Now()
	m.Lock()
	defer m.Unlock()
	sm, ok := m.servers[guild]
	if !ok {
		return false, time.Time{}
	}
	in := []muteState{sm.self}
	for _, id := range ids {
		if id != "" {
			in = append(in, sm.channels[id])
		}
	}
	muted, forever := false, false
	var until time.Time
	for _, s := range in {
		if !s.now(now) {
			continue
		}
		muted = true
		if s.until.IsZero() {
			forever = true
		} else if s.until.After(until) {
			until = s.until
		}
	}
	if !muted || forever {
		return muted, time.Time{}
	}
	return true, until
}

// muted is whether a server's channel is muted: the server, the channel or its category.
func (m *mutes) muted(guild string, ch *discordgo.Channel) bool {
	if ch == nil {
		on, _ := m.of(guild)
		return on
	}
	on, _ := m.of(guild, ch.ID, ch.ParentID)
	return on
}

// nextEnd is when the next mute in force runs out; zero for none.
func (m *mutes) nextEnd() time.Time {
	now := time.Now()
	m.Lock()
	defer m.Unlock()
	var next time.Time
	see := func(s muteState) {
		if s.now(now) && !s.until.IsZero() && (next.IsZero() || s.until.Before(next)) {
			next = s.until
		}
	}
	for _, sm := range m.servers {
		see(sm.self)
		for _, s := range sm.channels {
			see(s)
		}
	}
	return next
}

// arm sets the timer for the next mute to run out, to call [f] a moment after (so that then it is over).
func (m *mutes) arm(f func()) {
	next := m.nextEnd()
	m.Lock()
	defer m.Unlock()
	if m.timer != nil {
		m.timer.Stop()
		m.timer = nil
	}
	if next.IsZero() {
		return
	}
	m.timer = time.AfterFunc(next.Sub(time.Now())+time.Second, f)
}

// disarm stops the timer, as the session is let go.
func (m *mutes) disarm() {
	m.Lock()
	defer m.Unlock()
	if m.timer != nil {
		m.timer.Stop()
		m.timer = nil
	}
}

// muteOfChat is whether one of a server's channels (a thread; a direct message, of server "") is muted, and until
// when: the server, the channel itself, its category, and a thread's channel and that one's category.
func (a *account) muteOfChat(guild string, ch *discordgo.Channel) (bool, time.Time) {
	if ch == nil {
		return a.mutes.of(guild)
	}
	ids := []string{ch.ID, ch.ParentID}
	if thread(ch) {
		if parent := a.cli.Channel(ch.ParentID); parent != nil {
			ids = append(ids, parent.ParentID)
		}
	}
	return a.mutes.of(guild, ids...)
}

// untilMS is a mute's end as the app is given it: milliseconds since 1970, 0 for none.
func untilMS(t time.Time) int64 {
	if t.IsZero() {
		return 0
	}
	return t.UnixMilli()
}

// mutesChanged tells the app that server [guild]'s mutes changed ("" its direct messages; [all], every server's, as
// a timed mute runs out): the chats of it the app knows are said again with their `muted`, and a `muted` event says to
// ask for the servers and their channels again. Then the timer is set for the next mute to end.
func (a *account) mutesChanged(guild string, all bool) {
	for _, id := range seen.knownChats() {
		c, err := parseChat(id)
		if err != nil || (!all && c.Guild != guild) || a.leftOut(c.Guild) {
			continue
		}
		ch := a.cli.Channel(c.Channel)
		if ch == nil || ch.Name == hiddenName {
			continue
		}
		if c.Guild != "" && ch.GuildID == "" {
			cp := *ch
			cp.GuildID = c.Guild
			ch = &cp
		}
		event("chat", a.serverChat(a.chatOfChannel(bg(), ch, false), ch))
	}
	if all {
		event("muted", nil)
	} else {
		event("muted", map[string]any{"team": guild})
	}
	a.armMutes()
}

// armMutes sets the timer for the next timed mute to run out: then everything is said again.
func (a *account) armMutes() {
	a.mutes.arm(func() {
		if current() != a {
			return
		}
		a.mutesChanged("", true)
	})
}

// --- servers --------------------------------------------------------------------------------------------------------

// workspaceOut is one server as `workspaces` gives it: as Slack's helper gives a workspace, so the app takes both alike.
type workspaceOut struct {
	ID        string  `json:"id"`
	Name      string  `json:"name"`
	Domain    string  `json:"domain"`
	URL       string  `json:"url"`
	Icon      *string `json:"icon"`
	Me        string  `json:"me"`
	MyName    string  `json:"my_name"`
	Handle    string  `json:"handle"`
	Connected bool    `json:"connected"`
	// Muted in Discord as a whole, and until when (milliseconds; 0 for as long as it is left so).
	Muted      bool  `json:"muted"`
	MutedUntil int64 `json:"muted_until"`
}

// guildIcon is a server's picture at the size the rail shows.
func guildIcon(g *discordgo.Guild) icon {
	if g == nil || g.Icon == "" {
		return icon{}
	}
	return icon{URL: discordgo.EndpointGuildIcon(g.ID, g.Icon) + "?size=128", Key: "g" + g.ID + "/" + g.Icon}
}

// myName is the person's name in a server: their nickname there, else their own.
func (a *account) myName(g *discordgo.Guild) string {
	for _, m := range g.Members {
		if m != nil && m.User != nil && m.User.ID == a.me && m.Nick != "" {
			return m.Nick
		}
	}
	return a.name
}

// workspaces lists the servers. A server's icon is given where it is on this device already; one not yet fetched is
// fetched beside the answer, and a `workspaces` event says when there are new ones to read.
func (a *account) workspaces() []workspaceOut {
	mu.Lock()
	up := connected
	mu.Unlock()
	out := []workspaceOut{}
	var missing []icon
	for _, g := range a.cli.Guilds() {
		w := workspaceOut{ID: g.ID, Name: g.Name, URL: "https://discord.com/channels/" + g.ID, Me: a.me, MyName: a.myName(g), Handle: a.handle, Connected: up}
		muted, until := a.mutes.of(g.ID)
		w.Muted, w.MutedUntil = muted, untilMS(until)
		if pic := guildIcon(g); pic.URL != "" {
			if p, ok := cachedAvatar(pic); ok {
				w.Icon = &p
			} else {
				missing = append(missing, pic)
			}
		}
		out = append(out, w)
	}
	if len(missing) > 0 {
		spawn(func() {
			got := false
			for _, pic := range missing {
				got = a.avatar(bg(), pic) != "" || got
			}
			if got {
				event("workspaces", nil)
			}
		})
	}
	return out
}

// --- channels -------------------------------------------------------------------------------------------------------

// channelOut is one of a server's channels as `channels` gives it (the fields Slack's helper gives, and Discord's own:
// its category, its place in the list, whether the person may write in it, its slowmode).
type channelOut struct {
	ID               string `json:"id"`
	Name             string `json:"name"`
	Topic            string `json:"topic"`
	Purpose          string `json:"purpose"`
	Private          bool   `json:"private"`
	Archived         bool   `json:"archived"`
	Member           bool   `json:"member"`
	Members          int    `json:"members"`
	Unread           int    `json:"unread"`
	Mentions         int    `json:"mentions"`
	Last             int64  `json:"last"`
	Category         string `json:"category"`
	CategoryID       string `json:"category_id"`
	CategoryPosition int    `json:"category_position"`
	Position         int    `json:"position"`
	CanSend          bool   `json:"can_send"`
	Slowmode         int    `json:"slowmode"`
	NSFW             bool   `json:"nsfw"`
	Announce         bool   `json:"announce"`
	Muted            bool   `json:"muted"`
	MutedUntil       int64  `json:"muted_until"`
	// A thread (people.go): the chat id of the channel or forum it is in, and that one's name. A thread is listed right
	// under its channel; a forum's posts under the forum's name (the forum itself holds no messages and is not listed).
	CanStartPrivateThread bool   `json:"can_start_private_thread,omitempty"`
	CanStartThread        bool   `json:"can_start_thread,omitempty"`
	CanBrowseThreads      bool   `json:"can_browse_threads,omitempty"`
	Thread                bool   `json:"thread"`
	Parent                string `json:"parent,omitempty"`
	ParentName            string `json:"parent_name,omitempty"`
	// What the list is ordered by: the channel itself, or a thread's channel.
	base string
}

// hiddenFromEveryone is whether a channel is closed to the server's everyone (its @everyone role, whose id is the
// server's, is denied seeing it): Discord draws such a channel with a lock, as Slack does a private one.
func hiddenFromEveryone(guild string, ch *discordgo.Channel) bool {
	for _, o := range ch.PermissionOverwrites {
		if o != nil && o.ID == guild && o.Type == discordgo.PermissionOverwriteTypeRole && o.Deny&discordgo.PermissionViewChannel != 0 {
			return true
		}
	}
	return false
}

// canSee is whether the person may see a server's channel (a thread: its channel). Where Discord's state can't say,
// a channel is taken as seen: Discord itself refuses what may not be read.
func (a *account) canSee(ch *discordgo.Channel) bool {
	if thread(ch) {
		if parent := a.cli.Channel(ch.ParentID); parent != nil {
			ch = parent
		}
	}
	p, ok := a.cli.Permissions(ch.ID)
	return !ok || p&discordgo.PermissionAdministrator != 0 || p&discordgo.PermissionViewChannel != 0
}

// canSend is whether the person may write in a server's channel; true where it can't be worked out.
func (a *account) canSend(ch *discordgo.Channel) bool {
	if thread(ch) {
		if parent := a.cli.Channel(ch.ParentID); parent != nil {
			if ch.ThreadMetadata != nil && ch.ThreadMetadata.Locked {
				p, ok := a.cli.Permissions(parent.ID)
				if !ok || !permits(p, discordgo.PermissionManageThreads) {
					return false
				}
			}
			return a.canSendInThread(parent)
		}
	}
	p, ok := a.cli.Permissions(ch.ID)
	return !ok || p&discordgo.PermissionAdministrator != 0 || p&discordgo.PermissionSendMessages != 0
}

// serverChannels are a server's text and announcement channels the person can see, with the categories they are in.
func (a *account) serverChannels(g *discordgo.Guild) (chans []*discordgo.Channel, cats map[string]*discordgo.Channel) {
	cats = map[string]*discordgo.Channel{}
	for _, ch := range g.Channels {
		if ch != nil && ch.Type == discordgo.ChannelTypeGuildCategory {
			cats[ch.ID] = ch
		}
	}
	for _, ch := range g.Channels {
		if textChannel(ch) && a.canSee(ch) {
			chans = append(chans, ch)
		}
	}
	// Open threads, of a text channel or a forum the person can see.
	for _, ch := range g.Threads {
		if a.visibleThread(ch) {
			chans = append(chans, ch)
		}
	}
	return chans, cats
}

// channelInfo is one channel as `channels` and a `chat` event say it.
func (a *account) channelInfo(g *discordgo.Guild, ch *discordgo.Channel, cats map[string]*discordgo.Channel) channelOut {
	c := channelOut{
		ID:       chatID(g.ID, ch.ID),
		Name:     ch.Name,
		Topic:    ch.Topic,
		Private:  hiddenFromEveryone(g.ID, ch),
		Member:   true,
		Last:     snowflakeMS(ch.LastMessageID),
		Position: ch.Position,
		CanSend:  a.canSend(ch),
		Slowmode: ch.RateLimitPerUser,
		NSFW:     ch.NSFW,
		Announce: ch.Type == discordgo.ChannelTypeGuildNews,
		// Where a category is not known, its channels sort before every category, as Discord's own list has them.
		CategoryPosition: -1,
	}
	muted, until := a.muteOfChat(g.ID, ch)
	c.Muted, c.MutedUntil = muted, untilMS(until)
	if textChannel(ch) {
		if p, known := a.cli.Permissions(ch.ID); known {
			c.CanStartThread = mayStartThread(p, false)
			c.CanStartPrivateThread = !c.Announce && mayStartThread(p, true)
			c.CanBrowseThreads = permits(p, discordgo.PermissionViewChannel|discordgo.PermissionReadMessageHistory)
		}
	}
	c.base = ch.ID
	placed := ch
	if thread(ch) {
		c.Thread, c.Private, c.Topic, c.Announce = true, ch.Type == discordgo.ChannelTypeGuildPrivateThread, "", false
		if parent := a.cli.Channel(ch.ParentID); parent != nil {
			c.Parent, c.ParentName, c.base, placed = chatID(g.ID, parent.ID), parent.Name, parent.ID, parent
			c.Position = parent.Position
			if c.Slowmode == 0 {
				c.Slowmode = parent.RateLimitPerUser
			}
			c.NSFW = c.NSFW || parent.NSFW
		}
	}
	cat := cats[placed.ParentID]
	if cat == nil {
		cat = a.cli.Channel(placed.ParentID)
	}
	// A category the person may not see comes under a name that only says so: its channels are listed as in none.
	if cat != nil && cat.Type == discordgo.ChannelTypeGuildCategory && cat.Name != hiddenName {
		c.Category, c.CategoryID, c.CategoryPosition = cat.Name, cat.ID, cat.Position
	}
	if r := a.readOf(ch.ID); r != nil {
		if ch.LastMessageID != "" && newer(ch.LastMessageID, r.Last) {
			c.Unread = 1
		}
		c.Mentions = r.Mentions
	}
	return c
}

// hiddenName is what Discord calls a channel the person may not see (since the client says it knows of it: the
// library's capabilities).
const hiddenName = "___hidden___"

// channelOrder is Discord's own order of a server's list: channels in no category first, then each category in its
// place, its channels in theirs (ids settle a tie, as Discord's do).
func channelOrder(x, y channelOut) int {
	thread := func(c channelOut) int {
		if c.Thread {
			return 1
		}
		return 0
	}
	return cmp.Or(cmp.Compare(x.CategoryPosition, y.CategoryPosition), cmp.Compare(x.CategoryID, y.CategoryID), cmp.Compare(x.Position, y.Position),
		cmp.Compare(len(x.base), len(y.base)), cmp.Compare(x.base, y.base), cmp.Compare(thread(x), thread(y)), cmp.Compare(len(x.ID), len(y.ID)), cmp.Compare(x.ID, y.ID))
}

// channels answers `channels`: a server's channels the person can see, in Discord's order. Discord has no channels
// to join, so `all` gives the same list. Asking is the server being shown, so it is subscribed to as the website does.
func (a *account) channels(team string) (any, error) {
	g, err := a.server(team)
	if err != nil {
		return nil, err
	}
	a.subscribe(g.ID)
	chans, cats := a.serverChannels(g)
	out := make([]channelOut, 0, len(chans))
	for _, ch := range chans {
		out = append(out, a.channelInfo(g, ch, cats))
	}
	slices.SortStableFunc(out, channelOrder)
	return out, nil
}

// server is the server [team] names; the first without one, as Slack's helper takes a missing team.
func (a *account) server(team string) (*discordgo.Guild, error) {
	guilds := a.cli.Guilds()
	if team == "" {
		if len(guilds) == 0 {
			return nil, errors.New("not in any Discord servers")
		}
		return guilds[0], nil
	}
	if !snowflake(team) {
		return nil, errors.New("that is not a Discord server")
	}
	if g := a.cli.Guild(team); g != nil {
		return g, nil
	}
	return nil, errors.New("not in that Discord server")
}

// --- live events ----------------------------------------------------------------------------------------------------

// leaveOut notes the servers the person left out of Uplink, in place of those noted before: from now on
// nothing of them is passed on, and they are not subscribed to. One brought back in is subscribed to again.
func (a *account) leaveOut(teams []string) {
	off := map[string]bool{}
	for _, t := range teams {
		if snowflake(t) {
			off[t] = true
		}
	}
	a.subLock.Lock()
	var back []string
	for g := range a.off {
		if !off[g] {
			back = append(back, g)
		}
	}
	a.off = off
	a.subLock.Unlock()
	a.keepOut(off)
	for _, g := range back {
		if a.cli.Guild(g) != nil {
			a.subscribe(g)
		}
	}
}

// leftOutFile is what servers_off.json holds: whose choice it is, and the servers left out. Beside the session, so they
// stay out at the next start from before the gateway connects, not only once the app has said them again.
type leftOutFile struct {
	Me  string   `json:"me"`
	Off []string `json:"off"`
}

func offPath() string { return filepath.Join(dir, "servers_off.json") }

// keepOut writes the servers left out, while [a] is the session.
func (a *account) keepOut(off map[string]bool) {
	saveLock.Lock()
	defer saveLock.Unlock()
	if current() != a {
		return
	}
	data, err := json.Marshal(leftOutFile{Me: a.me, Off: slices.Sorted(maps.Keys(off))})
	if err == nil {
		err = writeSealed(offPath(), data)
	}
	if err != nil {
		log.Err(err).Msg("keep the servers left out")
	}
}

// keptOut takes up the servers left out that were kept, where they are this person's. Called before the session is in
// use.
func (a *account) keptOut() {
	data, err := readSealed(offPath())
	if err != nil {
		return
	}
	var kept leftOutFile
	if json.Unmarshal(data, &kept) != nil || kept.Me != a.me {
		return
	}
	off := map[string]bool{}
	for _, g := range kept.Off {
		if snowflake(g) {
			off[g] = true
		}
	}
	a.subLock.Lock()
	a.off = off
	a.subLock.Unlock()
}

// leftOut is whether the person left server [guild] out of Uplink.
func (a *account) leftOut(guild string) bool {
	if guild == "" {
		return false
	}
	a.subLock.Lock()
	defer a.subLock.Unlock()
	return a.off[guild]
}

// subscribe asks for a server's live events, once a connection; never one the person left out.
func (a *account) subscribe(guild string) {
	// Nothing is followed while Discord wants something of the person first (ready.go): all of it is, once that is done.
	a.readyLock.Lock()
	wants := a.wants
	a.readyLock.Unlock()
	if wants != "" {
		return
	}
	a.subLock.Lock()
	if a.subscribed[guild] || a.off[guild] {
		a.subLock.Unlock()
		return
	}
	a.subscribed[guild] = true
	a.subLock.Unlock()
	if err := a.cli.Subscribe(guild); err != nil {
		log.Warn().Err(err).Msg("subscribe to a server")
		a.subLock.Lock()
		delete(a.subscribed, guild)
		a.subLock.Unlock()
	}
}

// subscribeAll subscribes to every server, a few seconds apart, after a new connection (READY: what was subscribed
// to went with the last one).
func (a *account) subscribeAll(gen int64) {
	a.subLock.Lock()
	a.subscribed = map[string]bool{}
	a.subLock.Unlock()
	for _, g := range a.cli.Guilds() {
		if a.subGen.Load() != gen || current() != a {
			return
		}
		a.subscribe(g.ID)
		select {
		case <-a.stop:
			return
		case <-time.After(subscribePace):
		}
	}
}

// heardInServer is whether a server channel's events are passed on: a text channel the person can see in a server
// they are in.
func (a *account) heardInServer(c chatRef) bool {
	if a.cli.Guild(c.Guild) == nil {
		return false
	}
	ch := a.cli.Channel(c.Channel)
	if ch == nil {
		return false
	}
	return (textChannel(ch) || thread(ch)) && a.canSee(ch)
}

// serverChat adds to a server channel's `chat` what the app lays the server out by (lib/inbox/workspaces.dart).
func (a *account) serverChat(c chatOut, ch *discordgo.Channel) map[string]any {
	f := fields(c)
	if ch == nil {
		return f
	}
	if ch.GuildID == "" {
		// A direct message or group: muted in Discord as the server "" says (servers.go, mutes).
		muted, until := a.muteOfChat("", ch)
		f["muted"], f["muted_until"] = muted, untilMS(until)
		return f
	}
	g := a.cli.Guild(ch.GuildID)
	if g == nil {
		f["team"] = ch.GuildID
		f["kind"] = "channel"
		f["name"] = ch.Name
		return f
	}
	cats := map[string]*discordgo.Channel{}
	if ch.ParentID != "" {
		if cat := a.cli.Channel(ch.ParentID); cat != nil {
			cats[cat.ID] = cat
		}
	}
	info := a.channelInfo(g, ch, cats)
	kind := "channel"
	if info.Private {
		kind = "private"
	}
	f["team"], f["kind"], f["name"], f["topic"] = g.ID, kind, info.Name, info.Topic
	f["category"], f["category_id"], f["category_position"], f["position"] = info.Category, info.CategoryID, info.CategoryPosition, info.Position
	f["can_send"], f["slowmode"], f["nsfw"], f["announce"], f["muted"], f["muted_until"] = info.CanSend, info.Slowmode, info.NSFW, info.Announce, info.Muted, info.MutedUntil
	f["mentions"] = info.Mentions
	if textChannel(ch) {
		f["can_start_private_thread"] = info.CanStartPrivateThread
		f["can_start_thread"], f["can_browse_threads"] = info.CanStartThread, info.CanBrowseThreads
	}
	if info.Thread {
		f["thread"], f["parent"], f["parent_name"], f["member"] = true, info.Parent, info.ParentName, info.Member
	}
	return f
}

// edit changes the words of the person's own message.
func (a *account) edit(ctx context.Context, r request) (any, error) {
	c, err := parseChat(r.To)
	if err != nil {
		return nil, err
	}
	if !snowflake(r.Target) {
		return nil, errors.New("no message to edit")
	}
	if text := r.Text; len([]rune(text)) > 2000 {
		return nil, errors.New("Discord takes at most 2000 characters in a message")
	} else if len(text) == 0 {
		return nil, errors.New("a message can't be edited to nothing; delete it instead")
	}
	text, allowed, err := a.prepare(r)
	if err != nil {
		return nil, err
	}
	if len([]rune(text)) > 2000 {
		return nil, errors.New("message too long")
	}
	m, err := a.cli.Edit(ctx, c, r.Target, text, allowed)
	if err != nil {
		return nil, err
	}
	if m != nil {
		seen.noteMsg(m.ID, m.Content)
	}
	return nil, nil
}

// takeSettings notes what READY said is muted, for a sign-in whose READY came before the session was kept.
func (a *account) takeSettings() {
	for _, s := range a.cli.GuildSettings() {
		a.mutes.take(s)
	}
	a.armMutes()
}

func (a *account) visibleThread(ch *discordgo.Channel) bool {
	if !threadOpen(ch) || a.leftOut(ch.GuildID) {
		return false
	}
	if ch.Type == discordgo.ChannelTypeGuildPrivateThread && ch.Member == nil {
		return false
	}
	p, known := a.cli.Permissions(ch.ParentID)
	return known && p&(discordgo.PermissionAdministrator|discordgo.PermissionViewChannel) != 0
}

func (a *account) syncThread(ch *discordgo.Channel, removed bool) bool {
	if ch == nil || a.leftOut(ch.GuildID) {
		return false
	}
	if removed || !a.visibleThread(ch) {
		event("left", map[string]any{"chat": chatID(ch.GuildID, ch.ID)})
		return false
	}
	a.sayChat(ch)
	return true
}

func (a *account) prepare(r request) (string, *discordgo.MessageAllowedMentions, error) {
	c, err := parseChat(r.To)
	if err != nil {
		return "", nil, err
	}
	if r.Quote != nil && !snowflake(r.Quote.ID) {
		return "", nil, errors.New("invalid reply target")
	}
	if c.Guild != "" {
		ch := a.cli.Channel(c.Channel)
		if a.leftOut(c.Guild) || ch == nil || ch.GuildID != c.Guild || !a.canSee(ch) ||
			(thread(ch) && (!a.visibleThread(ch) || !a.canSend(ch))) {
			return "", nil, errors.New("channel unavailable")
		}
	}
	text, err := renderText(r.Text, r.Entities)
	if err != nil {
		return "", nil, err
	}
	allowed := &discordgo.MessageAllowedMentions{Parse: []discordgo.AllowedMentionType{}, RepliedUser: r.Notify && r.Quote != nil}
	for _, e := range r.Entities {
		if role, ok := strings.CutPrefix(e.User, "role:"); ok {
			if _, ok := a.mentionRoles(c.Guild)[role]; !ok {
				return "", nil, errors.New("the role cannot be mentioned here")
			}
			allowed.Roles = append(allowed.Roles, role)
		} else if snowflake(e.User) {
			allowed.Users = append(allowed.Users, e.User)
		}
	}
	return text, allowed, nil
}

// The server-wide overview uses gateway state. Each archive is loaded only on demand.
func (a *account) threadDirectory(team string) ([]map[string]any, error) {
	g, err := a.server(team)
	if err != nil {
		return nil, err
	}
	if a.leftOut(g.ID) {
		return nil, errors.New("server unavailable")
	}
	result := []map[string]any{}
	allowed := map[string]int64{}
	for _, ch := range g.Channels {
		if ch == nil || !(textChannel(ch) || ch.Type == discordgo.ChannelTypeGuildForum) {
			continue
		}
		p, ok := a.cli.Permissions(ch.ID)
		if !ok || p&(discordgo.PermissionAdministrator|discordgo.PermissionViewChannel) == 0 {
			continue
		}
		allowed[ch.ID] = p
		if ch.Type == discordgo.ChannelTypeGuildForum {
			result = append(result, map[string]any{"kind": "forum", "id": ch.ID, "name": ch.Name, "can_browse_threads": permits(p, discordgo.PermissionReadMessageHistory),
				"can_post": p&(discordgo.PermissionAdministrator|discordgo.PermissionSendMessages) != 0})
		}
	}
	for _, ch := range g.Threads {
		if !thread(ch) || allowed[ch.ParentID] == 0 || ch.Type == discordgo.ChannelTypeGuildPrivateThread && ch.Member == nil {
			continue
		}
		result = append(result, threadEntry(ch, allowed[ch.ParentID]))
	}
	return result, nil
}

// Offer only roles explicitly marked mentionable in this server. The
// server-wide role is never an eligible recipient.
func (a *account) mentionRoles(team string) map[string]string {
	roles := map[string]string{}
	if team == "" || a.leftOut(team) {
		return roles
	}
	if g := a.cli.Guild(team); g != nil {
		for _, role := range g.Roles {
			if role != nil && role.ID != team && role.Mentionable && role.Name != "" {
				roles[role.ID] = role.Name
			}
		}
	}
	return roles
}
