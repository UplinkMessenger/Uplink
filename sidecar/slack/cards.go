package main

import (
	"bytes"
	"cmp"
	"encoding/json"
	"net/url"
	"regexp"
	"strconv"
	"strings"

	"github.com/slack-go/slack"
)

// Cards: what an app's message lays out beside its words (an alert's colour bar, title, fields and links), from
// Slack's two ways of doing it, a message's attachments and its Block Kit blocks (README.md, Cards). Each comes to
// the app as one `cards` entry, drawn under the message as Slack draws it. What can only be answered in Slack itself
// (a menu, a date picker, a button with no address) is left out; a button with an address is a link.

type cardField struct {
	Title string `json:"title,omitempty"`
	Value string `json:"value"`
	Short bool   `json:"short,omitempty"`
}

type cardButton struct {
	Text string `json:"text"`
	URL  string `json:"url"`
}

type cardImage struct {
	URL string `json:"url"`
	Alt string `json:"alt,omitempty"`
}

type cardOut struct {
	Color   string       `json:"color,omitempty"`
	Pretext string       `json:"pretext,omitempty"`
	Author  string       `json:"author,omitempty"`
	Title   string       `json:"title,omitempty"`
	Link    string       `json:"link,omitempty"`
	Text    string       `json:"text,omitempty"`
	Fields  []cardField  `json:"fields,omitempty"`
	Footer  string       `json:"footer,omitempty"`
	TS      int64        `json:"ts,omitempty"`
	Buttons []cardButton `json:"buttons,omitempty"`
	Images  []cardImage  `json:"images,omitempty"`
	Source  string       `json:"source,omitempty"`
}

func (c cardOut) empty() bool {
	return c.Pretext == "" && c.Author == "" && c.Title == "" && c.Text == "" && len(c.Fields) == 0 && c.Footer == "" && len(c.Buttons) == 0 && len(c.Images) == 0
}

// cardColor is an attachment's colour as #rrggbb: Slack's three named ones, or the hex it was given.
func cardColor(s string) string {
	switch s = strings.TrimSpace(strings.ToLower(s)); s {
	case "":
		return ""
	case "good":
		return "#2eb67d"
	case "warning":
		return "#ecb22e"
	case "danger":
		return "#e01e5a"
	}
	s = strings.TrimPrefix(s, "#")
	if len(s) == 3 {
		s = string([]byte{s[0], s[0], s[1], s[1], s[2], s[2]})
	}
	if len(s) != 6 {
		return ""
	}
	if _, err := strconv.ParseUint(s, 16, 32); err != nil {
		return ""
	}
	return "#" + s
}

var (
	boldMark   = regexp.MustCompile(`(^|[\s(>])\*([^*\n]+)\*`)
	italicMark = regexp.MustCompile(`(^|[\s(>])_([^_\n]+)_`)
	strikeMark = regexp.MustCompile(`(^|[\s(>])~([^~\n]+)~`)
)

// cardText is a card's mrkdwn as words: its tags and emoji as in a message, and Slack's *bold*, _italic_ and
// ~struck~ marks taken off, the card's own layout saying what they would.
func cardText(v view, s string) string {
	s = plainText(s, v.name, v.channel)
	s = boldMark.ReplaceAllString(s, "$1$2")
	s = italicMark.ReplaceAllString(s, "$1$2")
	s = strikeMark.ReplaceAllString(s, "$1$2")
	return strings.TrimSpace(s)
}

func textOf(v view, t *slack.TextBlockObject) string {
	if t == nil {
		return ""
	}
	return cardText(v, t.Text)
}

func webLink(link string) string {
	link = strings.TrimSpace(unescape(link))
	u, err := url.Parse(link)
	if err != nil || u.Hostname() == "" || u.User != nil || (u.Scheme != "https" && u.Scheme != "http") {
		return ""
	}
	return link
}

// A private Slack image can be an ID, a slack_file URL, or an ordinary
// image_url pointing to the workspace's file host. Keep it off the public
// preview service. Only hand a file ID to the downloader.
func slackFileID(link string) string {
	u, err := url.Parse(link)
	if err != nil || u.Scheme != "https" || u.Host != "files.slack.com" || u.User != nil {
		return ""
	}
	for _, part := range strings.Split(u.Path, "/") {
		team, id, ok := strings.Cut(part, "-")
		if ok && strings.HasPrefix(team, "T") && strings.HasPrefix(id, "F") && slackIDPattern.MatchString(team) && slackIDPattern.MatchString(id) {
			return id
		}
	}
	return ""
}

