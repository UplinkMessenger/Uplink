package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"time"

	uplink "github.com/UplinkMessenger/uplink-sdk/go"
)

func main() {
	ctx := context.Background()
	owner, err := uplink.KeysFromHex(os.Getenv("UPLINK_KEY"))
	if err != nil {
		log.Fatal(err)
	}
	// Members' public keys (66 hex), as your platform knows them, and an id.
	alice, bob, bobID := os.Args[1], os.Args[2], os.Args[3]
	hub, err := uplink.Connect(ctx, "wss://satellite.im/hub", owner, "acme-server")
	if err != nil {
		log.Fatal(err)
	}

	// #region create
	space := uplink.CreateMembersOnlySpace("Acme Pro", owner)
	// No link: keep the space itself. It holds the space's secret, so keep it as safe as the key.
	os.WriteFile("acme-pro.json", uplink.JSON(uplink.Obj{{Key: "space", Value: space.InviteJSON()}}), 0o600)
	chat, err := uplink.OpenChat(ctx, hub, space, "Acme")
	if err != nil {
		log.Fatal(err)
	}
	// The first change signs the first list and makes the first key.
	chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "fromJoin"})
	// #endregion

	// #region add
	chat.AddMember(alice)                 // signed, and an invite goes to her on the hub
	chat.AddMembers([]string{alice, bob}) // many in one signed update; whoever is already a member is passed over
	// #endregion

	// #region list
	if l := chat.MemberList(); l != nil { // nil until one has come
		fmt.Println(l.Version, l.Epoch, l.Count, l.Policy)
	}
	for _, m := range chat.Members() { // nil until every page is here
		fmt.Println(m.ID, m.Key, time.UnixMilli(int64(m.JoinedAt)))
	}
	// #endregion

	// #region policy
	chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "all"})                // every key there has been
	chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "fromJoin"})           // nothing said before they joined
	chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "lastDays", Days: 30}) // and what was said in the 30 days before
	// #endregion

	// #region remove
	chat.RemoveMember(bobID)            // a new key, given to everyone but Bob
	chat.RemoveMembers([]string{bobID}) // many in one update: 1,000 at most
	// #endregion

	// #region events
	stop := chat.On(func(e uplink.ChatEvent) {
		switch e := e.(type) {
		case uplink.MembersEvent:
			fmt.Println("the list is now version", e.List.Version)
		case uplink.RemovedEvent:
			fmt.Println("this install was put out of the space") // and the chat closes
		}
	})
	fmt.Println(chat.RelayChecksMembers()) // whether the relay keeps whoever isn't on the list out of the room
	// #endregion

	// #region keep
	kept := uplink.Obj{{Key: "space", Value: space.InviteJSON()}, {Key: "members", Value: chat.MembersState()}}
	os.WriteFile("acme-pro.json", uplink.JSON(kept), 0o600)
	// The next run:
	data, _ := os.ReadFile("acme-pro.json")
	read, _ := uplink.ParseJSON(data)
	o, _ := read.(uplink.Obj)
	again, ok := uplink.SpaceFromInviteJSON(o.Get("space"))
	if !ok {
		log.Fatal("no space kept")
	}
	members := uplink.MembersStateFromJSON(o.Get("members"), again.Owner, again.ChatRoom())
	againChat, err := uplink.OpenChat(ctx, hub, again, "Acme", uplink.WithMembers(members))
	if err != nil {
		log.Fatal(err)
	}
	// #endregion

	// #region join
	me, err := uplink.KeysFromHex(os.Getenv("MEMBER_KEY"))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(me.PublicHex()) // what the owner adds
	memberHub, err := uplink.Connect(ctx, "wss://satellite.im/hub", me, "acme-app")
	if err != nil {
		log.Fatal(err)
	}
	invites := make(chan *uplink.Invite, 1)
	off := uplink.OnInvite(memberHub, func(i *uplink.Invite) {
		select {
		case invites <- i:
		default:
		}
	})
	invite := <-invites
	off()
	pro, err := uplink.OpenChat(ctx, memberHub, invite.Space, "Ada", uplink.WithMembers(invite.Members))
	if err != nil {
		log.Fatal(err)
	}
	// Keep invite.Space and pro.MembersState() the same way, to open it again.
	// #endregion

	stop()
	for _, c := range []*uplink.SpaceChat{chat, againChat, pro} {
		c.Close()
	}
	hub.Close()
	memberHub.Close()
}
