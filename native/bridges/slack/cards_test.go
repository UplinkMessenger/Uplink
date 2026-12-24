// Tests native/bridges/slack/cards.go with Slack's own JSON: pictures, videos, forwarded messages and link previews
// become cards, a link that is not a web address is dropped, and pictures kept in Slack become files to download with
// the session.

package main

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/slack-go/slack"
)

func embeddedMessage(t *testing.T, body string) messageOut {
	t.Helper()
	var m slack.Msg
	if err := json.Unmarshal([]byte(body), &m); err != nil {
		t.Fatal(err)
	}
	return messageOf(testView(), "C1", true, m)
}

func TestImageAndVideoBlocks(t *testing.T) {
	m := embeddedMessage(t, `{"blocks":[
		{"type":"image","image_url":"https://images.example/chart","alt_text":"Sales"},
		{"type":"section","accessory":{"type":"image","image_url":"https://images.example/chart","alt_text":"Sales again"}},
		{"type":"context","elements":[{"type":"image","image_url":"https://images.example/person","alt_text":"Jo"}]},
		{"type":"video","title":{"type":"plain_text","text":"Demo"},"title_url":"https://example.org/watch","thumbnail_url":"https://images.example/demo","video_url":"https://example.org/embed"},
		{"type":"carousel","elements":[
			{"type":"card","title":{"type":"plain_text","text":"A"},"hero_image":{"type":"image","image_url":"https://images.example/a"}},
			{"type":"card","title":{"type":"plain_text","text":"B"}}]}
	]}`)
	if !m.CardsOnly || m.Text != "Sales" || len(m.Cards) != 4 || len(m.Cards[0].Images) != 2 ||
		m.Cards[1].Title != "Demo" || m.Cards[1].Link != "https://example.org/watch" || len(m.Cards[1].Images) != 1 ||
		m.Cards[2].Title != "A" || len(m.Cards[2].Images) != 1 || m.Cards[3].Title != "B" {
		t.Fatalf("wrong image/video layout: %+v", m)
	}
}

func TestForwardAndUnfurl(t *testing.T) {
	m := embeddedMessage(t, `{"text":"see https://example.org","attachments":[
		{"from_url":"https://example.org","service_name":"News","title":"Report","thumb_url":"https://images.example/preview","title_link":"javascript:alert(1)",
		 "actions":[{"type":"button","text":"Do","url":"file:///private"}]},
		{"message_blocks":[{"message":{"blocks":[{"type":"rich_text","elements":[
			{"type":"rich_text_section","elements":[{"type":"user","user_id":"UANN"},{"type":"text","text":" posted"}]},
			{"type":"rich_text_list","style":"ordered","elements":[{"type":"rich_text_section","elements":[{"type":"text","text":"First"}]}]}
		]}]}}]}]}`)
	if m.CardsOnly || len(m.Cards) != 2 || m.Cards[0].Source != "https://example.org" ||
		m.Cards[0].Link != m.Cards[0].Source || len(m.Cards[0].Buttons) != 0 || len(m.Cards[0].Images) != 1 ||
		!strings.Contains(m.Cards[1].Text, "Ann Lee posted\n1. First") {
		t.Fatalf("unexpected embed: %+v", m)
	}
}

func TestPrivateBlockFiles(t *testing.T) {
	m := embeddedMessage(t, `{"files":[{"id":"F1","mimetype":"image/png","name":"chart.png"},{"id":"F4","mode":"tombstone"}],
		"blocks":[
			{"type":"image","slack_file":{"id":"F1"}},
			{"type":"section","accessory":{"type":"image","slack_file":{"id":"F2"}}},
			{"type":"image","slack_file":{"id":"F4"}},
			{"type":"image","slack_file":{"url":"https://elsewhere.example/files-pri/T1-F5/file"}}],
		"attachments":[{"blocks":[{"type":"image","image_url":"https://files.slack.com/files-pri/T1-F3/chart.png"}]}]}`)
	if len(m.Cards) != 0 || len(m.Media) != 3 || m.Media[0].Name != "chart.png" ||
		m.Media[1].Pointer.File != "F2" || m.Media[2].Pointer.File != "F3" ||
		m.Media[2].Pointer.Team != "T1" || m.Media[2].Pointer.URL != "" {
		t.Fatalf("private files: %+v", m)
	}
}
