package main

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/coder/websocket"
)

// standIn is Discord's half of a sign-in by code: the connection the code comes over, and the two requests beside it.
type standIn struct {
	t        *testing.T
	badPrint bool
	then     func(say func(any), seal func(string) string) // what follows once the code is up
	answers  []func(http.ResponseWriter)                   // what each exchange is answered with, in turn

	mu     sync.Mutex
	asked  []http.Header // of each exchange
	sealed string
	beats  atomic.Int32
	conns  atomic.Int32
}

func (d *standIn) start() (gateway string, stop func()) {
	mux := http.NewServeMux()
	mux.HandleFunc("/gateway", d.gateway)
	mux.HandleFunc("/experiments", func(w http.ResponseWriter, r *http.Request) {
		http.SetCookie(w, &http.Cookie{Name: "__visitor", Value: "one", Path: "/"})
		_, _ = w.Write([]byte(`{"fingerprint":"a-visitor.print","assignments":[]}`))
	})
	mux.HandleFunc("/login", func(w http.ResponseWriter, r *http.Request) {
		var body struct{ Ticket string }
		if json.NewDecoder(r.Body).Decode(&body); body.Ticket != "a ticket" {
			d.t.Error("the ticket was not passed on")
		}
		d.mu.Lock()
		n := len(d.asked)
		d.asked = append(d.asked, r.Header.Clone())
		d.mu.Unlock()
		if n >= len(d.answers) {
			d.t.Error("asked once too often")
			w.WriteHeader(500)
			return
		}
		d.answers[n](w)
	})
	srv := httptest.NewUnstartedServer(mux)
	srv.Config.ConnState = func(_ net.Conn, s http.ConnState) {
		if s == http.StateNew {
			d.conns.Add(1)
		}
	}
	srv.Start()
	api, login := discordgo.EndpointAPI, discordgo.EndpointRemoteAuthLogin
	discordgo.EndpointAPI, discordgo.EndpointRemoteAuthLogin = srv.URL+"/", srv.URL+"/login"
	return "ws" + strings.TrimPrefix(srv.URL, "http") + "/gateway", func() {
		discordgo.EndpointAPI, discordgo.EndpointRemoteAuthLogin = api, login
		srv.Close()
	}
}

func (d *standIn) gateway(w http.ResponseWriter, r *http.Request) {
	c, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
	if err != nil {
		return
	}
	defer c.CloseNow()
	ctx := r.Context()
	say := func(v any) { b, _ := json.Marshal(v); _ = c.Write(ctx, websocket.MessageText, b) }
	hear := func() map[string]string {
		for {
			_, b, err := c.Read(ctx)
			if err != nil {
				return nil
			}
			var m map[string]string
			_ = json.Unmarshal(b, &m)
			if m["op"] != "heartbeat" {
				return m
			}
			d.beats.Add(1)
		}
	}
	say(map[string]any{"op": "hello", "heartbeat_interval": 20, "timeout_ms": 1000})
	raw, _ := base64.StdEncoding.DecodeString(hear()["encoded_public_key"])
	pub, err := x509.ParsePKIXPublicKey(raw)
	if err != nil {
		d.t.Error("the public key can't be read:", err)
		return
	}
	seal := func(s string) string {
		b, _ := rsa.EncryptOAEP(sha256.New(), rand.Reader, pub.(*rsa.PublicKey), []byte(s), nil)
		return base64.StdEncoding.EncodeToString(b)
	}
	d.mu.Lock()
	d.sealed = seal("the session")
	d.mu.Unlock()
	say(map[string]string{"op": "nonce_proof", "encrypted_nonce": seal("a nonce")})
	if m := hear(); m["op"] != "nonce_proof" || m["nonce"] != base64.RawURLEncoding.EncodeToString([]byte("a nonce")) {
		d.t.Error("the nonce did not come back:", m)
	}
	print := sha256.Sum256(raw)
	if d.badPrint {
		print[0]++
	}
	say(map[string]string{"op": "pending_remote_init", "fingerprint": base64.RawURLEncoding.EncodeToString(print[:])})
	if d.then != nil {
		d.then(say, seal)
		hear() // until the client goes
		return
	}
	time.Sleep(950 * time.Millisecond) // until its time is over
	_ = c.Close(websocket.StatusNormalClosure, "")
}

