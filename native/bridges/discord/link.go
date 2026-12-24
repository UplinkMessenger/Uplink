package main

// Signing in with a code, as the app asks for it: `link` puts a code up and answers at once, and what comes of it is said
// in events (PROTOCOL.md, Signing in with a code). How a session is made that way is login_code.go's.

import (
	"context"
	"errors"
	"maps"
	"sync"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/coder/websocket"
)

const (
	// linkWait bounds a whole sign-in: the code (Discord gives it about five minutes), the phone, and the check.
	linkWait = 15 * time.Minute
	// leaveWait bounds signing a session out at Discord.
	leaveWait = 8 * time.Second
)

// linking is one sign-in by code.
type linking struct {
	try  int // the app's own number for it, given back with all that is said of it
	stop context.CancelFunc
	done chan struct{} // closed as it has ended
	made bool          // Discord has handed the session over: it is finished whatever the app says
	// The phone has approved it: from here on Discord is judging the account, not the code. Only [run]'s own goroutine
	// reads and writes it.
	agreed bool
}

var (
	// linkLock guards linkNow (the sign-in by code under way, nil where none is) and its `made`.
	linkLock sync.Mutex
	linkNow  *linking
	// The sign-ins by code not yet ended, which quitting waits for.
	links sync.WaitGroup

	// What Discord's login page asks before its code, where the code comes from, how a session just made is used from then
	// on (by the client it was made with, which tells [handler] what it hears), and how long the tries to connect it are
	// apart. The tests' own.
	askFirst = (*codeClient).prepare
	codeFrom = codeGateway
	useMade  = func(c *codeClient, handler func(any)) client {
		c.s.EventHandler = handler
		return c.discordClient
	}
	linkPace = 3 * time.Second
)

// link starts a sign-in by code, in place of any under way.
func link(try int) {
	ctx, cancel := context.WithTimeout(bg(), linkWait)
	l := &linking{try: try, stop: cancel, done: make(chan struct{})}
	links.Add(1)
	replaceLink(l)
	spawn(func() {
		defer links.Done()
		defer close(l.done)
		defer cancel()
		defer l.over()
		err := l.run(ctx)
		if err == nil || errors.Is(ctx.Err(), context.Canceled) { // the app let go of it
			return
		}
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			err = errCodeOver
		}
		why := linkWords(err, l.agreed).Error()
		l.say("link_failed", map[string]any{"error": why, "again": linkAgain(err, l.agreed)})
		// Of what Discord answered only the numbers: an answer can hold a token.
		note := log.Warn().Str("said", why)
		if status := statusOf(err); status != 0 {
			note = note.Int("status", status).Int("code", codeOf(err))
		} else {
			note = note.Err(err)
		}
		note.Msg("sign in with a code")
	})
}

// replaceLink has [l] be the sign-in by code under way (nil for none) and ends the one before it, unless that one has its
// session already: it finishes. The one before is returned, nil for none.
func replaceLink(l *linking) *linking {
	linkLock.Lock()
	was := linkNow
	linkNow = l
	done := was != nil && was.made
	linkLock.Unlock()
	if was != nil && !done {
		was.stop()
	}
	return was
}

// say is event, while this is the sign-in under way: nothing is said of one the app has let go of.
func (l *linking) say(name string, fields map[string]any) {
	linkLock.Lock()
	defer linkLock.Unlock()
	if linkNow == l {
		said := map[string]any{"try": l.try}
		maps.Copy(said, fields)
		event(name, said)
	}
}

// keep marks the session as handed over; false where the app has let go of this sign-in meanwhile.
func (l *linking) keep() bool {
	linkLock.Lock()
	defer linkLock.Unlock()
	l.made = linkNow == l
	return l.made
}

func (l *linking) over() {
	linkLock.Lock()
	defer linkLock.Unlock()
	if linkNow == l {
		linkNow = nil
	}
}

