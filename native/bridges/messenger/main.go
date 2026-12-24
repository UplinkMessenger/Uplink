// Uplink's Messenger helper (README.md, PROTOCOL.md). AGPL-3.0, as mautrix-meta, on whose messagix it is
// built.
//
// Matt, 2026-11-20: "Let's do the feasible ones but skip X and google voice". It signs in to the person's Facebook
// Messenger with the cookies of a browser signed in to it, behaves as messenger.com does, and speaks JSON lines over
// standard input and output in the shape every account helper shares (../ACCOUNT_HELPERS.md). Requests, each with
// an "id" its answer carries back:
//
//	{"id":1,"op":"status"}                                   → {"linked","connected","me","name","handle"}
//	{"id":2,"op":"sign_in","cookies":{"c_user":"…","xs":"…","datr":"…"},"site":"facebook"} → {"me","name","handle"}, and a "linked" event
//	{"id":3,"op":"unlink"}                                   → null; everything forgotten
//	{"id":4,"op":"chats"}                                    → [<chat>…]
//	{"id":5,"op":"history","chat":"…","before":"mid.$…"}     → {"messages":[…],"more":bool}
//	{"id":6,"op":"send","to":"…","text":"…","quote":{"id":"mid.$…"}} → {"id","ts"}
//	{"id":7,"op":"send_media","to":"…","path":"…","mime":"…","name":"…","text":"…"} → {"id","ts"}
//	{"id":8,"op":"read","to":"…","upto":"mid.$…"}            → null
//	{"id":9,"op":"react","to":"…","target":"mid.$…","emoji":"👍","remove":false} → null
//	{"id":10,"op":"delete","to":"…","target":"mid.$…"}       → null (your own message, unsent for everyone)
//	{"id":11,"op":"download","pointer":{…},"path":"…"}       → null once written
//	{"id":12,"op":"who","who":"…"}                           → {"id","name","handle","avatar"}
//
// Answers: {"id":1,"ok":true,"result":…} or {"id":1,"ok":false,"error":"…"}. Events, unasked, each with "ev": ready,
// linked, unlinked, connected, disconnected, chat, message, edited, deleted, reaction, receipt, name.
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/rs/zerolog"
	globallog "github.com/rs/zerolog/log"
	"go.mau.fi/util/exhttp"
	"go.mau.fi/whatsmeow"

	"go.mau.fi/mautrix-meta/pkg/messagix"
	"go.mau.fi/mautrix-meta/pkg/messagix/cookies"
	"go.mau.fi/mautrix-meta/pkg/messagix/dgw"
	"go.mau.fi/mautrix-meta/pkg/messagix/httpclient"
	"go.mau.fi/mautrix-meta/pkg/messagix/table"
	"go.mau.fi/mautrix-meta/pkg/messagix/types"
)

// quote is the message a `send` answers, by its id.
type quote struct {
	ID string `json:"id"`
}

// request is one line read from standard input. Each op reads the fields it needs and leaves the rest.
type request struct {
	Query   string            `json:"query"`
	ID      int64             `json:"id"`
	Op      string            `json:"op"`
	Cookies map[string]string `json:"cookies"`
	// Site says which site the cookies are from, "messenger" or "facebook", where the app knows: it is tried first
	// and the other one after it. Without it messenger.com is the first.
	Site string `json:"site"`
	// Agent is the name of the browser the cookies are from. It is taken and not used: the library goes by a browser's
	// name of its own, and Meta does not mind the difference.
	Agent   string          `json:"agent"`
	Chat    string          `json:"chat"`
	Before  string          `json:"before"`
	To      string          `json:"to"`
	Text    string          `json:"text"`
	Quote   *quote          `json:"quote"`
	Path    string          `json:"path"`
	Mime    string          `json:"mime"`
	Name    string          `json:"name"`
	Upto    string          `json:"upto"`
	Target  string          `json:"target"`
	Emoji   string          `json:"emoji"`
	Remove  bool            `json:"remove"`
	Pointer json.RawMessage `json:"pointer"`
	Who     string          `json:"who"`
}

