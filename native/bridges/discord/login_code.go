package main

// Signing in with the code Discord's phone app scans ("remote auth": the one Discord's own login page shows). The person
// approves on their phone, Discord hands this helper a ticket, and the ticket buys a session of the helper's own.
// Nothing is typed, and no other program's session is used.

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/cookiejar"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/coder/websocket"
)

const (
	codeGateway = "wss://remote-auth-gateway.discord.gg/?v=2"
	codeAddress = "https://discord.com/ra/"
	loginPage   = "https://discord.com/login"

	codeTicketRefused = 20042 // "Invalid remote authentication ticket"
)

// Why a sign-in by code came to nothing. After those of the second group, trying again at once only makes Discord more careful.
var (
	errCodeRefused = errors.New("The sign-in was turned down on the phone.")
	errCodeOver    = errors.New("The code ran out before the sign-in was approved.")
	errCodeCheck   = errors.New("Discord's check was not finished, so there is no session.")

	errCodeOther     = errors.New("Discord asked for a check that can't be done here. Open Discord's own app and do what it asks, if it asks anything. Leave it for a few hours before you try again.")
	errCodeUnkept    = errors.New("The sign-in could not be kept on this device. Check that its disk isn't full before you try again.")
	errCodeAgain     = errors.New("Discord did not accept the check, and asked for another. Leave it for a few hours before you try again.")
	errCodeTicket    = errors.New("Discord would not finish this sign-in, although the phone approved it. That happens now and then. Leave it for a few hours before you try again.")
	errCodeSuspended = errors.New("Discord says this account is suspended. Open Discord's own app to see why.")
	errCodeEnded     = errors.New("Discord ended the new sign-in soon after it was made. Open Discord's own app and do what it asks, if it asks anything. Leave it for a few hours before you try again.")
)

// lateBy is what a code's own time may be passed by; the tests' own.
var lateBy = 5 * time.Second

// codeClient is the client a sign-in by code is made with, and its session then used by. Discord sees one client from
// the first request to the last: the same browser and system names (since late 2026 it ends a session made under one name
// and used under another), the same cookies, the same connection.
type codeClient struct {
	*discordClient
	print string // what Discord calls this client while nobody is signed in; "" where it did not say
}

func newCodeClient() (*codeClient, error) {
	// "none": with no token at all the library takes itself for a bot, and says so in every request.
	cli, err := newDiscordClient("none", nil, nil)
	if err != nil {
		return nil, err
	}
	c := &codeClient{discordClient: cli.(*discordClient)}
	c.take("")
	c.s.Client.Jar, err = cookiejar.New(nil)
	return c, err
}

// take has the client use the session [token] from here on.
func (c *codeClient) take(token string) { c.s.Token, c.s.Identify.Token = token, token }

// prepare asks what Discord's login page asks before it shows a code: the page itself, for the app's build number, and
// the name Discord gives a client nobody is signed in to. The cookies that come along are kept. A sign-in can go on
// without either.
func (c *codeClient) prepare(ctx context.Context) error {
	return errors.Join(c.s.LoadMainPage(ctx), c.introduce(ctx))
}

func (c *codeClient) introduce(ctx context.Context) error {
	where := discordgo.EndpointAPI + "experiments"
	body, err := c.s.RequestWithBucketID(http.MethodGet, where+"?with_guild_experiments=true", nil, where, discordgo.WithContext(ctx), discordgo.WithRetryOnRatelimit(false), discordgo.WithRestRetries(0), discordgo.WithHeader("Referer", loginPage),
		discordgo.WithHeader("X-Context-Properties", base64.StdEncoding.EncodeToString([]byte(`{"location":"Login"}`))))
	var got struct {
		Fingerprint string `json:"fingerprint"`
	}
	if err == nil {
		err = json.Unmarshal(body, &got)
	}
	c.print = got.Fingerprint
	return err
}