// run makes the session and puts it to use, by the same client throughout.
func (l *linking) run(ctx context.Context) error {
	c, err := newCodeClient()
	if err != nil {
		return err
	}
	soon, stop := context.WithTimeout(ctx, 20*time.Second)
	if err := askFirst(c, soon); err != nil {
		if codeOf(err) == codeTurnedAway {
			// The session would be refused too: nobody is asked to approve it for nothing.
			stop()
			return err
		}
		log.Warn().Err(err).Msg("ask what Discord's login page asks; going on without")
	}
	stop()
	if err := c.signIn(ctx, codeFrom, codeSteps{
		Ready: func(address string, lasts time.Duration) {
			l.say("qr", map[string]any{"url": address, "timeout": int(lasts.Seconds())})
		},
		Scanned: func(name string) { l.say("link_scanned", map[string]any{"name": name}) },
		Agreed: func() {
			l.agreed = true
			l.say("link_agreed", nil)
		},
		Check: func(address string) { l.say("link_check", map[string]any{"url": address}) },
	}); err != nil {
		return err
	}
	signLock.Lock()
	defer signLock.Unlock()
	a := accountOf(session{Token: c.s.Token, Own: true})
	a.made = time.Now()
	a.cli = useMade(c, a.onEvent)
	a.nameChannels()
	if !l.keep() {
		a.leave()
		a.cli.Close()
		return context.Canceled
	}
	// A connection that fails for a moment is no reason to throw away what the person has just been through.
	for tries := 1; ; tries++ {
		if err = a.cli.Open(); err == nil || rejected(err) || turnedOff(err) || tries == 3 {
			break
		}
		log.Warn().Err(err).Msg("connect the new session")
		time.Sleep(linkPace)
	}
	if err == nil {
		err = a.settle()
	}
	if err == nil {
		return nil
	}
	if rejected(err) {
		err = errCodeEnded
	} else if turnedOff(err) {
		a.leave()
		err = errCodeEnded
	} else {
		a.leave()
	}
	a.cli.Close()
	return err
}

// leave signs a session made here out at Discord. Where Discord can't be told, it stays in the person's list of devices
// there, of no use to anyone: its token is forgotten here all the same.
func (a *account) leave() {
	if !a.own {
		return
	}
	ctx, cancel := context.WithTimeout(bg(), leaveWait)
	defer cancel()
	if err := a.cli.SignOut(ctx); err != nil {
		log.Warn().Err(err).Msg("sign out at Discord")
	}
}

// turnedOff is Discord closing a new session's connection where it says READY to others: it does not want this session,
// and asking again only repeats that.
func turnedOff(err error) bool {
	return websocket.CloseStatus(err) == 4003 || errors.Is(err, discordgo.ErrInvalidSessionOnConnect)
}

// unreached is whether [err] is a failure on the way to Discord, not an answer of Discord's.
func unreached(err error) bool {
	return statusOf(err) == 0 && websocket.CloseStatus(err) == -1 && !errors.Is(err, discordgo.ErrInvalidSessionOnConnect)
}

// linkWords says what became of a sign-in by code, for a person to read; [agreed] where the phone had approved it.
func linkWords(err error, agreed bool) error {
	for _, ours := range []error{errCodeRefused, errCodeOver, errCodeCheck, errCodeOther, errCodeAgain, errCodeTicket, errCodeSuspended, errCodeEnded, errCodeUnkept} {
		if errors.Is(err, ours) {
			return ours
		}
	}
	if agreed && codeOf(err) != codeTurnedAway && !unreached(err) {
		if said := saidBy(err); said != "" {
			return errors.New("Discord did not finish this sign-in. It says: “" + said + "” Do what it asks, then leave it for a few hours before you try again.")
		}
		return errCodeEnded
	}
	if said := plain(err); said != err {
		return said
	}
	return errors.New("Discord's sign-in did not finish. Check the connection and try again.")
}

// linkAgain is whether a new code can be asked for at once. Not where Discord has been wary: each try makes it more so.
// Once the phone has approved the sign-in ([agreed]), that is every answer of Discord's: only a check left undone or
// Discord out of reach may be tried again.
func linkAgain(err error, agreed bool) bool {
	for _, wary := range []error{errCodeOther, errCodeAgain, errCodeTicket, errCodeSuspended, errCodeEnded, errCodeUnkept} {
		if errors.Is(err, wary) {
			return false
		}
	}
	if codeOf(err) == codeTurnedAway {
		return false
	}
	return !agreed || errors.Is(err, errCodeCheck) || errors.Is(err, errCodeOver) || unreached(err)
}
