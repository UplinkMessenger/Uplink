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
	keys, err := uplink.KeysFromHex(os.Getenv("UPLINK_KEY"))
	if err != nil {
		log.Fatal(err)
	}
	space, err := uplink.SpaceFromLink(os.Getenv("UPLINK_SPACE"))
	if err != nil {
		log.Fatal(err)
	}
	hub, err := uplink.Connect(ctx, "wss://satellite.im/hub", keys, "acme-phone")
	if err != nil {
		log.Fatal(err)
	}
	chat, err := uplink.OpenChat(ctx, hub, space, "Ada")
	if err != nil {
		log.Fatal(err)
	}
	token := os.Getenv("DEVICE_TOKEN") // from APNs or FCM, as your app was given it
	data := map[string]string{}        // a push's data, as your app is handed it: u, s, h

	// #region register
	wants := []uplink.PushKind{uplink.LeaderPost, uplink.ReplyToMe}
	reg := uplink.PushRegistration{Platform: "apns", Token: token, Wants: wants, App: "com.acme.app", Env: "production"}
	// On Android: Platform "fcm", and no Env or App. Again whenever the token changes.
	if err := chat.RegisterPush(ctx, reg); err != nil {
		log.Fatal(err)
	}
	// #endregion

	// #region open
	chats := map[string]*uplink.SpaceChat{chat.PushKeys().Scope: chat} // every chat this device registered, by scope
	if which, ok := chats[data["s"]]; ok {
		// Not ok unless sealed for that space and signed.
		if hint, ok := uplink.OpenHintBase64(which.PushKeys(), data["h"]); ok {
			switch uplink.HintShows(hint, hub.ID(), which.Roster(), wants, uint64(time.Now().UnixMilli())) {
			case uplink.ReplyToMe:
				fmt.Println(hint.Name, "replied to you")
			case uplink.LeaderPost:
				fmt.Println(hint.Name, "posted")
			}
			fmt.Println(hint.ID, hint.Thread) // open the chat at this message: its words are only there
		}
	}
	// #endregion

	// #region unregister
	chat.UnregisterPush(ctx)           // this space
	uplink.UnregisterAllPush(ctx, hub) // signing out: every space, on this device
	// #endregion

	chat.Close()
	hub.Close()
}
