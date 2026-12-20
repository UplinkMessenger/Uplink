package main

// What every helper keeps to, the same file in each (guard.go; tool/same.sh checks that it is): a crash in one piece of
// work ends that piece and not the helper, the log says no address past its server and never grows past a few
// megabytes, and what is brought down has a largest size.

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"runtime/debug"
	"sync"
	"time"
)

// errBadly answers a request whose work crashed.
var errBadly = errors.New("something went wrong in the helper; try again")

// guard ends a crash where it is deferred: the rest of the helper goes on. What is logged is where it was, the kind of
// crash, and the lines of code, never the value a crash may carry, which can be part of a message.
func guard(where string) {
	if p := recover(); p != nil {
		crashed(where, p)
	}
}

// safely does one request's work; a crash in it is an answer saying so.
func safely(where string, f func() (any, error)) (result any, err error) {
	defer func() {
		if p := recover(); p != nil {
			crashed(where, p)
			result, err = nil, errBadly
		}
	}()
	return f()
}

// crashed logs a crash, then makes sure that it did not leave the helper's lock held: with that held nothing would be
// answered again, and a helper that ended is better than one that hangs.
func crashed(where string, p any) {
	what := fmt.Sprintf("%T", p)
	if e, ok := p.(runtime.Error); ok {
		what = e.Error()
	}
	log.Error().Str("where", where).Str("crash", what).Bytes("stack", debug.Stack()).Msg("a crash, caught")
	go func() {
		stuck := time.AfterFunc(20*time.Second, func() {
			log.Error().Msg("the crash left the helper stuck: ending it")
			os.Exit(3)
		})
		mu.Lock()
		//lint:ignore SA2001 only whether it can be taken matters
		mu.Unlock()
		stuck.Stop()
	}()
}

// --- the log ----------------------------------------------------------------------------------------------------------

var (
	// An address, as a line of JSON holds it: its escapes (&) are part of it.
	addressIn = regexp.MustCompile(`(?i)\b((?:https?|wss?)://)(?:[^\s"\\/?#@]*@)?([^\s"\\/?#]*)((?:\\u[0-9a-f]{4}|[^\s"\\])*)`)
	// What a service answered with, whole, as two of the libraries log it; and where a file is, with a chat's id in it.
	bodyIn = regexp.MustCompile(`"(response_body|response_data|body|location|download_url)":"(?:[^"\\]|\\.)*"`)
)

// quiet is a line of the log without what an address says past its server's name (a search's words, a signed file's
// name, a chat's id) and without a service's answer.
func quiet(line []byte) []byte {
	line = bodyIn.ReplaceAll(line, []byte(`"$1":"…"`))
	return addressIn.ReplaceAllFunc(line, func(m []byte) []byte {
		p := addressIn.FindSubmatch(m)
		out := append(append([]byte{}, p[1]...), p[2]...)
		if len(p[3]) > 0 {
			out = append(out, "/…"...)
		}
		return out
	})
}

// quietLog writes each line on to another writer, made [quiet].
type quietLog struct{ to io.Writer }

func (q quietLog) Write(p []byte) (int, error) {
	if _, err := q.to.Write(quiet(p)); err != nil {
		return 0, err
	}
	return len(p), nil
}

// mostLog is how large a log file grows in one run before it is begun afresh.
const mostLog = 4 << 20

// keptLog is a log file that begins afresh once it is full.
type keptLog struct {
	mu   sync.Mutex
	f    *os.File
	size int64
}

func (k *keptLog) Write(p []byte) (int, error) {
	k.mu.Lock()
	defer k.mu.Unlock()
	// Standard error still receives the line. Never save part of a record
	// that cannot fit even in an empty file.
	if k.f == nil || len(p) > mostLog {
		return len(p), nil
	}
	if k.size+int64(len(p)) > mostLog {
		if err := k.f.Truncate(0); err != nil {
			return 0, err
		}
		k.size = 0
	}
	// Truncating does not reset the file offset. The lock also covers
	// choosing the append position so concurrent records cannot overlap.
	n, err := k.f.WriteAt(p, k.size)
	k.size += int64(n)
	return n, err
}

// Close lets a late log line during shutdown go to standard error alone.
func (k *keptLog) Close() error {
	k.mu.Lock()
	defer k.mu.Unlock()
	if k.f == nil {
		return nil
	}
	err := k.f.Close()
	k.f = nil
	return err
}

// openLog keeps small logs between runs. If the file is unavailable the
// zero value discards the file copy and the logger still uses stderr.
func openLog(name string) *keptLog {
	// Windows append-only handles do not have permission to truncate.
	f, err := os.OpenFile(filepath.Join(dir, name), os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return &keptLog{}
	}
	st, err := f.Stat()
	if err != nil {
		_ = f.Close()
		return &keptLog{}
	}
	size := st.Size()
	if size > 1<<20 {
		if err := f.Truncate(0); err != nil {
			_ = f.Close()
			return &keptLog{}
		}
		size = 0
	}
	return &keptLog{f: f, size: size}
}

// --- sizes ------------------------------------------------------------------------------------------------------------

// mostFile is the largest file brought down: what WhatsApp, the most generous of them, lets someone send.
const mostFile int64 = 2 << 30

// errTooBig is a file larger than that.
var errTooBig = errors.New("the file is larger than Uplink takes (2 GB)")

// capped writes on to another writer until [left] bytes have gone through, then refuses.
type capped struct {
	to   io.Writer
	left int64
}

func (a *capped) Write(p []byte) (int, error) {
	if int64(len(p)) > a.left {
		return 0, errTooBig
	}
	n, err := a.to.Write(p)
	a.left -= int64(n)
	return n, err
}