func blockFiles(m slack.Msg) []pointer {
	var files []pointer
	add := func(file *slack.SlackFileObject, link string) {
		if file == nil && link == "" {
			return
		}
		var id string
		if file != nil {
			id = file.ID
			link = cmp.Or(file.URL, link)
		}
		if id == "" {
			id = slackFileID(link)
		}
		if strings.HasPrefix(id, "F") && slackIDPattern.MatchString(id) {
			files = append(files, pointer{File: id, Kind: "image"})
		}
	}
	element := func(e *slack.ImageBlockElement) {
		if e == nil {
			return
		}
		var link string
		if e.ImageURL != nil {
			link = *e.ImageURL
		}
		add(e.SlackFile, link)
	}
	walk := func(blocks slack.Blocks) {
		for _, b := range blocks.BlockSet {
			switch b := b.(type) {
			case *slack.ImageBlock:
				add(b.SlackFile, b.ImageURL)
			case *slack.VideoBlock:
				add(nil, b.ThumbnailURL)
			case *slack.SectionBlock:
				if b.Accessory != nil {
					element(b.Accessory.ImageElement)
				}
			case *slack.CardBlock:
				element(b.HeroImage)
			case *slack.CarouselBlock:
				for _, item := range b.Elements {
					if item != nil {
						element(item.HeroImage)
					}
				}
			case *slack.ContextBlock:
				for _, e := range b.ContextElements.Elements {
					if i, ok := e.(*slack.ImageBlockElement); ok {
						element(i)
					}
				}
			}
		}
	}
	walk(m.Blocks)
	for _, a := range m.Attachments {
		add(nil, cmp.Or(a.ImageURL, a.ThumbURL))
		walk(a.Blocks)
		for _, message := range a.MessageBlocks {
			walk(message.Message.Blocks)
		}
	}
	return files
}

func (c *cardOut) image(link, alt string) {
	link = webLink(link)
	if link == "" || slackFileID(link) != "" {
		return
	}
	for _, image := range c.Images {
		if image.URL == link {
			return
		}
	}
	c.Images = append(c.Images, cardImage{URL: link, Alt: alt})
}

func (c *cardOut) element(e *slack.ImageBlockElement) {
	if e != nil && e.ImageURL != nil {
		c.image(*e.ImageURL, e.AltText)
	}
}

func buttonOf(v view, b *slack.ButtonBlockElement) (cardButton, bool) {
	if b == nil || webLink(b.URL) == "" {
		return cardButton{}, false
	}
	return cardButton{Text: cmp.Or(textOf(v, b.Text), b.URL), URL: webLink(b.URL)}, true
}

