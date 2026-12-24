// Finding a person on X and opening a chat with them: the `lookup` and `open` requests
// (native/bridges/twitter/PROTOCOL.md). Opening only asks X whether they take messages and works out the chat's id:
// nothing is made or sent.

package main

import (
	"context"
	"errors"
	"go.mau.fi/mautrix-twitter/pkg/twittermeow/data/payload"
	"go.mau.fi/mautrix-twitter/pkg/twittermeow/data/types"
	"go.mau.fi/mautrix-twitter/pkg/twittermeow/methods"
	"strconv"
	"strings"
)

func (a *account) lookupUsers(ctx context.Context, query string) ([]map[string]string, error) {
	query = strings.TrimPrefix(strings.TrimSpace(query), "@")
	if query == "" {
		return nil, errors.New("enter a name or handle")
	}
	result, err := a.cli.Search(ctx, payload.SearchQuery{Query: query, ResultType: payload.SEARCH_RESULT_TYPE_USERS})
	if err != nil {
		return nil, err
	}
	return userMatches(a.me, result.Users), nil
}

func userMatches(me string, users []types.User) []map[string]string {
	out := []map[string]string{}
	for _, u := range users {
		if u.IDStr == "" || u.IDStr == me || u.IsBlocked || u.Blocking {
			continue
		}
		out = append(out, map[string]string{"id": u.IDStr, "name": u.Name, "handle": u.ScreenName})
		if len(out) == 30 {
			break
		}
	}
	return out
}

func (a *account) openDirect(ctx context.Context, who string) (map[string]string, error) {
	if n, err := strconv.ParseUint(who, 10, 64); err != nil || n == 0 || who == a.me {
		return nil, errors.New("invalid user")
	}
	p, err := a.cli.GetDMPermissions(ctx, payload.GetDMPermissionsQuery{RecipientIDs: who, DMUsers: true})
	if err != nil {
		return nil, err
	}
	allowed := p.Permissions.GetPermissionsForUser(who)
	if allowed == nil || !allowed.CanDM || allowed.ErrorCode != 0 {
		return nil, errors.New("X does not allow a direct message to this person")
	}
	return map[string]string{"id": methods.CreateConversationID([]string{who, a.me})}, nil
}
