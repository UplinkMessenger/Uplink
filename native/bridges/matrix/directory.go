// Finding a person on Matrix and starting a direct chat with them: the `lookup` and `direct` requests
// (native/bridges/matrix/PROTOCOL.md). They are apart because starting a chat makes an encrypted room and invites the
// person, and searching must not.

package main

import (
	"context"
	"errors"
	"strings"
	"sync"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
)

func directory(ctx context.Context, c *mautrix.Client, query string) ([]map[string]string, error) {
	q := strings.TrimSpace(query)
	out := []map[string]string{}
	if q == "" {
		return out, nil
	}
	if who := id.UserID(q); strings.HasPrefix(q, "@") && strings.Contains(q, ":") {
		if who == c.UserID {
			return out, nil
		}
		if _, _, err := who.Parse(); err != nil {
			return out, nil
		}
		p, err := c.GetProfile(ctx, who)
		if errors.Is(err, mautrix.MNotFound) {
			return out, nil
		}
		if err != nil {
			return nil, err
		}
		return append(out, map[string]string{"id": q, "name": p.DisplayName, "handle": q}), nil
	}
	rows, err := c.SearchUserDirectory(ctx, q, 30)
	if err != nil {
		return nil, err
	}
	for _, p := range rows.Results {
		if p == nil || p.UserID == c.UserID {
			continue
		}
		if _, _, err := p.UserID.Parse(); err != nil {
			continue
		}
		out = append(out, map[string]string{"id": string(p.UserID), "name": p.DisplayName, "handle": string(p.UserID)})
	}
	return out, nil
}

var startingDirect sync.Mutex

// This is a separate operation because creating a room invites the recipient.
func beginDirect(ctx context.Context, c *mautrix.Client, who id.UserID) (map[string]string, error) {
	if _, _, err := who.Parse(); err != nil || who == c.UserID {
		return nil, errors.New("invalid Matrix user")
	}
	startingDirect.Lock()
	defer startingDirect.Unlock()
	mu.Lock()
	if c != cli {
		mu.Unlock()
		return nil, errNotSignedIn
	}
	for rid, peer := range direct {
		if room := rooms[rid]; peer == who && room != nil && !room.Invite && room.Joined <= 2 {
			mu.Unlock()
			return map[string]string{"id": string(rid)}, nil
		}
	}
	mu.Unlock()
	encrypted := &event.EncryptionEventContent{Algorithm: id.AlgorithmMegolmV1}
	res, err := c.CreateRoom(ctx, &mautrix.ReqCreateRoom{
		IsDirect: true, Preset: "private_chat", Visibility: "private", Invite: []id.UserID{who},
		InitialState: []*event.Event{{Type: event.StateEncryption, StateKey: new(""), Content: event.Content{Parsed: encrypted}}},
	})
	if err != nil {
		return nil, err
	}
	mu.Lock()
	if c != cli {
		mu.Unlock()
		return nil, errNotSignedIn
	}
	direct[res.RoomID] = who
	if rooms[res.RoomID] == nil {
		rooms[res.RoomID] = &roomInfo{ID: res.RoomID, Encrypted: true, Heroes: []id.UserID{who}}
	}
	mu.Unlock()
	markDirect(c, res.RoomID, who)
	return map[string]string{"id": string(res.RoomID)}, nil
}
