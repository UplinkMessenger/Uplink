package main

import (
	"errors"
	"net/http"
	"os"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/coder/websocket"
)

// linker is a helper whose sign-ins by code are answered by [d], and whose session is then the usual stand-in's.
func linker(t *testing.T, d *standIn) *harness {
	h := setup(t)
	d.t = t
	gateway, stop := d.start()
	first, from, use, pace := askFirst, codeFrom, useMade, linkPace
	askFirst, codeFrom, linkPace = (*codeClient).introduce, gateway, time.Millisecond
	useMade = func(c *codeClient, handler func(any)) client {
		h.f.token, h.f.handler = c.s.Token, handler
		return h.f
	}
	t.Cleanup(func() {
		replaceLink(nil)
		links.Wait()
		stop()
		askFirst, codeFrom, useMade, linkPace = first, from, use, pace
	})
	return h
}

func ask(t *testing.T, op string) {
	t.Helper()
	if got, err := do(request{ID: 1, Op: op, Try: 7}); got != nil || err != nil {
		t.Fatalf("%s: %v %v", op, got, err)
	}
}

// told are the names of what was said of a sign-in, in order.
func (h *harness) told() string {
	var out []string
	for _, m := range h.buf.lines() {
		if ev, _ := m["ev"].(string); strings.HasPrefix(ev, "link") || strings.HasPrefix(ev, "unlink") || ev == "qr" || ev == "connected" {
			out = append(out, ev)
		}
	}
	return strings.Join(out, " ")
}

func TestLinkAndSignOut(t *testing.T) {
	d := &standIn{then: approved}
	d.answers = []func(http.ResponseWriter){d.session}
	h := linker(t, d)
	ask(t, "link")
	h.waitFor("connected", nil)
	if got := h.told(); got != "qr link_scanned link_agreed linked connected" {
		t.Error("said:", got)
	}
	qr, scanned := h.events("qr")[0], h.events("link_scanned")[0]
	if url, _ := qr["url"].(string); !strings.HasPrefix(url, codeAddress) || qr["timeout"] != 1.0 || scanned["name"] != "someone" || qr["try"] != 7.0 || scanned["try"] != 7.0 {
		t.Error("the code:", qr, scanned)
	}
	links.Wait()
	if s := loadSession(sessionPath()); s == nil || s.Token != "the session" || !s.Own || s.Me != meID || time.Since(time.Unix(s.Made, 0)) > time.Minute {
		t.Fatalf("kept: %+v", s)
	}
	// Discord hears of the sign-out before the token is forgotten, and its closing the connection is not taken for the
	// session having ended.
	h.f.outNow = func() {
		if loadSession(sessionPath()) == nil {
			t.Error("forgotten before Discord was told")
		}
		h.f.handler(&discordgo.InvalidAuth{})
	}
	ask(t, "unlink")
	background.Wait()
	if _, err := os.Stat(sessionPath()); !os.IsNotExist(err) || !h.f.called("sign out") || len(h.events("unlinked")) != 0 {
		t.Error("signed out:", err, h.f.calls, h.told())
	}
}

// One taken from a browser is the browser's too: it is forgotten here and left alone at Discord.
func TestBrowsersSessionIsNotSignedOut(t *testing.T) {
	h := setup(t)
	h.signIn()
	if s := loadSession(sessionPath()); s == nil || s.Own {
		t.Fatalf("kept: %+v", s)
	}
	if got := current().endedWords(); got != wordsSignedOut {
		t.Error("its end:", got)
	}
	ask(t, "unlink")
	if h.f.called("sign out") {
		t.Error("the browser was signed out")
	}
}

func TestLinkLetGoOf(t *testing.T) {
	up := func(func(any), func(string) string) {} // the code stays up, unscanned
	d := &standIn{then: up}
	h := linker(t, d)
	ask(t, "link")
	h.waitFor("qr", nil)
	ask(t, "link") // another in its place
	deadline := time.Now().Add(5 * time.Second)
	for len(h.events("qr")) < 2 && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	ask(t, "link_cancel")
	links.Wait()
	if got := h.told(); got != "qr qr" || current() != nil {
		t.Error("said of what was let go of:", got)
	}
}

// Let go of while Discord is making the session: it comes all the same, and is ended there.
func TestLinkLetGoOfTooLate(t *testing.T) {
	d := &standIn{then: approved}
	asked, answer := make(chan struct{}), make(chan struct{})
	d.answers = []func(http.ResponseWriter){func(w http.ResponseWriter) { close(asked); <-answer; d.session(w) }}
	h := linker(t, d)
	ask(t, "link")
	<-asked
	ask(t, "link_cancel")
	close(answer)
	links.Wait()
	if !h.f.called("sign out") || current() != nil || loadSession(sessionPath()) != nil || strings.Contains(h.told(), "linked") {
		t.Error("a session was left:", h.f.calls, h.told())
	}
}

