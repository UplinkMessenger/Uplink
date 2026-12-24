package main

// Messages Meta does not send by themselves. Since December 2026 some ordinary messages, mostly in groups, go another
// way: the live connection is only told that something changed. messagix then reads the list of chats again and hands
// over the rows of those with newer activity, and the messages have to be asked for. So where a chat's row tells of
// something newer than the app has been told of, and the message does not follow, the chat's newest messages are asked
// for here, and the ones the app has not had are said like any other.

import (
	"context"
	"slices"
	"time"

	"go.mau.fi/mautrix-meta/pkg/messagix/table"
)

// How the asking is held back, so that many chats changing at once (a laptop opened in the morning) are not asked about
// in one burst: the wait after a chat's row, in which the message mostly comes by itself; the time between two askings
// about the same chat; how many chats are asked about at once, and the rest each place takes before the next.
var (
	movedWait  = 2 * time.Second
	movedApart = 15 * time.Second
	movedRest  = 2 * time.Second
	movedSlots = make(chan struct{}, 2)
)

// How many times a chat is asked about where Messenger gives no answer, and how many stretches (of about twenty
// messages) one asking goes back at most.
const (
	movedTries     = 3
	movedStretches = 3
)

// mark is how far the app has been told of a thread, in times (ms). Since is the newest activity there was when the page
// was loaded: what is older is history and is never said as new. Told is the newest the app has been told of since.
type mark struct {
	Since int64
	Told  int64
}

// mark is the mark of thread [k]. One the page did not list is taken as told of until the page was loaded.
func (b *book) mark(k int64) *mark {
	m := b.marks[k]
	if m == nil {
		m = &mark{Since: b.begun, Told: b.begun}
		b.marks[k] = m
	}
	return m
}

// pageRead takes what the page listed, loaded at [now], as told: the messages that came before it are in the chats and
// their history, and are not said as new ones.
func (b *book) pageRead(now int64) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.begun = max(b.begun, now)
	for k, t := range b.threads {
		if t.Last == 0 {
			continue
		}
		m := b.mark(k)
		m.Since, m.Told = max(m.Since, t.Last), max(m.Told, t.Last)
	}
}

// said notes that the app is told of a message. Called with the book's lock held.
func (b *book) said(k int64, id string, ts int64) {
	if r, ok := b.msgs[id]; ok {
		r.Said = true
		b.msgs[id] = r
	}
	m := b.mark(k)
	m.Told = max(m.Told, ts)
}

// sentHere remembers a message the app sent through here: it has it already.
func (b *book) sentHere(k int64, id string, ts int64) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.remember(k, id, ts, b.me)
	if r, ok := b.msgs[id]; ok {
		r.Sent = true
		b.msgs[id] = r
	}
	m := b.mark(k)
	m.Told = max(m.Told, ts)
}

// owed is whether a thread's row tells of something newer than the app has been told of. An encrypted chat's messages
// come another way altogether (e2ee.go). Called with the book's lock held.
func (b *book) owed(k int64) bool {
	t := b.threads[k]
	return t != nil && listable(t) && !t.Type.IsWhatsApp() && t.Last > b.mark(k).Told
}

// behind is the threads the app is owed messages of, among those [tbl] has rows for.
func (b *book) behind(tbl *table.LSTable) []int64 {
	b.mu.Lock()
	defer b.mu.Unlock()
	var out []int64
	look := func(threadKey int64) {
		if k := b.key(threadKey); b.owed(k) && !slices.Contains(out, k) {
			out = append(out, k)
		}
	}
	for _, row := range tbl.LSDeleteThenInsertThread {
		look(row.ThreadKey)
	}
	for _, row := range tbl.LSUpdateOrInsertThread {
		look(row.ThreadKey)
	}
	return out
}

// recent is the newest stretch kept of a thread, oldest first, and whether there is more before it, where it reaches the
// thread's newest activity (Messenger can send it with the row); else nothing. told is how far the app has been told.
func (b *book) recent(k int64) (list []*table.WrappedMessage, more bool, told int64) {
	b.mu.Lock()
	defer b.mu.Unlock()
	told = b.mark(k).Told
	p, t := b.pages[k], b.threads[k]
	if p == nil || t == nil || len(p.Messages) == 0 {
		return nil, false, told
	}
	sortOldestFirst(p.Messages)
	if p.Messages[len(p.Messages)-1].TimestampMs < t.Last {
		return nil, false, told
	}
	return slices.Clone(p.Messages), p.More, told
}

