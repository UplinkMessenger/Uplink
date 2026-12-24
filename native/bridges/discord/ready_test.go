package main

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/rs/zerolog"
)

// The people READY names are not asked for one by one afterwards.
func TestReadyNamesPeople(t *testing.T) {
	h := setup(t)
	const id = "500000000000000001"
	h.f.ready = func(r *discordgo.Ready) {
		r.Users = []*discordgo.User{{ID: id, Username: "zed", GlobalName: "Zed"}, nil}
	}
	h.signIn()
	h.f.mu.Lock()
	h.f.calls = nil
	h.f.mu.Unlock()
	if got, err := do(request{ID: 2, Op: "who", Who: whoArg{id: id}}); err != nil || !strings.Contains(encode(t, got), "Zed") {
		t.Error("who:", got, err)
	}
	if h.f.called("user") {
		t.Error("asked Discord all the same:", h.f.calls)
	}
}

// Where Discord wants something of the person first, nothing more is asked of it until that is done.
func TestWantsSomethingFirst(t *testing.T) {
	h := setup(t)
	h.f.ready = func(r *discordgo.Ready) { r.RequiredAction = discordgo.RequireVerifiedPhone }
	h.signIn()
	time.Sleep(20 * time.Millisecond)
	if h.f.called("subscribe") {
		t.Error("servers followed:", h.f.calls)
	}
	h.f.handler(&discordgo.UserRequiredActionUpdate{})
	deadline := time.Now().Add(5 * time.Second)
	for !h.f.called("subscribe") && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	if !h.f.called("subscribe") {
		t.Error("not followed once it was done")
	}
}

func TestNoChatWithStrangers(t *testing.T) {
	h := setup(t)
	const friend, stranger = "500000000000000002", "500000000000000003"
	h.f.ready = func(r *discordgo.Ready) {
		r.Relationships = []*discordgo.Relationship{{ID: friend, Type: discordgo.RelationshipFriend}, {ID: stranger, Type: discordgo.RelationshipBlocked}}
	}
	h.signIn()
	open := func(id string) error { _, err := do(request{ID: 2, Op: "open", Who: whoArg{id: id}}); return err }
	for who, ok := range map[string]bool{friend: true, benID: true, stranger: false} {
		if err := open(who); (err == nil) != ok || h.f.called("open "+who) != ok {
			t.Error(who, err)
		}
	}
	h.f.handler(&discordgo.RelationshipAdd{Relationship: &discordgo.Relationship{ID: stranger, Type: discordgo.RelationshipFriend}})
	h.f.handler(&discordgo.RelationshipRemove{Relationship: &discordgo.Relationship{ID: friend, Type: discordgo.RelationshipFriend}})
	if open(stranger) != nil || open(friend) == nil {
		t.Error("a friend made or lost is not noticed")
	}
}

// How long a session of its own lasted is what its end is judged by, also after a restart, and the log keeps it.
func TestEndedAtOnce(t *testing.T) {
	for name, one := range map[string]struct {
		made  int64
		words string
	}{
		"within the hour": {time.Now().Add(-time.Minute).Unix(), errCodeEnded.Error()},
		"after days":      {time.Now().Add(-72 * time.Hour).Unix(), wordsEnded},
	} {
		t.Run(name, func(t *testing.T) {
			h := setup(t)
			was, before := log, logFile
			logFile = openLog("discord.log")
			log = zerolog.New(logFile)
			defer func() {
				_ = logFile.Close()
				log, logFile = was, before
			}()
			a, err := newAccount(session{Me: meID, Token: "t", Own: true, Made: one.made, Build: 4321})
			if err != nil || h.f.build != 4321 {
				t.Fatal("the build it said before:", h.f.build, err)
			}
			mu.Lock()
			acct = a
			mu.Unlock()
			if s := a.session(); s.Made != one.made || s.Build != 4321 {
				t.Errorf("kept: %+v", s)
			}
			log.Info().Msg("before it")
			ended(a, errBadToken)
			background.Wait()
			if got := h.waitFor("unlinked", nil); got["error"] != one.words {
				t.Error("said:", got)
			}
			b, _ := os.ReadFile(filepath.Join(dir, "discord.log"))
			if !strings.Contains(string(b), "lasted") || !strings.Contains(string(b), "before it") {
				t.Errorf("the log: %q", b)
			}
			// Signing out empties it, and what is said next is all it holds.
			forgetFiles()
			log.Info().Msg("after it")
			if b, _ := os.ReadFile(filepath.Join(dir, "discord.log")); len(b) == 0 || b[0] != '{' || strings.Contains(string(b), "before it") {
				t.Errorf("the log after signing out: %q", b)
			}
		})
	}
}