// conn is one loading of Messenger's page and the live connection that follows it.
type conn struct {
	cli    *messagix.Client
	ctx    context.Context
	cancel context.CancelFunc

	// The encrypted side (e2ee.go), under e2mu: its client once made, whether connecting it has begun, and how
	// many times its device has been registered anew.
	e2mu      sync.Mutex
	e2        *whatsmeow.Client
	e2Started bool
	e2Tries   int

	// fetching is the chats whose missing messages are being asked for (moved.go), under fetchMu.
	fetchMu  sync.Mutex
	fetching map[int64]bool
}

// dir is where the session, the keys, the log and the pictures are kept (--dir); out is standard output, written a
// JSON line at a time under outLock. mu guards the session, the connection in use (cur), whether it is up, the book
// and when the session was last written. waiters, under waitMu, are the requests waiting for a stretch of history, by
// thread.
var (
	dir     string
	log     zerolog.Logger
	out     = json.NewEncoder(os.Stdout)
	outLock sync.Mutex

	mu        sync.Mutex
	sess      *session
	cur       *conn
	connected bool
	bk        *book
	// loaded is closed once the chats Messenger lists first have been taken in.
	loaded    = make(chan struct{})
	lastSaved time.Time
	// refusedAt is when a refusal of the live connection was last checked by loading the page again.
	refusedAt time.Time
	reloading atomic.Bool
	inflight  sync.WaitGroup

	waitMu  sync.Mutex
	waiters = map[int64][]*stretchWait{}
)

// How long a loading of the page is used before it is loaded again, as the website is by anyone who leaves it open:
// its tokens grow old.
const refreshEvery = 20 * time.Hour

// How often a refusal of the live connection is checked by loading the page again before it is believed.
const checkEvery = time.Hour

// say writes [v] to standard output as one JSON line. Nothing else writes there.
func say(v any) {
	outLock.Lock()
	defer outLock.Unlock()
	_ = out.Encode(v)
}

// event says [name] with [fields] beside "ev".
func event(name string, fields map[string]any) {
	m := map[string]any{"ev": name}
	for k, v := range fields {
		m[k] = v
	}
	say(m)
}

// main takes up the kept session, if there is one, then answers the requests on standard input, each in its own
// goroutine, until Uplink closes it; the session is written a last time on the way out.
func main() {
	flag.StringVar(&dir, "dir", "", "where the Messenger session is kept")
	flag.Parse()
	if dir == "" {
		fmt.Fprintln(os.Stderr, "--dir is needed")
		os.Exit(2)
	}
	_ = os.MkdirAll(dir, 0o700)
	// The log goes to standard error (Uplink's developer log) and messenger.log beside the session; never stdout.
	// Info level: messagix says what a message holds only at trace level.
	logFile := openLog("messenger.log")
	defer logFile.Close()
	log = zerolog.New(quietLog{zerolog.MultiLevelWriter(os.Stderr, logFile)}).With().Timestamp().Logger().Level(zerolog.InfoLevel)
	globallog.Logger = log
	out.SetEscapeHTML(false)

	// A request is one line, 8 MB at most.
	scan := bufio.NewScanner(os.Stdin)
	scan.Buffer(make([]byte, 1<<20), 8<<20)
	// Uplink's key for the session file comes before anything else (seal.go).
	takeSealKey(scan)
	mu.Lock()
	sess = loadSession(dir)
	linked := sess != nil
	mu.Unlock()
	event("ready", map[string]any{"linked": linked})
	if linked {
		go resume()
	}

	for scan.Scan() {
		r, err := parseRequest(scan.Bytes())
		if err != nil {
			continue
		}
		inflight.Add(1)
		go func() {
			defer guard("background")
			defer inflight.Done()
			handle(r)
		}()
	}
	// Uplink closed its end: the app is quitting. What was asked is answered first, for a few seconds at most.
	waited := make(chan struct{})
	go func() {
		defer guard("background")
		inflight.Wait()
		close(waited)
	}()
	select {
	case <-waited:
	case <-time.After(3 * time.Second):
	}
	mu.Lock()
	c := cur
	cur = nil
	mu.Unlock()
	if c != nil {
		keep(c, true)
		c.stop()
	}
	closeKeys()
}

