package main

import (
	"errors"
	"strings"
	"unicode/utf16"
)

// Offsets address UTF-16 code units in the displayed text, including the prefix.
type entity struct {
	Start  int    `json:"start"`
	Length int    `json:"length"`
	User   string `json:"user"`
}

func utfLength(s string) int { return len(utf16.Encode([]rune(s))) }

// Never interpolate ids supplied as plain text. Reject malformed, overlapping
// selections and boundaries that would split a surrogate pair.
func renderText(text string, entities []entity) (string, error) {
	u := utf16.Encode([]rune(text))
	var out strings.Builder
	start := 0
	for _, e := range entities {
		end := e.Start + e.Length
		if e.Start < start || e.Length < 2 || end <= e.Start || end > len(u) ||
			u[e.Start] != '@' && u[e.Start] != '#' || end < len(u) && u[end] >= 0xdc00 && u[end] <= 0xdfff {
			return "", errors.New("invalid mention range")
		}
		prefix := "@"
		id := e.User
		if strings.HasPrefix(id, "role:") {
			prefix = "!subteam^"
			id = strings.TrimPrefix(id, "role:")
		} else if strings.HasPrefix(id, "channel:") {
			prefix = "#"
			id = strings.TrimPrefix(id, "channel:")
		}
		if !validMentionID(id) || (prefix == "#") != (u[e.Start] == '#') {
			return "", errors.New("invalid mention target")
		}
		out.WriteString(literal(string(utf16.Decode(u[start:e.Start]))))
		out.WriteString("<" + prefix + id + ">")
		start = end
	}
	out.WriteString(literal(string(utf16.Decode(u[start:]))))
	return out.String(), nil
}
func validMentionID(id string) bool { return slackIDPattern.MatchString(id) }
func literal(s string) string {
	return strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;").Replace(s)
}
