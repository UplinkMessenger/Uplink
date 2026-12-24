// Tests native/bridges/discord/voice_video.go: the camera and a shared screen in a Discord voice channel. Pictures are
// put together only from unbroken packets, need Discord's permission and codec, and travel with Discord's end-to-end
// encryption (DAVE).

package main

import (
	"bytes"
	"testing"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/pion/rtp"
	"github.com/thomas-vilte/dave-go/codecs"
	"github.com/thomas-vilte/dave-go/frame"
)

func TestVideoPacketLoss(t *testing.T) {
	var f vp8Frame
	f.push(1, 1, false, []byte{0x10, 1})
	if f.push(3, 1, true, []byte{0, 2}) != nil {
		t.Fatal("joined across loss")
	}
	f.push(4, 2, false, []byte{0x10, 1})
	if f.push(5, 3, true, []byte{0, 2}) != nil {
		t.Fatal("joined across timestamps")
	}
	f.push(65535, 4, false, []byte{0x10, 1})
	if !bytes.Equal(f.push(0, 4, true, []byte{0, 2}), []byte{1, 2}) {
		t.Fatal("sequence wrap")
	}
}

func TestVoiceVideoDenied(t *testing.T) {
	h, v := voiceSetup(t, false)
	joinAndConnect(t, h, v)
	if _, err := do(request{Op: "voice_video", Screen: true}); err == nil {
		t.Fatal("started screen without permission")
	}
}

func TestVideoCodecChange(t *testing.T) {
	h, v := voiceSetup(t, false)
	h.f.perms[voiceID] |= discordgo.PermissionVoiceStreamVideo
	joinAndConnect(t, h, v)
	if _, err := do(request{Op: "voice_video", Channel: "other", Video: true}); err == nil {
		t.Fatal("accepted stale call")
	}
	if _, err := do(request{Op: "voice_video", Channel: voiceID, Screen: true}); err != nil {
		t.Fatal(err)
	}
	v.sendJSON(vopSessionUpdate, map[string]any{"video_codec": "H264"})
	h.waitFor("voice_video_state", func(m map[string]any) bool { return m["channel"] == voiceID && m["can_video"] == false })
	if _, err := do(request{Op: "voice_video", Video: true}); err == nil {
		t.Fatal("unsupported codec")
	}
	v.sendJSON(vopSessionUpdate, map[string]any{"video_codec": "VP8"})
	h.waitFor("voice_video_state", func(m map[string]any) bool { return m["can_video"] == true })
	c := currentCall()
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.videoOn || c.screen {
		t.Fatal("resumed sharing automatically")
	}
}

func TestVoiceVideoWithDave(t *testing.T) {
	h, v := voiceSetup(t, true)
	h.f.perms[voiceID] |= discordgo.PermissionVoiceStreamVideo
	app := joinAndConnect(t, h, v)
	hearCarla(t, v, app, []byte("audio-ready"))
	if v.op(vopIdentify)["d"].(map[string]any)["video"] != true || v.op(vopVideo) == nil {
		t.Fatal("video not negotiated")
	}
	v.mu.Lock()
	key, peerKey, client := v.helperKey, v.carlaKey, v.client
	v.carlaNonce++
	nonce := v.carlaNonce
	v.mu.Unlock()
	// A key frame spanning multiple RTP packets. DAVE leaves the first ten
	// bytes readable and authenticates them along with the encrypted data.
	picture := append([]byte{0x10, 0, 0, 0x9d, 1, 0x2a, 16, 0, 16, 0}, bytes.Repeat([]byte("camera"), 575)...)
	var tx videoPackets
	send := func(ts uint32) {
		tx.write(ts, picture, func(seq uint16, ts uint32, last bool, payload []byte) {
			if err := app.video.WriteRTP(&rtp.Packet{Header: rtp.Header{Version: 2, Timestamp: ts, SequenceNumber: seq, Marker: last}, Payload: payload}); err != nil {
				t.Fatal(err)
			}
		})
	}
	for i, screen := range []bool{false, true} {
		if _, err := do(request{Op: "voice_video", Video: !screen, Screen: screen}); err != nil {
			t.Fatal(err)
		}
		if _, err := do(request{Op: "voice_mute", Mute: true}); err != nil || !h.f.called("video=true mute=true") {
			t.Fatal("mute stopped picture")
		}
		send(uint32(i+1) * 3000)
		var f vp8Frame
		var sealed []byte
		deadline := time.After(3 * time.Second)
		for sealed == nil {
			select {
			case p := <-v.fromHelp:
				if p.pt != vp8PT || p.ssrc != 4243 {
					t.Fatalf("bad video header %+v", p)
				}
				sealed = f.push(p.sequence, p.timestamp, p.marker, p.payload)
			case <-deadline:
				t.Fatal("no video from app")
			}
		}
		if !bytes.Equal(sealed[:10], picture[:10]) || bytes.Contains(sealed, picture[10:]) {
			t.Fatal("incorrect VP8 protection")
		}
		got, _, err := frame.Decrypt(frame.DecryptParams{Key: key, Ciphertext: sealed})
		if err != nil || !bytes.Equal(got, picture) {
			t.Fatalf("VP8 round trip: %v", err)
		}
	}
	if _, err := do(request{Op: "voice_video"}); err != nil {
		t.Fatal(err)
	}
	send(9000)
	select {
	case <-v.fromHelp:
		t.Fatal("sent video after stop")
	case <-time.After(80 * time.Millisecond):
	}
	// Receive a camera while our own is off.
	v.sendJSON(vopVideo, map[string]any{"user_id": carlaID, "audio_ssrc": carlaSSRC, "video_ssrc": 7778, "streams": []videoStream{{SSRC: 7778, Active: true, Quality: 100}}})
	for end := time.Now().Add(time.Second); len(v.ops2(vopSinkWants)) < 2 && time.Now().Before(end); {
		time.Sleep(5 * time.Millisecond)
	}
	wants := v.ops2(vopSinkWants)
	if len(wants) < 2 || wants[len(wants)-1]["d"].(map[string]any)["7778"] != float64(100) {
		t.Fatalf("no subscription: %v", wants)
	}
	sealed, err := codecs.Encrypt(codecs.CodecVP8, picture, peerKey, nonce)
	if err != nil {
		t.Fatal(err)
	}
	var rx videoPackets
	rx.write(9000, sealed, func(seq uint16, ts uint32, last bool, payload []byte) {
		header := rtpHeader(seq, ts, 7778)
		header[1] = vp8PT
		if last {
			header[1] |= 0x80
		}
		_, _ = v.udp.WriteToUDP(v.tr.seal(header, payload), client)
	})
	select {
	case got := <-app.frames:
		if !bytes.Equal(got, picture) {
			t.Fatal("received corrupted camera")
		}
	case <-time.After(3 * time.Second):
		t.Fatal("app never received camera")
	}
}