// parseRequest reads one line as a request. A line that is not JSON, or names no op, is an error (and is skipped).
func parseRequest(line []byte) (request, error) {
	var r request
	err := json.Unmarshal(line, &r)
	if err == nil && r.Op == "" {
		err = errors.New("no op")
	}
	return r, err
}

// answer is the line that answers request [id]: its result, or what went wrong.
func answer(id int64, result any, err error) map[string]any {
	if err != nil {
		return map[string]any{"id": id, "ok": false, "error": err.Error()}
	}
	return map[string]any{"id": id, "ok": true, "result": result}
}

// handle does what [r] asks and says its answer.
func handle(r request) {
	result, err := safely(r.Op, func() (any, error) { return do(r) })
	say(answer(r.ID, result, err))
}

// bg is a context with no end that carries the helper's log.
func bg() context.Context { return log.WithContext(context.Background()) }

// --- cookies and signing in -----------------------------------------------------------------------------------------

// platformOf is the site a name stands for: Facebook where it says so, Messenger for anything else ("" too).
func platformOf(site string) types.Platform {
	if strings.Contains(strings.ToLower(site), "facebook") {
		return types.Facebook
	}
	return types.Messenger
}

// siteOf is the site's address as a person knows it, for the words that send them to the browser.
func siteOf(p types.Platform) string {
	if p == types.Facebook {
		return "facebook.com"
	}
	return "messenger.com"
}

// jar puts a browser's cookies, by name, into the library's jar for one of the two sites. Empty ones are left out.
func jar(platform types.Platform, values map[string]string) *cookies.Cookies {
	c := &cookies.Cookies{Platform: platform}
	typed := make(map[cookies.MetaCookieName]string, len(values))
	for k, v := range values {
		if k = strings.TrimSpace(k); k != "" && v != "" {
			typed[cookies.MetaCookieName(k)] = strings.TrimSpace(v)
		}
	}
	c.UpdateValues(typed)
	return c
}

// missingCookies says which of the cookies Messenger cannot do without are not among [values], in words, or nil.
func missingCookies(values map[string]string) error {
	missing := jar(types.Messenger, values).GetMissingCookieNames()
	if len(missing) == 0 {
		return nil
	}
	names := make([]string, len(missing))
	for i, n := range missing {
		names[i] = string(n)
	}
	sort.Strings(names)
	word := "These cookies are missing: "
	if len(names) == 1 {
		word = "This cookie is missing: "
	}
	return errors.New(word + strings.Join(names, ", ") + ". Copy them from messenger.com (or facebook.com) in a browser signed in to your account.")
}

// asked is what Meta wants of the person before it lets them on, and what they are to do about it on its site; both ""
// where it wants nothing. The session itself is not over: the same cookies work again once that is done.
func asked(err error) (what, todo string) {
	switch {
	case errors.Is(err, httpclient.ErrCheckpointRequired), errors.Is(err, httpclient.ErrChallengeRequired):
		return "Messenger is asking to confirm it is you.", "finish the check there"
	case errors.Is(err, httpclient.ErrConsentRequired):
		return "Messenger is asking you to agree to something first.", "answer it there"
	case errors.Is(err, httpclient.ErrAccountSuspended):
		return "Meta has suspended this account.", "see what it says there"
	}
	return "", ""
}

// refusal is why Messenger would not load, in words a person can act on, and whether the cookies are no use any
// more (fatal) or it is worth trying again. address is where Messenger sent the browser, where it said.
func refusal(err error, site string) (words string, fatal bool, address string) {
	address = httpclient.GetErrorRedirectURL(err)
	again := " Open " + site + " in the browser, "
	if what, todo := asked(err); what != "" {
		return what + again + todo + ", then copy the cookies again.", true, address
	}
	var ls *types.ErrorResponse
	switch {
	case errors.Is(err, httpclient.ErrTokenInvalidated):
		return "Messenger did not take these cookies: that browser session has ended or was signed out." + again + "sign in, then copy the cookies again.", true, address
	case errors.As(err, &ls) && ls.ErrorCode == 1357053:
		return "Messenger says this session is no longer signed in." + again + "sign in, then copy the cookies again.", true, address
	}
	return "Messenger could not be reached: " + err.Error(), false, address
}

