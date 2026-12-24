package main

// The check Discord may ask for before it hands a session over (hCaptcha). The person does it, in their own browser: the
// helper shows it on a page only this computer can open, at an address nobody can guess, and that page brings the answer
// back. It works the same on every system, and nothing here tries to answer it.

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"html/template"
	"io"
	"net"
	"net/http"
	"strings"
	"time"
)

// How long the page waits for the person.
const checkWait = 5 * time.Minute

// check is what Discord asks for, as its answer (HTTP 400) names it.
type check struct {
	Key     []string `json:"captcha_key"`
	Service string   `json:"captcha_service"`
	Site    string   `json:"captcha_sitekey"`
	Session string   `json:"captcha_session_id"`
	Data    string   `json:"captcha_rqdata"`
	Token   string   `json:"captcha_rqtoken"`
}

type checkServer struct {
	address string
	answer  chan string
	srv     *http.Server
}

// serveCheck puts the check's page up; close takes it down again.
func serveCheck(c check) (*checkServer, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	secret, nonce := random(), random()
	host, path := ln.Addr().String(), "/"+secret
	p := &checkServer{address: "http://" + host + path, answer: make(chan string, 1)}
	mux := http.NewServeMux()
	mux.HandleFunc(path, func(w http.ResponseWriter, r *http.Request) {
		// A page elsewhere that had this computer's name point here would come under another host.
		if r.Host != host {
			http.NotFound(w, r)
			return
		}
		h := w.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("Referrer-Policy", "same-origin")
		h.Set("X-Content-Type-Options", "nosniff")
		switch r.Method {
		case http.MethodGet:
			h.Set("Content-Type", "text/html; charset=utf-8")
			// hCaptcha's own list of what its widget needs, and this page's one script.
			const hc = "https://hcaptcha.com https://*.hcaptcha.com"
			h.Set("Content-Security-Policy", "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; img-src "+hc+" data:; script-src 'nonce-"+nonce+"' "+hc+"; frame-src "+hc+"; style-src 'unsafe-inline' "+hc+"; connect-src 'self' "+hc)
			_ = checkPage.Execute(w, map[string]string{"Nonce": nonce, "Site": c.Site, "Data": c.Data})
		case http.MethodPost:
			var got struct{ Answer string }
			if r.Header.Get("Origin") != "http://"+host || json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&got) != nil || strings.TrimSpace(got.Answer) == "" {
				http.Error(w, "", http.StatusBadRequest)
				return
			}
			w.WriteHeader(http.StatusNoContent)
			select {
			case p.answer <- strings.TrimSpace(got.Answer):
			default: // answered already
			}
		default:
			http.Error(w, "", http.StatusMethodNotAllowed)
		}
	})
	p.srv = &http.Server{Handler: mux, ReadHeaderTimeout: 10 * time.Second, MaxHeaderBytes: 1 << 16}
	go func() { defer guard("the check's page"); _ = p.srv.Serve(ln) }()
	return p, nil
}

func random() string {
	b := make([]byte, 24)
	_, _ = rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

// answered is the check's answer; "" where nobody gave one in time.
func (p *checkServer) answered(ctx context.Context) string {
	select {
	case a := <-p.answer:
		return a
	case <-time.After(checkWait):
	case <-ctx.Done():
	}
	return ""
}

// close lets the page hear that its answer arrived before it goes.
func (p *checkServer) close() {
	ctx, stop := context.WithTimeout(context.Background(), time.Second)
	defer stop()
	_ = p.srv.Shutdown(ctx)
	_ = p.srv.Close()
}

var checkPage = template.Must(template.New("check").Parse(`<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Discord's check</title>
<style>
:root { color-scheme: light dark }
body { margin: 0; min-height: 100vh; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 18px; font: 16px/1.5 system-ui, sans-serif; text-align: center }
h1 { font-size: 22px; margin: 0 } p { margin: 0; max-width: 30em } #check { min-height: 78px }
</style>
<h1>Discord wants to know you are a person</h1>
<p id="say">Do the check below to finish signing in.</p>
<div id="check"></div>
<script nonce="{{.Nonce}}">
const site = {{.Site}}, data = {{.Data}}, say = (t) => { document.getElementById('say').textContent = t }
async function answered(answer) {
  try {
    const r = await fetch(location.pathname, { method: 'POST', body: JSON.stringify({ answer }) })
    if (!r.ok) throw 0
    document.getElementById('check').remove()
    say('Done. You can close this page and go back to the app.')
  } catch { say('The app is no longer waiting. Go back to it and start again.') }
}
function draw() {
  const id = hcaptcha.render('check', {
    sitekey: site, theme: matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light', callback: answered,
    'expired-callback': () => say('The check ran out. Do it once more.'),
    'error-callback': (e) => { document.body.dataset.problem = e; say('The check would not load (' + e + '). Reload this page to try again.') },
  })
  if (data) hcaptcha.setData(id, { rqdata: data })
  document.body.dataset.drawn = 'yes'
}
</script>
<script nonce="{{.Nonce}}" src="https://js.hcaptcha.com/1/api.js?render=explicit&onload=draw&recaptchacompat=off" async defer></script>
</html>
`))
