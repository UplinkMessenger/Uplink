package main

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
	"time"
	"unsafe"

	"github.com/bwmarrin/discordgo"
	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

// TestGatewayFields holds the library to the three unexported fields gatewaySend reaches, and sends op 4 through
// them to a stand-in gateway: a newer discordgo that renames or retypes them fails here, not in someone's call.
func TestGatewayFields(t *testing.T) {
	s, err := discordgo.New("")
	if err != nil {
		t.Fatal(err)
	}
	conn, ctx, lock, ok := gatewayParts(s)
	if !ok || lock == nil {
		t.Fatal("discordgo.Session no longer has wsConn, wsConnCtx and wsMutex as this helper expects")
	}
	if conn != nil || ctx != nil {
		t.Fatal("a new session already has a gateway connection")
	}
	if err := gatewaySend(s, 4, voiceStateOp("1", "2", false, false, false)); !errors.Is(err, errNoGateway) {
		t.Fatalf("send before connecting: %v", err)
	}

	got := make(chan map[string]any, 1)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer c.CloseNow()
		var m map[string]any
		if wsjson.Read(r.Context(), c, &m) == nil {
			got <- m
		}
	}))
	defer srv.Close()
	bg, cancel := context.WithCancel(context.Background())
	defer cancel()
	c, _, err := websocket.Dial(bg, "ws"+strings.TrimPrefix(srv.URL, "http"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer c.CloseNow()
	set := func(name string, val any) {
		f := reflect.ValueOf(s).Elem().FieldByName(name)
		reflect.NewAt(f.Type(), unsafe.Pointer(f.UnsafeAddr())).Elem().Set(reflect.ValueOf(val))
	}
	set("wsConn", c)
	set("wsConnCtx", context.Context(bg))

	if err := gatewaySend(s, 4, voiceStateOp("10", "", true, false, false)); err != nil {
		t.Fatal(err)
	}
	select {
	case m := <-got:
		d := m["d"].(map[string]any)
		if m["op"] != float64(4) || d["guild_id"] != "10" || d["channel_id"] != nil || d["self_mute"] != true ||
			d["self_deaf"] != false || d["self_video"] != false || d["flags"] != float64(voiceStateFlags) {
			t.Fatalf("op 4 as sent: %v", m)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("the stand-in gateway heard nothing")
	}
}
