package main

import (
	"strconv"
	"strings"

	"github.com/slack-go/slack"
)

// Shared messages and tables can contain rich text without a text fallback.
func richWords(v view, elements []slack.RichTextElement) string {
	var lines []string
	for _, e := range elements {
		var line string
		switch e := e.(type) {
		case *slack.RichTextSection:
			line = inlineWords(v, e.Elements)
		case *slack.RichTextQuote:
			line = inlineWords(v, e.Elements)
		case *slack.RichTextPreformatted:
			line = inlineWords(v, e.Elements)
		case *slack.RichTextList:
			for i, item := range e.Elements {
				prefix := "• "
				if e.Style == slack.RTEListOrdered {
					prefix = strconv.Itoa(i+1+e.Offset) + ". "
				}
				if s := richWords(v, []slack.RichTextElement{item}); s != "" {
					lines = append(lines, prefix+s)
				}
			}
		}
		if line != "" {
			lines = append(lines, line)
		}
	}
	return strings.TrimSpace(strings.Join(lines, "\n"))
}

func inlineWords(v view, elements []slack.RichTextSectionElement) string {
	var out strings.Builder
	for _, e := range elements {
		switch e := e.(type) {
		case *slack.RichTextSectionTextElement:
			out.WriteString(e.Text)
		case *slack.RichTextSectionLinkElement:
			out.WriteString(tagText(e.URL+"|"+e.Text, v.name, v.channel))
		case *slack.RichTextSectionUserElement:
			out.WriteString(tagText("@"+e.UserID, v.name, v.channel))
		case *slack.RichTextSectionChannelElement:
			out.WriteString(tagText("#"+e.ChannelID, v.name, v.channel))
		case *slack.RichTextSectionBroadcastElement:
			out.WriteString("@" + string(e.Range))
		case *slack.RichTextSectionEmojiElement:
			out.WriteString(reactionEmoji(e.Name))
		case *slack.RichTextSectionDateElement:
			if e.Fallback != nil {
				out.WriteString(*e.Fallback)
			}
		}
	}
	return out.String()
}