// heldWords is what the app is told where Meta wants something of the person and the sign-in is kept meanwhile; "" for
// any other error.
func heldWords(err error, site string) string {
	what, todo := asked(err)
	if what == "" {
		return ""
	}
	return what + " Open " + site + " in the browser and " + todo + ". The sign-in is kept here, and is tried again when Uplink next starts."
}

// newClient makes the library's client for a site with a browser's cookies. Nothing is asked of Messenger yet.
func newClient(platform types.Platform, values map[string]string) *messagix.Client {
	return messagix.NewClient(jar(platform, values), log.With().Str("component", "messagix").Logger(),
		&messagix.Config{ClientSettings: exhttp.SensibleClientSettings})
}

// open loads Messenger's page with the cookies, as a browser opening the site does: who is signed in, and the table
// of the chats listed first.
func open(ctx context.Context, platform types.Platform, values map[string]string) (*conn, types.UserInfo, *table.LSTable, error) {
	cli := newClient(platform, values)
	user, tbl, err := cli.LoadMessagesPage(ctx)
	if err != nil {
		return nil, nil, nil, err
	}
	if user == nil || user.GetFBID() == 0 {
		return nil, nil, nil, httpclient.ErrUserIDIsZero
	}
	cctx, cancel := context.WithCancel(bg())
	return &conn{cli: cli, ctx: cctx, cancel: cancel}, user, tbl, nil
}

// loadPage is open, but for a test, which puts a page of its own making in its place.
var loadPage = open

// signIn answers `sign_in`: the cookies are checked by loading Messenger's page with them, whatever was signed in
// before is forgotten (but for the encrypted chats' keys, where it is the same account), and the new session is kept,
// said (`linked`) and connected.
func signIn(ctx context.Context, r request) (any, error) {
	if len(r.Cookies) == 0 {
		return nil, errors.New("No cookies were given. Copy them from messenger.com in a browser signed in to your account.")
	}
	if err := missingCookies(r.Cookies); err != nil {
		return nil, err
	}
	// The two sites' cookies have the same names, so which site a set is from cannot be told by looking: the one
	// the app names is tried, else messenger.com, and the other one only where the first says the session is not
	// its own.
	first := platformOf(r.Site)
	second := types.Facebook
	if first == types.Facebook {
		second = types.Messenger
	}
	var c *conn
	var user types.UserInfo
	var tbl *table.LSTable
	var err error
	var platform types.Platform
	for _, platform = range []types.Platform{first, second} {
		c, user, tbl, err = loadPage(ctx, platform, r.Cookies)
		if err == nil || !errors.Is(err, httpclient.ErrTokenInvalidated) {
			break
		}
		log.Info().Str("site", siteOf(platform)).Msg("the cookies are not this site's")
	}
	if err != nil {
		log.Err(err).Msg("sign in")
		// Where neither site knows the cookies, the person is sent to the one they are most likely from; a check or the
		// like is on the site that asked for it.
		where := platform
		if errors.Is(err, httpclient.ErrTokenInvalidated) {
			where = first
		}
		words, _, _ := refusal(err, siteOf(where))
		return nil, errors.New(words)
	}

	// Whatever was signed in before is put away first.
	mu.Lock()
	old := cur
	cur = nil
	mu.Unlock()
	if old != nil {
		old.stop()
	}
	me := idString(user.GetFBID())
	s := &session{Platform: platform.String(), Cookies: r.Cookies, Me: me, Name: user.GetName(), Handle: user.GetUsername()}
	if was := lastSession(dir); was != nil && was.Me == me {
		// The same account again: its device for encrypted chats is still good, and is not registered a second time.
		s.WADevice, s.Kinds = was.WADevice, was.Kinds
		letGo()
	} else if err := wipe(); err != nil {
		log.Err(err).Msg("forget the session before")
	}
	if err := saveSession(dir, s); err != nil {
		c.stop()
		return nil, fmt.Errorf("The session could not be kept: %w", err)
	}
	mu.Lock()
	sess = s
	mu.Unlock()
	who := map[string]any{"me": me, "name": s.Name, "handle": s.Handle}
	event("linked", who)
	adopt(c, user, tbl)
	return who, nil
}