// redeem turns the ticket into the session's token, still sealed for the code's key. Where Discord wants a check first
// it says which; asked again with that check's [answer]. Once asked, Discord may make the session whatever becomes of
// [ctx], so the answer is waited for: a session nobody knew of could not be signed out.
func (c *codeClient) redeem(ctx context.Context, ticket string, done *check, answer string) (string, *check, error) {
	if ctx.Err() != nil {
		return "", nil, ctx.Err()
	}
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 30*time.Second)
	defer cancel()
	with := []discordgo.RequestOption{discordgo.WithContext(ctx), discordgo.WithRetryOnRatelimit(false), discordgo.WithRestRetries(0), discordgo.WithHeader("Referer", loginPage)}
	if c.print != "" {
		with = append(with, discordgo.WithHeader("X-Fingerprint", c.print))
	}
	if done != nil {
		with = append(with, discordgo.WithHeader("X-Captcha-Key", answer))
		if done.Session != "" {
			with = append(with, discordgo.WithHeader("X-Captcha-Session-Id", done.Session))
		}
		if done.Token != "" {
			with = append(with, discordgo.WithHeader("X-Captcha-Rqtoken", done.Token))
		}
	}
	body, err := c.s.RequestWithBucketID(http.MethodPost, discordgo.EndpointRemoteAuthLogin, map[string]string{"ticket": ticket}, discordgo.EndpointRemoteAuthLogin, with...)
	if err != nil {
		var asked check
		switch said := bodyOf(err); {
		case statusOf(err) == http.StatusBadRequest && json.Unmarshal([]byte(said), &asked) == nil && len(asked.Key) > 0:
			return "", &asked, nil
		case codeOf(err) == codeTicketRefused:
			return "", nil, errCodeTicket
		case strings.Contains(said, "suspended_user_token"): // which is a token: what Discord said is not passed on
			return "", nil, errCodeSuspended
		}
		return "", nil, err
	}
	var got struct {
		Token string `json:"encrypted_token"`
	}
	if err := json.Unmarshal(body, &got); err != nil || got.Token == "" {
		return "", nil, errors.New("Discord answered without a session.")
	}
	return got.Token, nil, nil
}

// codeSteps is what the app hears while a code is up.
type codeSteps struct {
	Ready   func(address string, lasts time.Duration)
	Scanned func(name string)
	Agreed  func()
	Check   func(address string) // the page the person does Discord's check on (login_check.go)
}