// missed is what the app has not been told of in [list], a thread's newest messages: each as a `message` event, oldest
// first, and then the chat once more, because the app counts each message it is told of and the row had counted them
// already. upTo is the activity they were asked for, which is told of from now on, whether or not there was a message
// in it (it can be a reaction).
func (b *book) missed(k int64, list []*table.WrappedMessage, upTo int64) []ev {
	b.mu.Lock()
	defer b.mu.Unlock()
	list = slices.Clone(list)
	sortOldestFirst(list)
	m, t := b.mark(k), b.threads[k]
	var out []ev
	var waiting int64
	for _, msg := range list {
		b.remember(k, msg.MessageId, msg.TimestampMs, msg.SenderId)
		if r := b.msgs[msg.MessageId]; msg.TimestampMs <= m.Since || r.Said || r.Sent {
			continue
		}
		j := b.messageJSON(msg)
		if j == nil {
			continue
		}
		b.said(k, msg.MessageId, msg.TimestampMs)
		out = append(out, ev{"message", j})
		if t != nil && msg.SenderId != b.me && msg.TimestampMs > t.Read {
			waiting++
		}
	}
	m.Told = max(m.Told, upTo)
	if len(out) == 0 || t == nil {
		return out
	}
	t.Unread = max(t.Unread, waiting)
	return append(out, ev{"chat", b.chatJSON(t)})
}

// catchUp asks for the messages of thread [k] the app is owed, unless that is being done already, and goes on until it
// is owed none or Messenger will not answer. Then the chat's next row begins it again.
func (c *conn) catchUp(b *book, k int64) {
	defer guard("catchUp")
	c.fetchMu.Lock()
	if c.fetching[k] {
		c.fetchMu.Unlock()
		return
	}
	if c.fetching == nil {
		c.fetching = map[int64]bool{}
	}
	c.fetching[k] = true
	c.fetchMu.Unlock()
	done := false
	defer func() {
		if !done {
			c.fetchMu.Lock()
			delete(c.fetching, k)
			c.fetchMu.Unlock()
		}
	}()
	wait := movedWait
	for tries := 0; tries < movedTries; {
		select {
		case <-time.After(wait):
		case <-c.ctx.Done():
			return
		}
		if done = c.caughtUp(b, k); done {
			return
		}
		if err := c.fetchMissed(b, k); err != nil {
			log.Err(err).Msg("ask for messages that did not come")
			tries++
		} else {
			tries = 0
		}
		wait = movedApart
	}
}

// caughtUp is whether the app is owed nothing of thread [k] any more, which ends its catchUp. The two are done under one
// lock, so that a row that comes just now is seen either here or by a catchUp of its own.
func (c *conn) caughtUp(b *book, k int64) bool {
	c.fetchMu.Lock()
	defer c.fetchMu.Unlock()
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.owed(k) {
		return false
	}
	delete(c.fetching, k)
	return true
}

// fetchMissed asks for the newest messages of thread [k], back to the last one the app was told of or a few stretches at
// most, and says the ones it has not had.
func (c *conn) fetchMissed(b *book, k int64) error {
	slots := movedSlots
	select {
	case slots <- struct{}{}:
	case <-c.ctx.Done():
		return c.ctx.Err()
	}
	defer func() { time.AfterFunc(movedRest, func() { <-slots }) }()
	ctx, cancel := context.WithTimeout(log.WithContext(c.ctx), 60*time.Second)
	defer cancel()

	t := b.threadCopy(k)
	list, more, told := b.recent(k)
	for n := 0; n < movedStretches && (len(list) == 0 || (more && list[0].TimestampMs > told)); n++ {
		before, at := "", int64(0)
		if len(list) > 0 {
			before, at = list[0].MessageId, list[0].TimestampMs
		}
		up, err := askStretch(ctx, c, t, before, at)
		if err != nil && len(list) == 0 {
			return err
		}
		if err != nil || up == nil || len(up.Messages) == 0 {
			// What there is, is said.
			break
		}
		list = append(slices.Clone(up.Messages), list...)
		sortOldestFirst(list)
		more = up.Range != nil && up.Range.HasMoreBefore
	}
	if !c.current() {
		return nil
	}
	for _, e := range b.missed(k, list, t.Last) {
		event(e.Name, e.Fields)
	}
	return nil
}