// Keep adjacent sections together as one alert. Only omit rich text where
// the normal message body already supplies it.
func blocksCard(v view, blocks slack.Blocks, said string) (cardOut, bool) {
	var c cardOut
	var text, footer []string
	for _, b := range blocks.BlockSet {
		switch b := b.(type) {
		case *slack.MarkdownBlock:
			if s := cardText(v, b.Text); s != "" && s != said {
				text = append(text, s)
			}
		case *slack.AlertBlock:
			if s := textOf(v, b.Text); s != "" && s != said {
				text = append(text, s)
			}
		case *slack.RichTextBlock:
			if said == "" {
				if s := richWords(v, b.Elements); s != "" {
					text = append(text, s)
				}
			}
		case *slack.TableBlock:
			var rows []string
			for _, row := range b.Rows {
				var cells []string
				for _, cell := range row {
					if cell != nil {
						if s := richWords(v, cell.Elements); s != "" {
							cells = append(cells, s)
						}
					}
				}
				if len(cells) > 0 {
					rows = append(rows, strings.Join(cells, "  ·  "))
				}
			}
			if len(rows) != 0 {
				text = append(text, strings.Join(rows, "\n"))
			}
		case *slack.ImageBlock:
			c.image(b.ImageURL, b.AltText)
			if s := textOf(v, b.Title); s != "" && s != said {
				if c.Title == "" {
					c.Title = s
				} else {
					text = append(text, s)
				}
			}
		case *slack.VideoBlock:
			c.Title = cmp.Or(textOf(v, b.Title), b.AltText, "Video")
			c.Link = cmp.Or(webLink(b.TitleURL), webLink(b.VideoURL))
			c.Author = cmp.Or(b.AuthorName, b.ProviderName)
			c.image(b.ThumbnailURL, b.AltText)
			if s := textOf(v, b.Description); s != "" && s != said {
				text = append(text, s)
			}
		case *slack.CardBlock:
			c.Title = textOf(v, b.Title)
			c.element(b.HeroImage)
			for _, obj := range []*slack.TextBlockObject{b.Subtitle, b.Body} {
				if s := textOf(v, obj); s != "" && s != said {
					text = append(text, s)
				}
			}
			if b.Actions != nil {
				for _, e := range b.Actions.ElementSet {
					if btn, ok := buttonOf(v, asButton(e)); ok {
						c.Buttons = append(c.Buttons, btn)
					}
				}
			}
		case *slack.HeaderBlock:
			if s := textOf(v, b.Text); s != "" && s != said {
				if c.Title == "" {
					c.Title = s
				} else {
					text = append(text, s)
				}
			}
		case *slack.SectionBlock:
			if s := textOf(v, b.Text); s != "" && s != said {
				text = append(text, s)
			}
			for _, f := range b.Fields {
				if s := textOf(v, f); s != "" {
					title, value := fieldParts(s)
					c.Fields = append(c.Fields, cardField{Title: title, Value: value, Short: true})
				}
			}
			if b.Accessory != nil {
				c.element(b.Accessory.ImageElement)
				if btn, ok := buttonOf(v, b.Accessory.ButtonElement); ok {
					c.Buttons = append(c.Buttons, btn)
				}
			}
		case *slack.ContextBlock:
			var parts []string
			for _, e := range b.ContextElements.Elements {
				if i, ok := e.(*slack.ImageBlockElement); ok {
					c.element(i)
				}
				if t, ok := e.(*slack.TextBlockObject); ok {
					if s := textOf(v, t); s != "" {
						parts = append(parts, s)
					}
				}
			}
			if len(parts) > 0 {
				footer = append(footer, strings.Join(parts, "  ·  "))
			}
		case *slack.ActionBlock:
			if b.Elements == nil {
				continue
			}
			for _, e := range b.Elements.ElementSet {
				if btn, ok := buttonOf(v, asButton(e)); ok {
					c.Buttons = append(c.Buttons, btn)
				}
			}
		}
	}
	c.Text = strings.Join(text, "\n\n")
	c.Footer = strings.Join(footer, "\n")
	return c, !c.empty()
}

func asButton(e slack.BlockElement) *slack.ButtonBlockElement {
	if b, ok := e.(*slack.ButtonBlockElement); ok {
		return b
	}
	return nil
}

// fieldParts splits a section's field, which Block Kit gives as one piece of mrkdwn ("*Status*\nFiring"), into the
// label on its first line and the value under it, where it has both.
func fieldParts(s string) (string, string) {
	if title, value, ok := strings.Cut(s, "\n"); ok && strings.TrimSpace(value) != "" && len(title) <= 60 {
		return strings.TrimSpace(title), strings.TrimSpace(value)
	}
	return "", s
}