func TestLinkFailures(t *testing.T) {
	refused := func(say func(any), _ func(string) string) { say(map[string]string{"op": "cancel"}) }
	for name, one := range map[string]struct {
		then   func(func(any), func(string) string)
		answer func(http.ResponseWriter) // nil: the session
		open   error
		words  string // the whole, or where it ends in … how it begins
		again  bool
		left   bool // signed out at Discord again
	}{
		"turned down on the phone": {then: refused, words: errCodeRefused.Error(), again: true},
		"the ticket is not taken":  {then: approved, answer: says(404, `{"message":"…","code":20042}`), words: errCodeTicket.Error()},
		"refused in words":         {then: approved, answer: says(400, `{"message":"Invalid Form Body","code":50035,"errors":{"login":{"_errors":[{"code":"X","message":"New login location detected, please check your e-mail."}]}}}`), words: "Discord did not finish this sign-in. It says: “New login location detected, please check your e-mail.”…"},
		"refused without words":    {then: approved, answer: says(400, `{"message":"Invalid Form Body","code":50035,"errors":{}}`), words: errCodeEnded.Error()},
		"too many":                 {then: approved, answer: says(429, `{"message":"You are being rate limited.","retry_after":3600,"global":false}`), words: errCodeEnded.Error()},
		"Discord's own trouble":    {then: approved, answer: says(502, ``), words: errCodeEnded.Error()},
		"another kind of check":    {then: approved, answer: says(400, `{"captcha_key":["captcha-required"],"captcha_sitekey":"s","captcha_service":"other"}`), words: errCodeOther.Error()},
		"closed instead of READY":  {then: approved, open: websocket.CloseError{Code: 4003}, words: errCodeEnded.Error(), left: true},
		"not a session it takes":   {then: approved, open: discordgo.ErrInvalidSessionOnConnect, words: errCodeEnded.Error(), left: true},
		"the connection refused":   {then: approved, answer: says(403, `{"message":"internal network error","code":40333}`), words: wordsTurnedAway},
		"ended at once":            {then: approved, open: errBadToken, words: errCodeEnded.Error()},
		"no connection after it":   {then: approved, open: errors.New("dial tcp: no route"), words: "Discord could not be reached. Check the connection and try again.", again: true, left: true},
	} {
		t.Run(name, func(t *testing.T) {
			d := &standIn{then: one.then}
			d.answers = []func(http.ResponseWriter){d.session}
			if one.answer != nil {
				d.answers[0] = one.answer
			}
			h := linker(t, d)
			h.f.openErr = one.open
			ask(t, "link")
			got := h.waitFor("link_failed", nil)
			links.Wait()
			begins, cut := strings.CutSuffix(one.words, "…")
			if said := got["error"].(string); (said != one.words && !(cut && strings.HasPrefix(said, begins))) || got["again"] != one.again {
				t.Error("said:", got)
			}
			if one.open != nil && one.words == errCodeEnded.Error() && h.f.count("open") != 1 {
				t.Error("asked again although refused:", h.f.calls)
			}
			if h.f.called("sign out") != one.left || current() != nil || loadSession(sessionPath()) != nil {
				t.Error("left behind:", h.f.calls)
			}
		})
	}
}

// Before Discord has said what the account has, the app is not told "no servers": it would let go of what it keeps.
func TestServersNotKnownYet(t *testing.T) {
	h := setup(t)
	h.signIn()
	h.f.early = true
	if got, err := do(request{ID: 2, Op: "workspaces"}); err == nil {
		t.Error("servers before READY:", got)
	}
	if _, said := status()["workspaces"]; said {
		t.Error("servers in status before READY")
	}
	h.f.early = false
	if got, err := do(request{ID: 3, Op: "workspaces"}); err != nil || len(got.([]workspaceOut)) != 2 {
		t.Error("servers:", got, err)
	}
}

func TestHiddenCategoryIsNone(t *testing.T) {
	h := setup(t)
	h.signIn()
	for _, ch := range h.f.guilds[serverID].Channels {
		if ch.ID == catID {
			ch.Name = hiddenName
		}
	}
	got, err := current().channels(serverID)
	if err != nil {
		t.Fatal(err)
	}
	chans := got.([]channelOut)
	i := slices.IndexFunc(chans, func(c channelOut) bool { return c.Name == "sci-fi" })
	if i < 0 || chans[i].Category != "" || chans[i].CategoryID != "" || chans[i].CategoryPosition != -1 {
		t.Errorf("under a category nobody may see: %+v", chans)
	}
}

// The library may be connecting again just as the person signs out, and does not stop for it.
func TestStaysSignedOut(t *testing.T) {
	h := setup(t)
	h.signIn()
	a := current()
	ask(t, "unlink")
	background.Wait()
	h.f.mu.Lock()
	h.f.closed = false
	h.f.mu.Unlock()
	a.onEvent(&discordgo.Connect{})
	background.Wait()
	h.f.mu.Lock()
	defer h.f.mu.Unlock()
	if !h.f.closed || current() != nil {
		t.Error("a connection stayed after the sign-out")
	}
}