// approved is the phone's side: scanned, then approved.
func approved(say func(any), seal func(string) string) {
	say(map[string]string{"op": "pending_ticket", "encrypted_user_payload": seal("1:0:abc:someone")})
	say(map[string]string{"op": "pending_login", "ticket": "a ticket"})
}

func (d *standIn) session(w http.ResponseWriter) {
	d.mu.Lock()
	defer d.mu.Unlock()
	_ = json.NewEncoder(w).Encode(map[string]string{"encrypted_token": d.sealed})
}

func says(status int, body string) func(http.ResponseWriter) {
	return func(w http.ResponseWriter) { w.WriteHeader(status); _, _ = w.Write([]byte(body)) }
}

var wantsCheck = says(400, `{"captcha_key":["captcha-required"],"captcha_sitekey":"a-site","captcha_service":"hcaptcha","captcha_session_id":"a-session","captcha_rqdata":"some \"</script>\" data","captcha_rqtoken":"a-token"}`)

// signs runs one sign-in against [d]: the client, what the app heard, and how it ended.
func signs(d *standIn, person func(address string)) (*codeClient, []string, error) {
	gateway, stop := d.start()
	defer stop()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	c, err := newCodeClient()
	if err != nil {
		d.t.Fatal(err)
	}
	if err := c.introduce(ctx); err != nil {
		d.t.Error("introduce:", err)
	}
	var heard []string
	err = c.signIn(ctx, gateway, codeSteps{
		Ready:   func(a string, l time.Duration) { heard = append(heard, "ready "+a[:len(codeAddress)]+" "+l.String()) },
		Scanned: func(n string) { heard = append(heard, "scanned "+n) },
		Agreed:  func() { heard = append(heard, "agreed") },
		Check:   func(address string) { heard = append(heard, "check"); go person(address) },
	})
	return c, heard, err
}

func post(t *testing.T, address, origin, answer string) int {
	r, _ := http.NewRequest(http.MethodPost, address, strings.NewReader(`{"answer":"`+answer+`"}`))
	r.Header.Set("Origin", origin)
	resp, err := http.DefaultClient.Do(r)
	if err != nil {
		t.Error(err)
		return 0
	}
	resp.Body.Close()
	return resp.StatusCode
}

func TestCodeSignIn(t *testing.T) {
	d := &standIn{t: t, then: approved}
	d.answers = []func(http.ResponseWriter){d.session}
	c, heard, err := signs(d, nil)
	if err != nil || c.s.Token != "the session" || c.s.Identify.Token != "the session" || strings.Join(heard, "|") != "ready https://discord.com/ra/ 1s|scanned someone|agreed" {
		t.Errorf("got %q %v %v", c.s.Token, heard, err)
	}
	for name, one := range map[string]struct {
		d    *standIn
		want error
	}{
		"turned down on the phone": {&standIn{t: t, then: func(say func(any), _ func(string) string) { say(map[string]string{"op": "cancel"}) }}, errCodeRefused},
		"ran out":                  {&standIn{t: t}, errCodeOver},
		"the ticket is not taken":  {&standIn{t: t, then: approved, answers: []func(http.ResponseWriter){says(404, `{"message":"Invalid remote authentication ticket","code":20042}`)}}, errCodeTicket},
		"suspended":                {&standIn{t: t, then: approved, answers: []func(http.ResponseWriter){says(403, `{"suspended_user_token":"a-secret"}`)}}, errCodeSuspended},
	} {
		c, _, err := signs(one.d, nil)
		if !errors.Is(err, one.want) || c.s.Token != "" || strings.Contains(err.Error(), "a-secret") {
			t.Errorf("%s: %v, holding %q", name, err, c.s.Token)
		}
	}
	if _, heard, err := signs(&standIn{t: t, badPrint: true}, nil); err == nil || len(heard) != 0 {
		t.Error("a code for another key was shown:", heard, err)
	}
}

