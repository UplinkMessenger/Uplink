package main

import (
	"context"
	"errors"
	"net/url"
	"strconv"
	"time"

	"github.com/slack-go/slack"
)

// A weekly scan needs the joined directory, including quiet group DMs. Avoid
// chatsOf's per-chat latest message, avatar, and sidebar writes.
func (a *account) recapChats(ctx context.Context, cursor string) (any, error) {
	page, next, err := a.cli.GetConversationsForUserContext(ctx, &slack.GetConversationsForUserParameters{
		Types: []string{"public_channel", "private_channel", "mpim", "im"},
		Limit: 200, Cursor: cursor, ExcludeArchived: true,
	})
	if err != nil {
		return nil, err
	}
	return map[string]any{"chats": recapRows(a.view(), page), "next": next}, nil
}

func recapRows(v view, page []slack.Channel) []chatOut {
	rows := []chatOut{}
	for _, ch := range page {
		if ch.IsArchived || (ch.IsIM && ch.IsUserDeleted) {
			continue
		}
		ch.IsMember = true // users.conversations returns memberships only.
		rows = append(rows, chatOf(v, ch, counts{}, nil, nil))
	}
	return rows
}

// Channel history cannot find new replies on old parents. Search is optional
// for a Slack session. Return only references, then load the actual replies
// through conversations.replies after the app checks the joined directory.
func (a *account) recapRoots(ctx context.Context, since int64, cursor string) (any, error) {
	params := slack.NewSearchParameters()
	params.Sort, params.SortDirection, params.Count, params.Page = "timestamp", "desc", 100, 1
	if cursor != "" {
		n, err := strconv.Atoi(cursor)
		if err != nil || n < 1 {
			return nil, errors.New("invalid page")
		}
		params.Page = n
	}
	// Include the previous date since search dates use workspace time.
	date := time.UnixMilli(since).UTC().AddDate(0, 0, -1).Format("2006-01-02")
	res, err := a.cli.SearchMessagesContext(ctx, "after:"+date, params)
	if err != nil {
		return nil, err
	}
	next := ""
	if params.Page < max(res.Pagination.PageCount, res.Paging.Pages, (res.Total+params.Count-1)/params.Count) {
		if len(res.Matches) == 0 {
			return nil, errors.New("incomplete Slack search")
		}
		next = strconv.Itoa(params.Page + 1)
	}
	return map[string]any{"roots": recapParents(a.s.Team, since, res.Matches), "next": next}, nil
}

func recapParents(team string, since int64, matches []slack.SearchMessage) map[string][]string {
	out := map[string][]string{}
	for _, m := range matches {
		if m.Channel.ID == "" || tsMillis(m.Timestamp) < since {
			continue
		}
		link, err := url.Parse(m.Permalink)
		if err != nil {
			continue
		}
		root := link.Query().Get("thread_ts")
		if tsMillis(root) > 0 && root != m.Timestamp {
			id := chatID(team, m.Channel.ID)
			out[id] = append(out[id], root)
		}
	}
	return out
}
