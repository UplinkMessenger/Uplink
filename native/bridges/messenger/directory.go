// Finding a person on Messenger and opening a chat with them: the `lookup` and `open` requests
// (native/bridges/messenger/PROTOCOL.md). Opening asks Messenger which chat the two have, encrypted or not, and sends
// no message to find out.

package main

import (
	"context"
	"errors"
	"strings"
	"time"

	"go.mau.fi/mautrix-meta/pkg/messagix/methods"
	"go.mau.fi/mautrix-meta/pkg/messagix/socket"
	"go.mau.fi/mautrix-meta/pkg/messagix/table"
)

func lookupUsers(ctx context.Context, c *conn, b *book, query string) ([]map[string]string, error) {
	query = strings.TrimSpace(query)
	if query == "" {
		return nil, errors.New("enter a name")
	}
	resp, err := tasks(ctx, c, &socket.SearchUserTask{Query: query, SurfaceType: 5, SupportedTypes: []table.SearchType{table.SearchTypeContact, table.SearchTypeNonContact}})
	if err != nil {
		return nil, err
	}
	return userMatches(b.me, resp.LSInsertSearchResult), nil
}

func userMatches(me int64, rows []*table.LSInsertSearchResult) []map[string]string {
	out := []map[string]string{}
	seen := map[int64]bool{}
	for _, u := range rows {
		if u == nil || !u.ThreadType.IsOneToOne() || u.BlockedByViewerStatus != 0 || (!u.CanViewerMessage && u.OtherUserId == 0) {
			continue
		}
		who := u.GetFBID()
		if who <= 0 || who == me || seen[who] {
			continue
		}
		seen[who] = true
		out = append(out, map[string]string{"id": idString(who), "name": u.DisplayName})
		if len(out) == 30 {
			break
		}
	}
	return out
}

func openDirect(ctx context.Context, c *conn, b *book, who string) (map[string]string, error) {
	user, ok := parseID(who)
	if !ok || user <= 0 || user == b.me {
		return nil, errors.New("invalid recipient")
	}
	// Ask for the canonical thread and honour its transport. Do not send a
	// message to probe for a thread or downgrade an unknown encrypted chat.
	apply := func(t socket.Task) error {
		tbl, err := tasks(ctx, c, t)
		if err != nil {
			return err
		}
		if len(tbl.LSIssueNewError) > 0 {
			return errors.New("Messenger declined the chat")
		}
		c.take(tbl, false)
		if len(tbl.LSIssueNewTask) > 0 {
			more := make([]socket.Task, 0, len(tbl.LSIssueNewTask))
			for _, next := range tbl.LSIssueNewTask {
				more = append(more, next)
			}
			tbl, err = tasks(ctx, c, more...)
			if err != nil {
				return err
			}
			c.take(tbl, false)
		}
		return nil
	}
	if err := apply(&socket.CreateThreadTask{ThreadFBID: user, SyncGroup: 1}); err != nil {
		return nil, err
	}
	if b.threadCopy(b.keyOf(user)).Type == table.UNKNOWN_THREAD_TYPE {
		if err := apply(&socket.CreateWhatsAppThreadTask{WAJID: user, OfflineThreadKey: methods.GenerateEpochID(), ThreadType: table.ENCRYPTED_OVER_WA_ONE_TO_ONE, FolderType: table.INBOX, BumpTimestampMS: time.Now().UnixMilli()}); err != nil {
			return nil, err
		}
	}
	key := b.keyOf(user)
	if !b.threadCopy(key).Type.IsOneToOne() {
		return nil, errors.New("Messenger did not provide a direct conversation")
	}
	return map[string]string{"id": idString(key)}, nil
}
