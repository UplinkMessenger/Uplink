package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"strings"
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
	hub, err := uplink.Connect(ctx, "wss://satellite.im/hub", keys, "acme-server")
	if err != nil {
		log.Fatal(err)
	}

	// #region open
	chat, err := uplink.OpenChat(ctx, hub, space, "Acme")
	// #endregion
	if err != nil {
		log.Fatal(err)
	}

	// #region history
	for _, m := range chat.Messages() {
		fmt.Println(m.Name, m.Text, time.UnixMilli(int64(m.At)))
	}
	// #endregion

	// #region events
	stop := chat.On(func(e uplink.ChatEvent) {
		switch e := e.(type) {
		case uplink.MessageEvent:
			fmt.Printf("%s: %s\n", e.Message.Name, e.Message.Text)
		case uplink.EditedEvent:
			fmt.Printf("%s now says %s\n", e.ID, e.Text)
		case uplink.DeletedEvent:
			fmt.Printf("%s was taken away\n", e.ID)
		case uplink.HelloEvent:
			fmt.Printf("%s is here\n", e.Person.Name)
		case uplink.LeftEvent:
			fmt.Printf("%s left\n", e.ID)
		case uplink.ReactionEvent:
			fmt.Printf("%s reacted %s on %s (on: %v)\n", e.From, e.Emoji, e.ID, e.On)
		case uplink.PinsEvent:
			fmt.Printf("%d pinned messages\n", len(e.IDs))
		case uplink.CommentsEvent:
			fmt.Printf("comments on %s open: %v\n", e.ID, e.Open)
		case uplink.RemovedEvent:
			fmt.Println("put out; banned:", e.Banned)
		case uplink.ClosedEvent:
			fmt.Println("the connection closed")
		}
	})
	// #endregion

	// #region send
	hi, err := chat.Send("Hello, everyone")
	if err != nil {
		log.Fatal(err)
	}
	chat.SendWith("Hello to you", uplink.SendOptions{ReplyTo: hi.ID})
	chat.SendWith("A thread under it", uplink.SendOptions{Thread: hi.ID})
	// #endregion

	// #region threads
	post, err := chat.Send("Long BTC into the close.")
	if err != nil {
		log.Fatal(err)
	}
	comment, _ := chat.SendWith("In with you.", uplink.SendOptions{Thread: post.ID})         // depth 1, a comment
	reply, _ := chat.SendWith("Where is your stop?", uplink.SendOptions{Thread: comment.ID}) // depth 2, a reply
	last, _ := chat.SendWith("Under the 4h low.", uplink.SendOptions{Thread: reply.ID})      // depth 3, the deepest
	fmt.Println(last.Thread == post.ID, last.Parent == reply.ID, last.Depth)                 // true true 3
	if _, err := chat.SendWith("One more", uplink.SendOptions{Thread: last.ID}); err != nil {
		fmt.Println(err) // too deep: replies nest 3 levels at most
	}
	// #endregion

	// #region tree
	var show func(n uplink.ThreadNode)
	show = func(n uplink.ThreadNode) {
		text := "(deleted)"
		if n.Message != nil {
			text = n.Message.Text
		}
		fmt.Println(strings.Repeat("  ", n.Depth) + text)
		for _, c := range n.Children {
			show(c)
		}
	}
	if tree, ok := chat.Tree(post.ID); ok {
		show(tree)
	}
	for _, m := range chat.Children(comment.ID) {
		fmt.Println(m.Text) // what is right under the comment
	}
	fmt.Println(chat.ChildCount(comment.ID), chat.ReplyCount(post.ID)) // 1 3
	// #endregion

	// #region deleted
	chat.Delete(comment.ID)
	if chat.ChildCount(comment.ID) > 0 {
		fmt.Println("show a placeholder: its replies stay under it")
	}
	// #endregion

	// #region reactions
	chat.React(post.ID, "🔥")
	chat.React(post.ID, "👍")
	chat.Unreact(post.ID, "👍")
	for _, r := range chat.Reactions(post.ID) {
		fmt.Println(r.Emoji, r.Count, r.By, r.Mine) // 🔥 1 [your id] true
	}
	// #endregion

	// #region pins
	if chat.MayPin() {
		rules, err := chat.Send("Read the rules before you post.")
		if err != nil {
			log.Fatal(err)
		}
		chat.Pin(post.ID)                         // pinned message #1
		chat.Pin(rules.ID)                        // now #1, and the post #2
		chat.SetPins([]string{post.ID, rules.ID}) // or the whole list at once, #1 first
		chat.Unpin(rules.ID)
	}
	fmt.Printf("%d pinned messages\n", len(chat.Pins())) // the ids, #1 first
	for i, m := range chat.Pinned() {
		fmt.Printf("Pinned message #%d: %s\n", i+1, m.Text) // the ones held
	}
	// #endregion

	// #region comments
	call, err := chat.SendWith("Short ETH here. No comments on this one.", uplink.SendOptions{CommentsOff: true})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(chat.CommentsOpen(call.ID)) // false
	if _, err := chat.SendWith("In with you.", uplink.SendOptions{Thread: call.ID}); err != nil {
		fmt.Println(err) // not allowed: comments are turned off on this post
	}
	if chat.MayTurnComments(post.ID) {
		chat.SetComments(post.ID, false) // off for everyone, from now
	}
	chat.SetComments(call.ID, true) // on again
	// #endregion

	// #region edit
	chat.Edit(hi.ID, "Hello, everyone!")
	chat.Delete(hi.ID)
	// #endregion

	// #region typing
	chat.Typing(true)
	// #endregion

	// #region people
	for _, p := range chat.People() {
		fmt.Println(p.ID, p.Name, p.Username)
	}
	// #endregion

	// #region close
	stop()
	chat.Close()
	hub.Close()
	// #endregion
}
