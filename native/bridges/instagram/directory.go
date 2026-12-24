// Finding a person on Instagram and opening a chat with them: the `lookup` and `open` requests
// (native/bridges/instagram/PROTOCOL.md). Opening sends nothing: a first chat has no thread yet, so it goes by the
// person's id until their first message makes one.

package main

import (
	"context"
	"errors"
	"go.mau.fi/mautrix-meta/pkg/instameow"
	"go.mau.fi/mautrix-meta/pkg/instameow/slidetypes"
	"strings"
)

func lookupUsers(ctx context.Context, query string) ([]map[string]string, error) {
	query = strings.TrimPrefix(strings.TrimSpace(query), "@")
	if query == "" {
		return nil, errors.New("enter a name or username")
	}
	c, err := client()
	if err != nil {
		return nil, err
	}
	resp, err := c.SearchUsers(ctx, query)
	if err != nil {
		return nil, err
	}
	return userMatches(myID(), resp.Data.Results), nil
}

func userMatches(me int64, people []*slidetypes.SearchResult) []map[string]string {
	out := []map[string]string{}
	for _, u := range people {
		if u == nil || u.InteropMessagingUserFBID <= 0 || u.InteropMessagingUserFBID == me {
			continue
		}
		out = append(out, map[string]string{"id": personID(u.InteropMessagingUserFBID), "name": u.FullName, "handle": u.Username})
		if len(out) == 30 {
			break
		}
	}
	return out
}

// A first DM has no thread yet. Address its first text by recipient, using the
// messaging user id as the DM key until Instagram returns the actual thread.
func openDirect(ctx context.Context, who string) (map[string]string, error) {
	c, err := client()
	if err != nil {
		return nil, err
	}
	user := parsePersonID(who)
	if user <= 0 || user == myID() || who != personID(user) {
		return nil, errors.New("invalid recipient")
	}
	ids, err := c.FetchThreadID(ctx, user)
	if errors.Is(err, instameow.ErrThreadNotFound) {
		profile, err := c.GetUserForNewDM(ctx, user)
		if err != nil {
			return nil, err
		}
		if profile.Data == nil || profile.Data.InteropMessagingUserFBID != user {
			return nil, errors.New("recipient unavailable")
		}
		memo.Lock()
		if memo.threads[who] == nil {
			memo.threads[who] = &thread{id: who, first: true}
		}
		memo.Unlock()
		return map[string]string{"id": who}, nil
	}
	if err != nil {
		return nil, err
	}
	if ids == nil || ids.ShortID == "" {
		return nil, errors.New("Instagram returned no conversation")
	}
	return map[string]string{"id": ids.ShortID}, nil
}
