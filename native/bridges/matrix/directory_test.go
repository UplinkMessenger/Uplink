// Tests native/bridges/matrix/directory.go against a stand-in homeserver: searching invites nobody, and a first direct
// chat makes one private, encrypted room, however often it is asked for.

package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/id"
)

func TestDirectorySearchDoesNotInvite(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasSuffix(r.URL.Path, "/user_directory/search"):
			var req mautrix.ReqSearchUserDirectory
			if json.NewDecoder(r.Body).Decode(&req) != nil || req.SearchTerm != "Nia" || req.Limit != 30 {
				t.Errorf("query %+v", req)
			}
			fmt.Fprint(w, `{"results":[{"user_id":"@me:local"},{"user_id":"@nia:remote","display_name":"Nia"}]}`)
		case strings.HasSuffix(r.URL.Path, "/profile/@nia:remote"):
			fmt.Fprint(w, `{"displayname":"Nia"}`)
		default:
			t.Errorf("unexpected operation %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	c, err := mautrix.NewClient(server.URL, id.UserID("@me:local"), "")
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{"Nia", "@nia:remote"} {
		got, err := directory(context.Background(), c, q)
		if err != nil || len(got) != 1 || got[0]["id"] != "@nia:remote" {
			t.Fatalf("query %q: %v, %v", q, got, err)
		}
	}
}

func TestFirstDirectRequiresOnePrivateEncryptedRoom(t *testing.T) {
	var creates int
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/createRoom"):
			creates++
			var req struct {
				Invite []string `json:"invite"`
				Direct bool     `json:"is_direct"`
				Preset string   `json:"preset"`
				State  []struct {
					Type    string            `json:"type"`
					Content map[string]string `json:"content"`
				} `json:"initial_state"`
			}
			if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
				t.Error(err)
			}
			if len(req.Invite) != 1 || req.Invite[0] != "@nia:remote" || !req.Direct || req.Preset != "private_chat" ||
				len(req.State) != 1 || req.State[0].Type != "m.room.encryption" || req.State[0].Content["algorithm"] != "m.megolm.v1.aes-sha2" {
				t.Errorf("room: %+v", req)
			}
			fmt.Fprint(w, `{"room_id":"!new:local"}`)
		case strings.HasSuffix(r.URL.Path, "/account_data/m.direct"):
			fmt.Fprint(w, "{}")
		default:
			t.Errorf("unexpected operation %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	c, err := mautrix.NewClient(server.URL, "@me:local", "")
	if err != nil {
		t.Fatal(err)
	}
	saved, oldDirect, oldRooms := cli, direct, rooms
	defer func() { cli, direct, rooms = saved, oldDirect, oldRooms }()
	cli, direct, rooms = c, map[id.RoomID]id.UserID{}, map[id.RoomID]*roomInfo{}
	for range 2 {
		opened, err := beginDirect(context.Background(), c, "@nia:remote")
		if err != nil || opened["id"] != "!new:local" {
			t.Fatalf("%v %v", opened, err)
		}
	}
	if creates != 1 {
		t.Fatalf("created %d rooms", creates)
	}
}