// Slack can supply a preview for a private page that a generic link
// preview service cannot open. Keep its source for deduplication in the app.
func attachmentCard(v view, a slack.Attachment) (cardOut, bool) {
	source := cmp.Or(webLink(a.FromURL), webLink(a.OriginalURL))
	c := cardOut{
		Color:   cardColor(a.Color),
		Pretext: cardText(v, a.Pretext),
		Author:  cardText(v, a.AuthorName),
		Title:   cardText(v, a.Title),
		Link:    cmp.Or(webLink(a.TitleLink), source),
		Source:  source,
		Text:    cardText(v, a.Text),
		Footer:  cardText(v, a.Footer),
	}
	c.image(cmp.Or(a.ImageURL, a.ThumbURL), c.Title)
	if ts := string(a.Ts); ts != "" {
		c.TS = tsMillis(ts)
	}
	for _, f := range a.Fields {
		if value := cardText(v, f.Value); value != "" || f.Title != "" {
			c.Fields = append(c.Fields, cardField{Title: cardText(v, f.Title), Value: value, Short: f.Short})
		}
	}
	for _, act := range a.Actions {
		if webLink(act.URL) != "" {
			c.Buttons = append(c.Buttons, cardButton{Text: cmp.Or(cardText(v, act.Text), act.URL), URL: webLink(act.URL)})
		}
	}
	blocks := a.Blocks
	blocks.BlockSet = blocks.BlockSet[:len(blocks.BlockSet):len(blocks.BlockSet)]
	for _, message := range a.MessageBlocks {
		blocks.BlockSet = append(blocks.BlockSet, message.Message.Blocks.BlockSet...)
	}
	if b, ok := blocksCard(v, blocks, ""); ok {
		c.Title = cmp.Or(c.Title, b.Title)
		c.Author = cmp.Or(c.Author, b.Author)
		c.Link = cmp.Or(c.Link, b.Link)
		if b.Text != "" && b.Text != c.Text {
			c.Text = strings.TrimSpace(c.Text + "\n\n" + b.Text)
		}
		c.Fields = append(c.Fields, b.Fields...)
		c.Footer = cmp.Or(c.Footer, b.Footer)
		c.Buttons = append(c.Buttons, b.Buttons...)
		for _, img := range b.Images {
			c.image(img.URL, img.Alt)
		}
	}
	if c.Title == "" && c.Link != "" && !c.empty() {
		c.Title = cmp.Or(a.ServiceName, c.Link)
	} else if c.Author == "" && a.ServiceName != c.Title {
		c.Author = a.ServiceName
	}
	if !c.empty() && c.Text == "" && c.Title == "" && len(c.Fields) == 0 && len(c.Images) == 0 {
		c.Text = cardText(v, a.Fallback)
	}
	return c, !c.empty()
}

// A carousel, video or standalone card has its own title and destination.
func cardsOf(v view, m slack.Msg) []cardOut {
	var out []cardOut
	var run slack.Blocks
	said := cardText(v, m.Text)
	flush := func() {
		if c, ok := blocksCard(v, run, said); ok {
			out = append(out, c)
		}
		run = slack.Blocks{}
	}
	for _, b := range m.Blocks.BlockSet {
		switch b := b.(type) {
		case *slack.CarouselBlock:
			flush()
			for _, item := range b.Elements {
				if item != nil {
					run.BlockSet = append(run.BlockSet, item)
					flush()
				}
			}
		case *slack.CardBlock, *slack.VideoBlock:
			flush()
			run.BlockSet = append(run.BlockSet, b)
			flush()
		default:
			run.BlockSet = append(run.BlockSet, b)
		}
	}
	flush()
	for _, a := range m.Attachments {
		if c, ok := attachmentCard(v, a); ok {
			out = append(out, c)
		} else if a.Fallback != "" && (len(m.Attachments) > 1 || m.Text != "" || len(out) > 0) && a.Fallback != m.Text {
			out = append(out, cardOut{Text: cardText(v, a.Fallback)})
		}
	}
	return out
}

func cardSnippet(cards []cardOut) string {
	for _, c := range cards {
		if line := cmp.Or(c.Title, c.Text, c.Pretext, c.Author, c.Footer); line != "" {
			return line
		}
		if len(c.Images) > 0 {
			return cmp.Or(c.Images[0].Alt, "Image")
		}
		if len(c.Fields) > 0 {
			return cmp.Or(c.Fields[0].Title, c.Fields[0].Value)
		}
		if len(c.Buttons) > 0 {
			return c.Buttons[0].Text
		}
	}
	return ""
}

func cardsOnly(m slack.Msg, cards []cardOut) bool {
	if len(cards) == 0 || len(m.Files) != 0 {
		return false
	}
	body := strings.TrimSpace(m.Text)
	return body == "" || (len(m.Attachments) == 1 && body == strings.TrimSpace(m.Attachments[0].Fallback))
}

// sameCards is whether two lists of cards say the same.
func sameCards(a, b []cardOut) bool {
	x, _ := json.Marshal(a)
	y, _ := json.Marshal(b)
	return bytes.Equal(x, y)
}