// resume connects with the session kept, trying again while Messenger cannot be reached and giving up where Messenger
// will not have it: the session is over where the page says so, and is kept for the next start where Meta only wants
// something of the person first.
func resume() {
	defer guard("resume")
	wait := 2 * time.Second
	for {
		mu.Lock()
		s := sess
		busy := cur != nil
		mu.Unlock()
		if s == nil || busy {
			return
		}
		ctx, cancel := context.WithTimeout(bg(), 90*time.Second)
		site := siteOf(platformOf(s.Platform))
		c, user, tbl, err := loadPage(ctx, platformOf(s.Platform), s.Cookies)
		cancel()
		if err == nil {
			mu.Lock()
			still := sess == s && cur == nil
			mu.Unlock()
			if !still {
				c.stop()
				return
			}
			adopt(c, user, tbl)
			return
		}
		words, fatal, address := refusal(err, site)
		log.Err(err).Bool("fatal", fatal).Msg("load Messenger")
		if held := heldWords(err, site); held != "" {
			unlinked(nil, held, address, false)
			return
		}
		if fatal {
			unlinked(nil, words, address, true)
			return
		}
		time.Sleep(wait)
		wait = min(wait*2, 5*time.Minute)
	}
}

// adopt makes [c] the connection in use: the chats its page listed are said, then the live connection is opened.
func adopt(c *conn, user types.UserInfo, tbl *table.LSTable) {
	me := user.GetFBID()
	mu.Lock()
	cur = c
	if bk == nil || bk.me != me {
		bk = newBook(me)
		bk.avatar = avatarFile
		for k, v := range kindsKept() {
			if id, ok := parseID(k); ok {
				bk.kinds[id] = table.ThreadType(v)
			}
		}
	}
	// The page names the person; a name that changed is kept.
	if sess != nil && (sess.Name != user.GetName() || sess.Handle != user.GetUsername()) && user.GetName() != "" {
		sess.Name, sess.Handle = user.GetName(), user.GetUsername()
	}
	mu.Unlock()
	if tbl != nil {
		c.take(tbl, true)
	}
	mu.Lock()
	if bk != nil {
		bk.pageRead(time.Now().UnixMilli())
	}
	select {
	case <-loaded:
	default:
		close(loaded)
	}
	mu.Unlock()
	keep(c, true)
	c.cli.SetEventHandler(c.onEvent)
	if err := c.cli.Connect(c.ctx); err != nil {
		log.Err(err).Msg("connect")
	}
	time.AfterFunc(refreshEvery, func() { reload(c, "the page is 20 hours old") })
}

// current is whether [c] is still the connection in use: one replaced or signed out is no longer listened to.
func (c *conn) current() bool {
	mu.Lock()
	defer mu.Unlock()
	return cur == c
}

// stop closes [c]'s connections. It is not called with mu held.
func (c *conn) stop() {
	c.cli.SetEventHandler(nil)
	c.cancel()
	c.cli.Disconnect()
	c.e2mu.Lock()
	e2 := c.e2
	c.e2 = nil
	c.e2mu.Unlock()
	if e2 != nil {
		e2.Disconnect()
	}
}

// setConnected notes whether [c]'s live connection is up, and says `connected` or `disconnected` when that changes.
func setConnected(c *conn, now bool) {
	mu.Lock()
	if cur != c || connected == now {
		mu.Unlock()
		return
	}
	connected = now
	mu.Unlock()
	if now {
		event("connected", nil)
	} else {
		event("disconnected", nil)
	}
}

// reload loads Messenger's page again and connects anew, as reloading the tab does: for a page grown old, or a
// connection Messenger will not sync.
func reload(c *conn, why string) {
	defer guard("reload")
	if !c.current() || !reloading.CompareAndSwap(false, true) {
		return
	}
	defer reloading.Store(false)
	log.Info().Str("why", why).Msg("loading Messenger's page again")
	keep(c, true)
	setConnected(c, false)
	mu.Lock()
	if cur != c {
		mu.Unlock()
		return
	}
	cur = nil
	mu.Unlock()
	c.stop()
	resume()
}

// checkRefusal is whether a refusal of the live connection is to be checked by loading the page again, which says for
// certain whether the session is over, and why. Once an hour at most: refused again within that, it is believed.
func checkRefusal(now time.Time) bool {
	mu.Lock()
	defer mu.Unlock()
	if !refusedAt.IsZero() && now.Sub(refusedAt) < checkEvery {
		return false
	}
	refusedAt = now
	return true
}

