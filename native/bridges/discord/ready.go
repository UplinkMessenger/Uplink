package main

// What Discord's READY says of the account beside its chats: the people it names, who the person's friends are, and
// what it wants of them first.

import (
	"context"
	"slices"
	"time"

	"github.com/bwmarrin/discordgo"
)

// wordsStranger is what `open` answers for someone the person has not talked to. First messages to strangers from an
// app that is not Discord's are what most often gets an account limited.
const wordsStranger = "Write to them first in Discord's own app. Discord can lock an account that starts chats with strangers from another app."

// readyWait bounds how long what the app asks at its start waits for the connection.
const readyWait = 20 * time.Second

// takeReady notes what READY says. It is heard before a new sign-in is in use, so it is kept with the account.
func (a *account) takeReady(ev *discordgo.Ready) {
	met := make([]person, 0, len(ev.Users))
	for _, u := range ev.Users {
		if u != nil {
			met = append(met, personOf(u, nil))
		}
	}
	friends := map[string]bool{}
	for _, r := range ev.Relationships {
		if r != nil && r.Type == discordgo.RelationshipFriend {
			friends[r.ID] = true
		}
	}
	a.readyLock.Lock()
	defer a.readyLock.Unlock()
	a.met, a.friends, a.wants = met, friends, string(ev.RequiredAction)
}

// meetReady has the people READY named remembered, once: each would be asked for one by one otherwise, which Discord's
// website never does.
func (a *account) meetReady() {
	a.readyLock.Lock()
	met := a.met
	a.met = nil
	a.readyLock.Unlock()
	for _, p := range met {
		seen.meet(p)
	}
}

// takeFriend notes a friend made, or [gone].
func (a *account) takeFriend(r *discordgo.Relationship, gone bool) {
	if r == nil {
		return
	}
	a.readyLock.Lock()
	defer a.readyLock.Unlock()
	if a.friends == nil {
		a.friends = map[string]bool{}
	}
	if !gone && r.Type == discordgo.RelationshipFriend {
		a.friends[r.ID] = true
	} else {
		delete(a.friends, r.ID)
	}
}

// knows is whether the person has someone as a friend, or a direct message or a group with them already.
func (a *account) knows(user string) bool {
	a.readyLock.Lock()
	friend := a.friends[user]
	a.readyLock.Unlock()
	if friend {
		return true
	}
	for _, ch := range a.cli.PrivateChannels() {
		if ch == nil {
			continue
		}
		if slices.Contains(ch.RecipientIDs, user) {
			return true
		}
		for _, u := range ch.Recipients {
			if u != nil && u.ID == user {
				return true
			}
		}
	}
	return false
}

// takeWants notes what Discord wants of the person before anything else ("" for nothing more); true where that has just
// been done.
func (a *account) takeWants(what string) bool {
	a.readyLock.Lock()
	defer a.readyLock.Unlock()
	done := a.wants != "" && what == ""
	a.wants = what
	return done
}

// follow subscribes to the servers, unless Discord wants something of the person first: its own app stands still then.
func (a *account) follow() {
	a.readyLock.Lock()
	wants := a.wants
	a.readyLock.Unlock()
	gen := a.subGen.Add(1)
	if wants != "" {
		log.Warn().Str("wants", wants).Msg("Discord wants something of the person first")
		return
	}
	spawn(func() { a.subscribeAll(gen) })
}

// untilReady waits for Discord to have said READY: what is asked before it would go out as another client than the one
// that then connects.
func (a *account) untilReady(ctx context.Context) {
	ctx, cancel := context.WithTimeout(ctx, readyWait)
	defer cancel()
	for !a.told() {
		select {
		case <-ctx.Done():
			return
		case <-a.stop:
			return
		case <-time.After(50 * time.Millisecond):
		}
	}
}
