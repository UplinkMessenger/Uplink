// Tests `recap_chats` in native/bridges/discord/main.go, the list a recap reads: every direct message and group, past
// the sidebar's first page, and no server's channels.

package main

import (
	"context"
	"github.com/bwmarrin/discordgo"
	"strconv"
	"testing"
)

func TestRecapDirectoryIncludesQuietGroups(t *testing.T) {
	f := &fake{}
	for i := 0; i < 72; i++ {
		f.chans = append(f.chans, &discordgo.Channel{ID: strconv.Itoa(1000 + i), Type: discordgo.ChannelTypeDM})
	}
	f.chans = append(f.chans, &discordgo.Channel{ID: "400", Type: discordgo.ChannelTypeGroupDM}, &discordgo.Channel{ID: "401", Type: discordgo.ChannelTypeGuildText})
	a := &account{cli: f}
	result, err := a.do(context.Background(), request{Op: "recap_chats"})
	if err != nil {
		t.Fatal(err)
	}
	rows := result.(map[string]any)["chats"].([]chatOut)
	if len(rows) != 73 || !rows[72].Group || rows[72].ID != "400" {
		t.Fatal(rows)
	}
}
