package main

// Sending on the main gateway what the library has no call for: the voice state update (op 4) with every field
// Discord's website sends, not only the four a bot's library sends. The library keeps its connection, the context
// scoped to it and the lock around writing to it to itself, so they are reached by reflection; a test
// (TestGatewayFields) fails the build's tests should a newer library rename them.

import (
	"context"
	"errors"
	"reflect"
	"sync"
	"unsafe"

	"github.com/bwmarrin/discordgo"
	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

// gatewayParts are the session's own connection, its context and its write lock, or ok false where they can't be
// found (a library that changed).
func gatewayParts(s *discordgo.Session) (conn *websocket.Conn, ctx context.Context, lock *sync.Mutex, ok bool) {
	v := reflect.ValueOf(s).Elem()
	field := func(name string) (reflect.Value, bool) {
		f := v.FieldByName(name)
		if !f.IsValid() {
			return reflect.Value{}, false
		}
		return reflect.NewAt(f.Type(), unsafe.Pointer(f.UnsafeAddr())).Elem(), true
	}
	c, ok1 := field("wsConn")
	x, ok2 := field("wsConnCtx")
	m, ok3 := field("wsMutex")
	if !ok1 || !ok2 || !ok3 {
		return nil, nil, nil, false
	}
	conn, okc := c.Interface().(*websocket.Conn)
	lockp, okm := m.Addr().Interface().(*sync.Mutex)
	if !okc || !okm {
		return nil, nil, nil, false
	}
	if !x.IsNil() {
		ctx, _ = x.Interface().(context.Context)
	}
	return conn, ctx, lockp, true
}

// errNoGateway is the gateway not connected (or not reachable as this helper expects).
var errNoGateway = errors.New("not connected to Discord")

// gatewaySend writes one op on the main gateway, under the library's own lock.
func gatewaySend(s *discordgo.Session, op int, d any) error {
	s.RLock()
	defer s.RUnlock()
	conn, ctx, lock, ok := gatewayParts(s)
	if !ok || conn == nil || ctx == nil {
		return errNoGateway
	}
	lock.Lock()
	defer lock.Unlock()
	return wsjson.Write(ctx, conn, map[string]any{"op": op, "d": d})
}

// voiceStateOp is op 4 as Discord's website sends it: the channel (nil to leave), muted and deafened, video, and
// the flags its client sets. [channel] "" leaves.
func voiceStateOp(guild, channel string, mute, deaf, video bool) map[string]any {
	var ch any
	if channel != "" {
		ch = channel
	}
	var g any
	if guild != "" {
		g = guild
	}
	return map[string]any{
		"guild_id":   g,
		"channel_id": ch,
		"self_mute":  mute,
		"self_deaf":  deaf,
		"self_video": video && channel != "",
		"flags":      voiceStateFlags,
	}
}
