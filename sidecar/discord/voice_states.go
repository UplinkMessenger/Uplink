package main

// Who is in a server's voice channels, as Discord says it to a person's own client (Matt, 2026-12-14: "the discord
// integration isn't showing the people that are in a voice chat").
//
// The library keeps voice states from READY, GUILD_CREATE and VOICE_STATE_UPDATE. A person's client that identifies
// with the website's capabilities (as this helper does, by the library's own) is told them elsewhere, so the library's
// list stayed empty:
//
//   - PRIORITIZED_READY_PAYLOAD (1<<5): READY's servers come without `voice_states`. They come in READY_SUPPLEMENTAL,
//     soon after, as `guilds[].voice_states`; the library reads that event's servers as ids alone.
//   - PASSIVE_GUILD_UPDATE_V2 (1<<14): for a server the client is not subscribed to, VOICE_STATE_UPDATE is not sent.
//     PASSIVE_UPDATE_V2 is, now and then: `updated_voice_states` (whole voice states) and `removed_voice_states` (the
//     ids of those no longer in a voice channel). PASSIVE_UPDATE_V1 (PASSIVE_GUILD_UPDATE, 1<<11), which V2 replaces,
//     says them whole as `voice_states`.
//
// (discord-userdoccers, Gateway Events: Ready Supplemental, Passive Update V1 and V2; Gateway, Gateway Capabilities.)
// Both are read here from the raw event the library passes on for every event, and put into the library's own list,
// which `voice_channels` reads; then the app is told as for a VOICE_STATE_UPDATE.

import (
	"encoding/json"

	"github.com/bwmarrin/discordgo"
)

// readySupplemental is what READY_SUPPLEMENTAL says of voice: each server's voice states.
type readySupplemental struct {
	Guilds []struct {
		ID          string                  `json:"id"`
		VoiceStates []*discordgo.VoiceState `json:"voice_states"`
	} `json:"guilds"`
}

// passiveUpdate is PASSIVE_UPDATE_V1 (VoiceStates, the server's whole list; none said is none there) or
// PASSIVE_UPDATE_V2 (Updated and Removed, only what changed).
type passiveUpdate struct {
	GuildID     string                  `json:"guild_id"`
	VoiceStates []*discordgo.VoiceState `json:"voice_states"`
	Updated     []*discordgo.VoiceState `json:"updated_voice_states"`
	Removed     []string                `json:"removed_voice_states"`
}

// onRawEvent reads the events the library leaves unread that say who is in voice channels.
func (a *account) onRawEvent(e *discordgo.Event) {
	if e == nil {
		return
	}
	switch e.Type {
	case "READY_SUPPLEMENTAL":
		var r readySupplemental
		if json.Unmarshal(e.RawData, &r) != nil {
			return
		}
		for _, g := range r.Guilds {
			if g.ID == "" {
				continue
			}
			// Said whole, as a new connection's start: what any earlier connection said is replaced.
			a.voiceStatesTaken(g.ID, true, g.VoiceStates, nil)
		}
	case "PASSIVE_UPDATE_V1":
		var p passiveUpdate
		if json.Unmarshal(e.RawData, &p) != nil || p.GuildID == "" {
			return
		}
		a.voiceStatesTaken(p.GuildID, true, p.VoiceStates, nil)
	case "PASSIVE_UPDATE_V2":
		var p passiveUpdate
		if json.Unmarshal(e.RawData, &p) != nil || p.GuildID == "" || (len(p.Updated) == 0 && len(p.Removed) == 0) {
			return
		}
		a.voiceStatesTaken(p.GuildID, false, p.Updated, p.Removed)
	}
}

// voiceStatesTaken puts what Discord said of [guild]'s voice states into the library's list ([replace]: it is the
// whole list; else [set] changed and [gone] left) and tells the app as onVoiceState does: the call's own channel
// person by person, the server's list as changed.
func (a *account) voiceStatesTaken(guild string, replace bool, set []*discordgo.VoiceState, gone []string) {
	if a.leftOut(guild) {
		return
	}
	before := map[string]string{}
	for _, vs := range a.cli.VoiceStates(guild) {
		if vs != nil {
			before[vs.UserID] = vs.ChannelID
		}
	}
	kept := make([]*discordgo.VoiceState, 0, len(set))
	for _, vs := range set {
		if vs == nil || vs.UserID == "" {
			continue
		}
		vs.GuildID = guild
		kept = append(kept, vs)
	}
	if replace {
		// Whoever was there and is not now has gone.
		now := map[string]bool{}
		for _, vs := range kept {
			now[vs.UserID] = true
		}
		gone = nil
		for id := range before {
			if !now[id] {
				gone = append(gone, id)
			}
		}
	}
	a.cli.TakeVoiceStates(guild, replace, kept, gone)
	// The person's own state is left to VOICE_STATE_UPDATE, which a server they are in a call in is sent (it is
	// subscribed to): read here, a passing list could look like their being moved or put out.
	for _, vs := range kept {
		if was, ok := before[vs.UserID]; vs.UserID != a.me && (!replace || !ok || was != vs.ChannelID) {
			a.voiceChanged(vs, was)
		}
	}
	for _, id := range gone {
		if was, ok := before[id]; ok && id != a.me {
			a.voiceChanged(&discordgo.VoiceState{GuildID: guild, UserID: id}, was)
		}
	}
	event("voice_states", map[string]any{"team": guild})
}

// mergeVoiceStates is [list] with [set] put in (each in place of the same person's) and [gone] taken out; [replace]:
// [set] is the whole list. Someone with no channel is not in one.
func mergeVoiceStates(list []*discordgo.VoiceState, replace bool, set []*discordgo.VoiceState, gone []string) []*discordgo.VoiceState {
	if replace {
		list = nil
	}
	out := make([]*discordgo.VoiceState, 0, len(list)+len(set))
	drop := map[string]bool{}
	for _, id := range gone {
		drop[id] = true
	}
	for _, vs := range set {
		drop[vs.UserID] = true
	}
	for _, vs := range list {
		if vs != nil && !drop[vs.UserID] {
			out = append(out, vs)
		}
	}
	for _, vs := range set {
		if vs.ChannelID != "" {
			out = append(out, vs)
		}
	}
	return out
}
