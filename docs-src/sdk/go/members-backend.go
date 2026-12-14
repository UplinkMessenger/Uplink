package main

import (
	"context"
	"log"
	"os"
	"time"

	uplink "github.com/UplinkMessenger/uplink-sdk/go"
)

func main() {
	ctx := context.Background()
	keys, err := uplink.KeysFromHex(os.Getenv("UPLINK_KEY"))
	if err != nil {
		log.Fatal(err)
	}
	// As the space's owner kept it.
	data, _ := os.ReadFile("acme-pro.json")
	read, _ := uplink.ParseJSON(data)
	kept, _ := read.(uplink.Obj)
	space, ok := uplink.SpaceFromInviteJSON(kept.Get("space"))
	if !ok {
		log.Fatal("no space kept")
	}
	var subscribed []string     // public keys of who paid since the last run
	lapsed := map[string]bool{} // public keys of whose subscription ran out

	// #region open
	hub, err := uplink.Connect(ctx, "wss://satellite.im/hub", keys, "backend")
	if err != nil {
		log.Fatal(err)
	}
	members := uplink.MembersStateFromJSON(kept.Get("members"), space.Owner, space.ChatRoom())
	chat, err := uplink.OpenChat(ctx, hub, space, "Admin", uplink.WithMembers(members))
	if err != nil {
		log.Fatal(err)
	}
	save := func() { // after every change: it holds the space's keys
		state := uplink.Obj{{Key: "space", Value: kept.Get("space")}, {Key: "members", Value: chat.MembersState()}}
		os.WriteFile("acme-pro.json", uplink.JSON(state), 0o600)
	}
	// #endregion

	// #region renewals
	if len(subscribed) > 0 {
		chat.AddMembers(subscribed) // one signed update; each gets an invite
	}
	var out []string
	for _, m := range chat.Members() {
		if lapsed[m.Key] {
			out = append(out, m.ID)
		}
	}
	for i := 0; i < len(out); i += 1000 {
		chat.RemoveMembers(out[i:min(i+1000, len(out))]) // 1,000 an update
	}
	save()
	// #endregion

	// #region tick
	chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "lastDays", Days: 30})
	for range time.Tick(time.Hour) {
		if rotated, _ := chat.Tick(uint64(time.Now().UnixMilli()), uplink.DayMs); rotated {
			save() // under lastDays, a new key once a day
		}
	}
	// #endregion
}