// The first requests after a restart say the build the last run's connection said, and the same heartbeat session.
func TestSameClientAfterRestart(t *testing.T) {
	build := discordgo.DroidClientBuildNumber()
	hb := discordgo.NewHeartbeatSession()
	cli, err := newDiscordClient("a-person", &hb, nil)
	if err != nil {
		t.Fatal(err)
	}
	c := cli.(*discordClient)
	defer c.TakeBuild(build)
	c.TakeBuild(build + 77)
	var asked http.Header
	c.s.Client.Transport = answers(func(r *http.Request) { asked = r.Header })
	_, _ = c.s.Request(http.MethodGet, discordgo.EndpointAPI+"users/@me", nil)
	raw, _ := base64.StdEncoding.DecodeString(asked.Get("X-Super-Properties"))
	var said struct {
		Build     int    `json:"client_build_number"`
		Heartbeat string `json:"client_heartbeat_session_id"`
	}
	if json.Unmarshal(raw, &said) != nil || said.Build != build+77 || said.Heartbeat != hb.ID.String() {
		t.Errorf("said %+v, not %d and %s", said, build+77, hb.ID)
	}
	if c.Build() != build+77 {
		t.Error("to keep:", c.Build())
	}
}

type answers func(*http.Request)

func (f answers) RoundTrip(r *http.Request) (*http.Response, error) {
	f(r)
	return &http.Response{StatusCode: 200, Header: http.Header{}, Body: http.NoBody, Request: r}, nil
}

// A code whose connection falls silent ends by itself.
func TestSilentCode(t *testing.T) {
	was := lateBy
	lateBy = 0
	defer func() { lateBy = was }()
	d := &standIn{then: func(func(any), func(string) string) {}}
	h := linker(t, d)
	ask(t, "link")
	if got := h.waitFor("link_failed", nil); got["error"] != errCodeOver.Error() || got["again"] != true {
		t.Error("said:", got)
	}
}

// Before Discord has said READY, what the app asks at its start waits for it.
func TestAsksAfterReady(t *testing.T) {
	h := setup(t)
	h.signIn()
	h.f.mu.Lock()
	h.f.early, h.f.calls = true, nil
	h.f.mu.Unlock()
	done := make(chan error)
	go func() { _, err := do(request{ID: 3, Op: "history", Chat: chatID(serverID, chanID)}); done <- err }()
	time.Sleep(120 * time.Millisecond)
	if h.f.called("messages") {
		t.Error("asked before READY")
	}
	h.f.mu.Lock()
	h.f.early = false
	h.f.mu.Unlock()
	if err := <-done; err != nil {
		t.Error(err)
	}
}

// Discord turning the session away in the very moment it is taken into use: neither signed in nor "signed in, then not".
func TestTurnedAwayRightBehindReady(t *testing.T) {
	d := &standIn{then: approved}
	d.answers = []func(http.ResponseWriter){d.session}
	h := linker(t, d)
	h.f.behind = &discordgo.InvalidAuth{}
	ask(t, "link")
	got := h.waitFor("link_failed", nil)
	links.Wait()
	if got["error"] != errCodeEnded.Error() || got["again"] != false || current() != nil || loadSession(sessionPath()) != nil || strings.Contains(h.told(), " linked") {
		t.Error("by code:", got, h.told())
	}
	h = setup(t)
	h.f.behind = &discordgo.InvalidAuth{}
	_, err := do(request{ID: 1, Op: "sign_in", Cookies: map[string]string{"token": "mfa.abcdefghijklmnopqrstuvwxyz0123456789"}})
	if err == nil || !strings.Contains(err.Error(), "did not take that token") || current() != nil {
		t.Error("by a browser's token:", err)
	}
}

// Switched off while Discord is making the session: the answer waits until that is signed out again.
func TestSwitchedOffWhileMade(t *testing.T) {
	d := &standIn{then: approved}
	asked := make(chan struct{})
	d.answers = []func(http.ResponseWriter){func(w http.ResponseWriter) { close(asked); time.Sleep(60 * time.Millisecond); d.session(w) }}
	h := linker(t, d)
	ask(t, "link")
	<-asked
	ask(t, "unlink")
	if !h.f.called("sign out") || current() != nil {
		t.Error("answered with a session left:", h.f.calls)
	}
}

// Discord's stand-in for the name of a channel the person may not see is shown nowhere.
func TestHiddenNames(t *testing.T) {
	h := setup(t)
	h.signIn()
	a := current()
	general := chatID(serverID, chanID)
	seen.toldChat(general)
	for _, ch := range h.f.guilds[serverID].Channels {
		if ch.ID == catID || ch.ID == chanID {
			ch.Name = hiddenName
		}
	}
	before := len(h.buf.lines())
	a.mutesChanged(serverID, false)
	a.onEvent(&discordgo.ChannelUpdate{Channel: h.f.Channel(chanID)})
	background.Wait()
	layout, err := a.cloneLayout(serverID)
	if err != nil {
		t.Fatal(err)
	}
	voice, err := do(request{ID: 4, Op: "voice_channels", Team: serverID})
	if err != nil {
		t.Fatal(err)
	}
	for what, said := range map[string]string{"events": encode(t, h.buf.lines()[before:]), "the copier": encode(t, layout), "voice": encode(t, voice), "a mention": names.channel(chanID)} {
		if strings.Contains(said, hiddenName) {
			t.Error(what, said)
		}
	}
}