// Discord sees one client from the first request to the last: the same names, launch, cookies and connection, before
// and after the person's check and in the session's own first words.
func TestCodeCheckAndOneClient(t *testing.T) {
	d := &standIn{t: t, then: approved}
	d.answers = []func(http.ResponseWriter){wantsCheck, d.session}
	page := ""
	beats := int32(0)
	c, heard, err := signs(d, func(address string) {
		at, _, _ := strings.Cut(strings.TrimPrefix(address, "http://"), "/")
		if !strings.HasPrefix(at, "127.0.0.1:") {
			t.Error("the check's page is not on this computer alone:", address)
		}
		resp, err := http.Get(address)
		if err != nil {
			t.Error(err)
			return
		}
		b, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		page = string(b)
		// Someone else's page, a guessed address, another name for this computer: none can answer or read it.
		if got := post(t, address, "https://example.com", "forged"); got != 400 {
			t.Error("another site's page could answer:", got)
		}
		if got := post(t, address+"x", "http://"+at, "forged"); got != 404 {
			t.Error("a guessed address could answer:", got)
		}
		r, _ := http.NewRequest(http.MethodGet, address, nil)
		r.Host = "example.com"
		if resp, err := http.DefaultClient.Do(r); err != nil || resp.StatusCode != 404 {
			t.Error("another name for this computer could read it")
		}
		beats = d.beats.Load()
		time.Sleep(150 * time.Millisecond) // a person takes a while: the connection must go on beating
		beats = d.beats.Load() - beats
		if got := post(t, address, "http://"+at, "done by the person"); got != 204 {
			t.Error("the page's own answer:", got)
		}
	})
	if err != nil || c.s.Token != "the session" || len(d.asked) != 2 || heard[len(heard)-1] != "check" {
		t.Fatalf("got %q %v %v after %d requests", c.s.Token, heard, err, len(d.asked))
	}
	if !strings.Contains(page, `site = "a-site"`) || !strings.Contains(page, "hcaptcha") || strings.Contains(page, `"</script>" data`) {
		t.Error("the page:", page)
	}
	if beats < 3 {
		t.Error("the connection fell silent during the check:", beats, "beats")
	}
	if h := d.asked[1]; h.Get("X-Captcha-Key") != "done by the person" || h.Get("X-Captcha-Session-Id") != "a-session" || h.Get("X-Captcha-Rqtoken") != "a-token" {
		t.Error("the check's answer was not sent back whole:", h)
	}
	for i, h := range d.asked {
		if h.Get("Authorization") != "" || h.Get("X-Fingerprint") != "a-visitor.print" || h.Get("Cookie") != "__visitor=one" || h.Get("Referer") != loginPage {
			t.Errorf("request %d: %v", i, h)
		}
	}
	if a, b := d.asked[0].Get("X-Super-Properties"), d.asked[1].Get("X-Super-Properties"); a == "" || a != b {
		t.Error("the two requests describe two clients")
	}
	if n := d.conns.Load(); n != 2 { // the code's, and one for every request
		t.Error("connections used:", n)
	}
	type names struct {
		OS, Browser string
		Launch      string `json:"client_launch_id"`
		Agent       string `json:"browser_user_agent"`
	}
	var made, used names
	raw, _ := base64.StdEncoding.DecodeString(d.asked[1].Get("X-Super-Properties"))
	_ = json.Unmarshal(raw, &made)
	raw, _ = json.Marshal(c.s.Identify.Properties)
	_ = json.Unmarshal(raw, &used)
	if made != used || made.Browser == "" || made.Launch == "" || made.Agent != d.asked[1].Get("User-Agent") {
		t.Errorf("made as %+v, used as %+v", made, used)
	}
	t.Logf("one client throughout: %s on %s, %s", used.Browser, used.OS, used.Agent)
}

func TestOnlyOneCheck(t *testing.T) {
	d := &standIn{t: t, then: approved, answers: []func(http.ResponseWriter){wantsCheck, wantsCheck}}
	c, _, err := signs(d, func(address string) {
		at, _, _ := strings.Cut(strings.TrimPrefix(address, "http://"), "/")
		post(t, address, "http://"+at, "done")
	})
	if !errors.Is(err, errCodeAgain) || c.s.Token != "" || len(d.asked) != 2 {
		t.Errorf("a second check: %v after %d requests", err, len(d.asked))
	}
	// Nobody does it: no session, and nothing asked again.
	d = &standIn{t: t, then: approved, answers: []func(http.ResponseWriter){wantsCheck}}
	gateway, stop := d.start()
	defer stop()
	ctx, cancel := context.WithCancel(context.Background())
	c, _ = newCodeClient()
	err = c.signIn(ctx, gateway, codeSteps{Ready: func(string, time.Duration) {}, Scanned: func(string) {}, Agreed: func() {}, Check: func(string) { cancel() }})
	if !errors.Is(err, context.Canceled) || c.s.Token != "" || len(d.asked) != 1 {
		t.Errorf("closed: %v after %d requests", err, len(d.asked))
	}
}