// unlinked is Messenger not letting the session go on: the app is told why. Where it is [over] the sign-in is
// forgotten; else (a check to finish first) it is kept, for the next start.
func unlinked(c *conn, words, address string, over bool) {
	defer guard("unlinked")
	mu.Lock()
	if c != nil && cur != c {
		mu.Unlock()
		return
	}
	old := cur
	cur = nil
	was := connected
	connected = false
	mu.Unlock()
	if old != nil {
		old.stop()
	}
	if !over {
		letGo()
	} else if err := endSession(); err != nil {
		log.Err(err).Msg("forget after Messenger ended the session")
	}
	if was {
		event("disconnected", nil)
	}
	fields := map[string]any{"error": words}
	if address != "" {
		fields["url"] = address
	}
	event("unlinked", fields)
}

// letGo puts down the session in use and what is remembered of its chats. What is kept on disk stays. Called with no
// connection in use.
func letGo() {
	mu.Lock()
	sess = nil
	bk = nil
	connected = false
	loaded = make(chan struct{})
	refusedAt = time.Time{}
	mu.Unlock()
	closeKeys()
}

// endSession forgets a sign-in Meta ended: the cookies and the connection's state. The encrypted chats' keys stay, with
// whose they are and the device's number, because the next sign-in is most likely the same account's: a device
// registered anew is one more on the account, and cannot read what was sealed for the one before. Another account's
// sign-in removes them, as does signing out here (wipe). The pictures stay too, for the chats the app still shows.
func endSession() error {
	mu.Lock()
	s := sess
	mu.Unlock()
	letGo()
	halves(sessionPath(dir))
	if s == nil {
		return dropSession(dir)
	}
	err := saveSession(dir, &session{Platform: s.Platform, Me: s.Me, WADevice: s.WADevice, Kinds: s.Kinds})
	if err != nil {
		// The cookies are not left behind, whatever becomes of the rest.
		_ = dropSession(dir)
	}
	return err
}

// wipe forgets everything kept: the session, the encrypted chats' keys, the pictures, and what is remembered of
// chats. Called with no connection in use.
func wipe() error {
	letGo()
	for _, suffix := range []string{"", "-wal", "-shm"} {
		_ = os.Remove(keysPath() + suffix)
	}
	_ = os.RemoveAll(avatarDir())
	// A session half written holds the cookies too; the log names chats and people by id, and is emptied (the helper
	// keeps writing to the same file).
	halves(sessionPath(dir))
	_ = os.Truncate(filepath.Join(dir, "messenger.log"), 0)
	return dropSession(dir)
}

// keep writes the session: the cookies as Messenger last set them, messagix's state, and the kinds of threads met.
// It is written once a minute at most unless [now].
func keep(c *conn, now bool) {
	mu.Lock()
	defer mu.Unlock()
	if sess == nil || (cur != c && cur != nil) || (!now && time.Since(lastSaved) < time.Minute) {
		return
	}
	lastSaved = time.Now()
	// A set Messenger has just taken the sign-in out of is not kept over one that still has it: the page is loaded with
	// the older one, and says for certain whether the session is over.
	if held := c.cli.GetCookies(); held.IsLoggedIn() && held.GetUserID() != 0 {
		fresh := map[string]string{}
		for k, v := range held.GetAll() {
			fresh[string(k)] = v
		}
		sess.Cookies = fresh
	}
	if state, err := c.cli.DumpState(); err == nil && state != nil {
		sess.State = state
	}
	if bk != nil {
		bk.mu.Lock()
		sess.Kinds = make(map[string]int64, len(bk.kinds))
		for k, v := range bk.kinds {
			sess.Kinds[idString(k)] = int64(v)
		}
		bk.mu.Unlock()
	}
	if err := saveSession(dir, sess); err != nil {
		log.Err(err).Msg("keep the session")
	}
}

// --- what Messenger says ----------------------------------------------------------------------------------------------

