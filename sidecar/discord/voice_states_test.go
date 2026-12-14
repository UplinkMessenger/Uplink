package main

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/bwmarrin/discordgo"
)

// peopleIn is who `voice_channels` says is in the voice channel Lounge, by id, in its order.
func peopleIn(t *testing.T) []string {
	t.Helper()
	res, err := do(request{Op: "voice_channels", Team: serverID})
	if err != nil {
		t.Fatal(err)
	}
	var list []voiceChannelOut
	if err := json.Unmarshal([]byte(encode(t, res)), &list); err != nil {
		t.Fatal(err)
	}
	for _, c := range list {
		if c.ID == voiceID {
			ids := []string{}
			for _, p := range c.People {
				ids = append(ids, p.ID)
			}
			return ids
		}
	}
	t.Fatalf("Lounge not listed: %v", list)
	return nil
}

func raw(typ, data string) *discordgo.Event {
	return &discordgo.Event{Operation: 0, Type: typ, RawData: json.RawMessage(data)}
}

// READY comes without voice states (PRIORITIZED_READY_PAYLOAD): who is in a voice channel comes in READY_SUPPLEMENTAL,
// and a server not subscribed to says who came and went in PASSIVE_UPDATE_V2, not VOICE_STATE_UPDATE.
func TestVoiceStatesFromReadySupplementalAndPassiveUpdates(t *testing.T) {
	h, _ := voiceSetup(t, false)
	h.f.voiceStates = nil // as the library has it from READY alone
	if got := peopleIn(t); len(got) != 0 {
		t.Fatalf("before READY_SUPPLEMENTAL: %v", got)
	}

	h.f.handler(raw("READY_SUPPLEMENTAL", `{"guilds":[{"id":"`+serverID+`","voice_states":[{"user_id":"`+annID+`","channel_id":"`+voiceID+`","self_mute":true}]},{"id":"other"}]}`))
	h.waitFor("voice_states", func(m map[string]any) bool { return m["team"] == serverID })
	if got := peopleIn(t); strings.Join(got, ",") != annID {
		t.Fatalf("after READY_SUPPLEMENTAL: %v", got)
	}

	// Ben comes in; Ann goes.
	h.f.handler(raw("PASSIVE_UPDATE_V2", `{"guild_id":"`+serverID+`","updated_voice_states":[{"user_id":"`+benID+`","channel_id":"`+voiceID+`"}],"removed_voice_states":["`+annID+`"],"updated_channels":[]}`))
	h.waitFor("voice_states", func(m map[string]any) bool { return m["team"] == serverID })
	if got := peopleIn(t); strings.Join(got, ",") != benID {
		t.Fatalf("after PASSIVE_UPDATE_V2: %v", got)
	}

	// V1 says the list whole: none said, none there.
	h.f.handler(raw("PASSIVE_UPDATE_V1", `{"guild_id":"`+serverID+`","channels":[]}`))
	if got := peopleIn(t); len(got) != 0 {
		t.Fatalf("after PASSIVE_UPDATE_V1 with none: %v", got)
	}

	// A passive update with nothing of voice in it says nothing.
	told := len(h.events("voice_states"))
	h.f.handler(raw("PASSIVE_UPDATE_V2", `{"guild_id":"`+serverID+`","updated_channels":[{"id":"x"}]}`))
	h.f.handler(raw("MESSAGE_ACK", `{}`))
	if ev := h.events("voice_states"); len(ev) != told {
		t.Fatalf("told of a change that was none: %v", ev)
	}
}

// A server left out of Uplink is told of nothing.
func TestVoiceStatesLeftOutServer(t *testing.T) {
	h, _ := voiceSetup(t, false)
	h.f.voiceStates = nil
	current().leaveOut([]string{serverID})
	told := len(h.events("voice_states"))
	h.f.handler(raw("READY_SUPPLEMENTAL", `{"guilds":[{"id":"`+serverID+`","voice_states":[{"user_id":"`+annID+`","channel_id":"`+voiceID+`"}]}]}`))
	if ev := h.events("voice_states"); len(ev) != told || len(h.f.voiceStates[serverID]) != 0 {
		t.Fatalf("a left-out server's voice was taken: %v", ev)
	}
}

func TestMergeVoiceStates(t *testing.T) {
	vs := func(user, ch string) *discordgo.VoiceState { return &discordgo.VoiceState{UserID: user, ChannelID: ch} }
	ids := func(l []*discordgo.VoiceState) string {
		s := []string{}
		for _, v := range l {
			s = append(s, v.UserID+"@"+v.ChannelID)
		}
		return strings.Join(s, ",")
	}
	list := []*discordgo.VoiceState{vs("a", "1"), vs("b", "1")}
	if got := ids(mergeVoiceStates(list, false, []*discordgo.VoiceState{vs("b", "2"), vs("c", "1")}, []string{"a"})); got != "b@2,c@1" {
		t.Fatalf("moved, came and went: %s", got)
	}
	if got := ids(mergeVoiceStates(list, false, []*discordgo.VoiceState{vs("a", "")}, nil)); got != "b@1" {
		t.Fatalf("no channel is gone: %s", got)
	}
	if got := ids(mergeVoiceStates(list, true, []*discordgo.VoiceState{vs("z", "9")}, nil)); got != "z@9" {
		t.Fatalf("replaced: %s", got)
	}
}