// signIn shows a code, waits for it to be scanned and approved, and leaves the client holding the new session.
func (c *codeClient) signIn(ctx context.Context, gateway string, steps codeSteps) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		return err
	}
	public, err := x509.MarshalPKIXPublicKey(key.Public())
	if err != nil {
		return err
	}
	open := func(sealed string) ([]byte, error) {
		raw, err := base64.StdEncoding.DecodeString(sealed)
		if err != nil {
			return nil, err
		}
		return rsa.DecryptOAEP(sha256.New(), nil, key, raw, nil)
	}
	head := http.Header{}
	for k, v := range discordgo.DroidWSHeaders {
		head.Set(k, v)
	}
	dial, stop := context.WithTimeout(ctx, 30*time.Second)
	defer stop()
	conn, _, err := websocket.Dial(dial, gateway, &websocket.DialOptions{HTTPClient: c.s.GatewayHTTPClient, HTTPHeader: head})
	if err != nil {
		return err
	}
	defer conn.CloseNow()
	conn.SetReadLimit(1 << 20)

	var writing sync.Mutex
	write := func(v any) error {
		b, err := json.Marshal(v)
		if err != nil {
			return err
		}
		writing.Lock()
		defer writing.Unlock()
		return conn.Write(ctx, websocket.MessageText, b)
	}
	var lasts time.Duration
	// A code whose connection has gone silent ends with its own time, and a few seconds more for Discord to say so.
	var late atomic.Bool
	stopLate := func() bool { return true }
	var shown time.Time
	for {
		_, data, err := conn.Read(ctx)
		if err != nil {
			if late.Load() {
				return errCodeOver
			}
			if ctx.Err() != nil {
				return ctx.Err()
			}
			// Discord closes a code's connection when its time is over, scanned or not. Any other end is told as it is.
			log.Warn().Err(err).Msg("the code's connection ended")
			if websocket.CloseStatus(err) != -1 && !shown.IsZero() && time.Since(shown) >= lasts*9/10 {
				return errCodeOver
			}
			return err
		}
		var m struct {
			Op          string `json:"op"`
			Every       int64  `json:"heartbeat_interval"`
			Timeout     int64  `json:"timeout_ms"`
			Nonce       string `json:"encrypted_nonce"`
			Fingerprint string `json:"fingerprint"`
			User        string `json:"encrypted_user_payload"`
			Ticket      string `json:"ticket"`
		}
		if err := json.Unmarshal(data, &m); err != nil {
			return err
		}
		switch m.Op {
		case "hello":
			lasts = time.Duration(m.Timeout) * time.Millisecond
			if lasts > 0 {
				over := time.AfterFunc(lasts+lateBy, func() { late.Store(true); cancel() })
				defer over.Stop()
				stopLate = over.Stop
			}
			if m.Every > 0 {
				go func() {
					defer guard("code heartbeat")
					beat := time.NewTicker(time.Duration(m.Every) * time.Millisecond)
					defer beat.Stop()
					for {
						select {
						case <-ctx.Done():
							return
						case <-beat.C:
							if write(map[string]string{"op": "heartbeat"}) != nil {
								return
							}
						}
					}
				}()
			}
			err = write(map[string]string{"op": "init", "encoded_public_key": base64.StdEncoding.EncodeToString(public)})
		case "nonce_proof":
			var nonce []byte
			if nonce, err = open(m.Nonce); err == nil {
				err = write(map[string]string{"op": "nonce_proof", "nonce": base64.RawURLEncoding.EncodeToString(nonce)})
			}
		case "pending_remote_init":
			// The code must stand for our key and no one else's.
			sum := sha256.Sum256(public)
			if m.Fingerprint != base64.RawURLEncoding.EncodeToString(sum[:]) {
				return errors.New("Discord answered with a code that is not for this sign-in.")
			}
			steps.Ready(codeAddress+m.Fingerprint, lasts)
			shown = time.Now()
		case "pending_ticket":
			// id:discriminator:avatar:username, to say whose phone it was.
			var who []byte
			if who, err = open(m.User); err == nil {
				name := ""
				if p := strings.SplitN(string(who), ":", 4); len(p) == 4 {
					name = p[3]
				}
				steps.Scanned(name)
			}
		case "pending_login":
			stopLate()
			steps.Agreed()
			// The connection stays open and beating until the session is here: Discord drops the ticket of one that falls
			// silent, and a check can take a person longer than that.
			go func() {
				defer guard("code connection")
				for {
					if _, _, err := conn.Read(ctx); err != nil {
						return
					}
				}
			}()
			sealed, err := c.exchange(ctx, m.Ticket, steps.Check)
			if err != nil {
				return err
			}
			token, err := open(sealed)
			if err != nil {
				return err
			}
			c.take(string(token))
			return nil
		case "cancel":
			return errCodeRefused
		}
		if err != nil {
			return err
		}
	}
}

// exchange is redeem, with the check in between where Discord wants one. Only ever one: a second means that Discord does
// not trust the first's answer, and more of them would only make it surer.
func (c *codeClient) exchange(ctx context.Context, ticket string, show func(address string)) (string, error) {
	sealed, asked, err := c.redeem(ctx, ticket, nil, "")
	if asked == nil {
		return sealed, err
	}
	if show == nil || asked.Service != "hcaptcha" {
		return "", errCodeOther
	}
	page, err := serveCheck(*asked)
	if err != nil {
		return "", err
	}
	defer page.close()
	show(page.address)
	answer := page.answered(ctx)
	if ctx.Err() != nil {
		return "", ctx.Err()
	}
	if answer == "" {
		return "", errCodeCheck
	}
	sealed, asked, err = c.redeem(ctx, ticket, asked, answer)
	if asked != nil {
		return "", errCodeAgain
	}
	return sealed, err
}