// onEvent is the library's handler: a table of rows is taken in, and what it says of the connection is passed on
// or acted on (the page loaded again, or the session ended where Messenger signed it out).
func (c *conn) onEvent(ctx context.Context, raw any) {
	defer guard("onEvent")
	if !c.current() {
		return
	}
	switch evt := raw.(type) {
	case *table.LSTable:
		c.take(evt, false)
	case *messagix.ConnectedEvent, *messagix.ReconnectedEvent:
		setConnected(c, true)
		go c.startKeys()
	case *messagix.CookiesUpdatedEvent:
		keep(c, true)
	case *messagix.TransientDisconnectEvent:
		log.Info().AnErr("why", evt.Err).Msg("Messenger's connection dropped")
		setConnected(c, false)
		switch {
		case errors.Is(evt.Err, messagix.ErrFatalSocketSyncError):
			// Trying the same connection again fails the same way until the page is loaded again.
			go reload(c, "Messenger would not sync")
		case dgw.IsUnauthorized(evt.Err) && checkRefusal(time.Now()):
			// Refused before it was open: the library goes on trying with this page's tokens. A page loaded anew has new
			// ones, or says that the session is over.
			go reload(c, "the live connection was refused")
		}
	case *messagix.PermanentErrorEvent:
		log.Err(evt.Err).Msg("Messenger closed the connection for good")
		if dgw.IsUnauthorized(evt.Err) {
			if checkRefusal(time.Now()) {
				go reload(c, "the live connection was refused")
				return
			}
			site := siteOf(c.cli.GetPlatform())
			go unlinked(c, "Messenger signed this session out. Open "+site+" in the browser, sign in, then copy the cookies again.", "", true)
			return
		}
		setConnected(c, false)
		go func() {
			defer guard("background")
			time.Sleep(30 * time.Second)
			reload(c, "the connection was closed for good")
		}()
	default:
		log.Warn().Type("kind", raw).Msg("an event from messagix that is not known")
	}
}

// take takes in a table: the app is told what it says, and whoever asked for a stretch of history is handed it.
func (c *conn) take(tbl *table.LSTable, first bool) {
	mu.Lock()
	b := bk
	mu.Unlock()
	if b == nil {
		return
	}
	res := b.apply(tbl)
	for _, e := range res.Events {
		event(e.Name, e.Fields)
	}
	for k, up := range res.Upserts {
		if up != nil && up.Range != nil {
			handStretch(b.keyOf(k), up)
		}
	}
	for _, r := range res.Ranges {
		endStretch(b.keyOf(r.ThreadKey), r.TimestampMS)
	}
	if !first {
		for _, k := range b.behind(tbl) {
			go c.catchUp(b, k)
		}
		c.cli.PostHandlePublishResponse(tbl)
		keep(c, false)
	}
}

// keyOf is key, for a caller that does not hold the book's lock.
func (b *book) keyOf(k int64) int64 {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.key(k)
}

// stretchWait is a request (ask) waiting for Messenger to send a stretch of a thread: the one before [before] (ms), or
// the newest where it is 0.
type stretchWait struct {
	before int64
	ch     chan *table.UpsertMessages
}

// awaitStretch begins waiting for a stretch of thread [k]. It is called before the task that asks for one is sent,
// so the answer cannot slip by; the caller ends the wait with dropWait.
func awaitStretch(k, before int64) *stretchWait {
	w := &stretchWait{before: before, ch: make(chan *table.UpsertMessages, 1)}
	waitMu.Lock()
	waiters[k] = append(waiters[k], w)
	waitMu.Unlock()
	return w
}

// dropWait ends a wait, answered or not.
func dropWait(k int64, w *stretchWait) {
	waitMu.Lock()
	defer waitMu.Unlock()
	list := waiters[k]
	for i, x := range list {
		if x == w {
			waiters[k] = append(list[:i:i], list[i+1:]...)
			break
		}
	}
	if len(waiters[k]) == 0 {
		delete(waiters, k)
	}
}

// handStretch hands a stretch Messenger sent of thread [k] to whoever waits for it. A waiter's channel holds one,
// and a waiter handed its stretch is taken off the list, so this never blocks.
func handStretch(k int64, up *table.UpsertMessages) {
	waitMu.Lock()
	defer waitMu.Unlock()
	rest := waiters[k][:0:0]
	for _, w := range waiters[k] {
		// A stretch that starts after the message asked about is some other one (the newest, sent unasked).
		if w.before != 0 && up.Range.MaxTimestampMsTemplate > w.before {
			rest = append(rest, w)
			continue
		}
		w.ch <- up
	}
	waiters[k] = rest
}

// endStretch is Messenger saying there is nothing before the time asked about.
func endStretch(k, ts int64) {
	waitMu.Lock()
	defer waitMu.Unlock()
	rest := waiters[k][:0:0]
	for _, w := range waiters[k] {
		if w.before != ts {
			rest = append(rest, w)
			continue
		}
		w.ch <- nil
	}
	waiters[k] = rest
}

// --- requests -------------------------------------------------------------------------------------------------------

var errNotLinked = errors.New("not signed in to Messenger")

// linkedConn is the connection in use and its book, once Messenger's page has loaded.
func linkedConn(ctx context.Context) (*conn, *book, error) {
	mu.Lock()
	s, wait := sess, loaded
	mu.Unlock()
	if s == nil {
		return nil, nil, errNotLinked
	}
	select {
	case <-wait:
	case <-ctx.Done():
	case <-time.After(20 * time.Second):
	}
	mu.Lock()
	defer mu.Unlock()
	if sess == nil {
		return nil, nil, errNotLinked
	}
	if cur == nil || bk == nil {
		return nil, nil, errors.New("Messenger is not connected yet; try again in a moment")
	}
	return cur, bk, nil
}

// status answers `status`: whether anyone is signed in, whether the live connection is up, and who it is.
func status() map[string]any {
	mu.Lock()
	defer mu.Unlock()
	if sess == nil {
		return map[string]any{"linked": false, "connected": false, "me": "", "name": "", "handle": ""}
	}
	return map[string]any{"linked": true, "connected": connected && cur != nil, "me": sess.Me, "name": sess.Name, "handle": sess.Handle}
}

// do answers one request within a time limit: a minute, or nearly three for a sign-in or a file. Every op but
// status, sign_in and unlink needs the connection in use, and waits a while for Messenger's page to load.
func do(r request) (any, error) {
	limit := 60 * time.Second
	if r.Op == "download" || r.Op == "send_media" || r.Op == "sign_in" {
		limit = 170 * time.Second
	}
	ctx, cancel := context.WithTimeout(bg(), limit)
	defer cancel()
	if r.Op != "status" {
		began := time.Now()
		log.Info().Str("op", r.Op).Int64("req", r.ID).Msg("asked")
		defer func() { log.Info().Str("op", r.Op).Int64("req", r.ID).Dur("took", time.Since(began)).Msg("answered") }()
	}
	switch r.Op {
	case "status":
		return status(), nil
	case "sign_in":
		return signIn(ctx, r)
	case "unlink":
		// Only this helper forgets; the browser's own session is not signed out.
		mu.Lock()
		old := cur
		cur = nil
		mu.Unlock()
		if old != nil {
			old.stop()
		}
		return nil, wipe()
	}
	c, b, err := linkedConn(ctx)
	if err != nil {
		return nil, err
	}
	switch r.Op {
	case "chats":
		return b.chats(), nil
	case "history":
		return history(ctx, c, b, r.Chat, r.Before)
	case "send":
		return send(ctx, c, b, r.To, r.Text, r.Quote, 0)
	case "send_media":
		return sendMedia(ctx, c, b, r)
	case "read":
		return nil, read(ctx, c, b, r.To, r.Upto)
	case "react":
		return nil, react(ctx, c, b, r.To, r.Target, r.Emoji, r.Remove)
	case "delete":
		return nil, unsend(ctx, c, b, r.To, r.Target)
	case "download":
		return nil, download(ctx, c, r.Pointer, r.Path)
	case "lookup":
		return lookupUsers(ctx, c, b, r.Query)
	case "open":
		return openDirect(ctx, c, b, r.Who)
	case "who":
		return who(ctx, c, b, r.Who)
	}
	return nil, fmt.Errorf("unknown op %q", r.Op)
}

// kindsKept is the thread kinds the session holds. Called with mu held.
func kindsKept() map[string]int64 {
	if sess == nil {
		return nil
	}
	return sess.Kinds
}
