package main

// Voice against a stand-in for Discord's voice server (fakeVoice): the main gateway's op 4 and its two answers, the
// voice gateway's ops, IP discovery, the transport's encryption, and DAVE for real: the stand-in plays another person
// in the channel (Carla) with an MLS group of their own (mls-go, as Discord's clients have libdave), who invites the
// helper by the key package it sends. Carla's frames are sealed, and the helper's opened, by this file's own reading of
// DAVE's frame format (Discord's protocol.md), not by the library the helper uses. The app's half is a pion peer.

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/coder/websocket"
	"github.com/pion/rtp"
	"github.com/pion/webrtc/v4"
	"github.com/thomas-vilte/mls-go"
	"github.com/thomas-vilte/mls-go/ciphersuite"
	"github.com/thomas-vilte/mls-go/credentials"
	memorystore "github.com/thomas-vilte/mls-go/storage/memory"
)

// --- the stand-in's half of the client ------------------------------------------------------------------------------

func (f *fake) SendVoiceState(guild, channel string, mute, deaf, video bool) error {
	f.note("voice_state %s %s mute=%v deaf=%v", guild, channel, mute, deaf)
	f.note("video=%v mute=%v", video, mute)
	f.mu.Lock()
	handler, server := f.handler, f.voiceServer
	f.mu.Unlock()
	if channel == "" || handler == nil || video || mute || deaf {
		return nil
	}
	// As Discord answers: the person's own voice state (with the voice session), then where the voice server is.
	go func() {
		handler(&discordgo.VoiceStateUpdate{VoiceState: &discordgo.VoiceState{GuildID: guild, ChannelID: channel, UserID: meID, SessionID: "voice-session-1", SelfMute: mute, SelfDeaf: deaf}})
		if c := currentCall(); c != nil && c.conn() == nil {
			handler(&discordgo.VoiceServerUpdate{GuildID: guild, Token: "voice-token-1", Endpoint: server})
		}
	}()
	return nil
}

func (f *fake) VoiceStates(guild string) []*discordgo.VoiceState {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]*discordgo.VoiceState(nil), f.voiceStates[guild]...)
}

func (f *fake) TakeVoiceStates(guild string, replace bool, set []*discordgo.VoiceState, gone []string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.voiceStates == nil {
		f.voiceStates = map[string][]*discordgo.VoiceState{}
	}
	f.voiceStates[guild] = mergeVoiceStates(f.voiceStates[guild], replace, set, gone)
}

func (f *fake) DialVoice(ctx context.Context, url string) (*websocket.Conn, error) {
	f.note("dial_voice %s", url)
	ws, _, err := websocket.Dial(ctx, strings.Replace(url, "wss://", "ws://", 1), nil)
	return ws, err
}

// --- DAVE as this file reads Discord's protocol.md --------------------------------------------------------------------

// mlsVector is an MLS variable-length vector: its length as a QUIC-style varint, then its bytes.
func mlsVector(b []byte) []byte {
	n := len(b)
	switch {
	case n < 0x40:
		return append([]byte{byte(n)}, b...)
	case n < 0x4000:
		return append([]byte{byte(0x40 | n>>8), byte(n)}, b...)
	}
	return append([]byte{byte(0x80 | n>>24), byte(n >> 16), byte(n >> 8), byte(n)}, b...)
}

// expandWithLabel is RFC 9420's ExpandWithLabel over HKDF-SHA256.
func expandWithLabel(secret []byte, label string, context []byte, length int) []byte {
	info := binary.BigEndian.AppendUint16(nil, uint16(length))
	info = append(info, mlsVector([]byte("MLS 1.0 "+label))...)
	info = append(info, mlsVector(context)...)
	out, err := hkdf.Expand(sha256.New, secret, string(info), length)
	if err != nil {
		panic(err)
	}
	return out
}

// daveKey is a sender's frame key for generation 0: the MLS exporter's "Discord Secure Frames v0" for their user id
// (little-endian), then the hash ratchet's first key.
func daveKey(t *testing.T, c *mls.Client, group []byte, user string) []byte {
	t.Helper()
	id, _ := strconv.ParseUint(user, 10, 64)
	base, err := c.Export(context.Background(), group, "Discord Secure Frames v0", binary.LittleEndian.AppendUint64(nil, id), 16)
	if err != nil {
		t.Fatal(err)
	}
	return expandWithLabel(base, "key", binary.BigEndian.AppendUint32(nil, 0), 16)
}

// daveNonce is the 12-byte AES-GCM nonce for a frame's 4-byte nonce: zeros, then it little-endian.
func daveNonce(n uint32) []byte {
	b := make([]byte, 12)
	binary.LittleEndian.PutUint32(b[8:], n)
	return b
}

func uleb128(v uint32) []byte {
	var out []byte
	for {
		b := byte(v & 0x7f)
		v >>= 7
		if v == 0 {
			return append(out, b)
		}
		out = append(out, b|0x80)
	}
}

// daveSeal is an Opus frame as a DAVE frame: all of it sealed, the tag cut to 8 bytes, the nonce, the supplemental
// size and the magic marker.
func daveSeal(key []byte, nonce uint32, opus []byte) []byte {
	block, _ := aes.NewCipher(key)
	g, _ := cipher.NewGCM(block)
	sealed := g.Seal(nil, daveNonce(nonce), opus, nil)
	ct, tag := sealed[:len(opus)], sealed[len(opus):len(opus)+8]
	n := uleb128(nonce)
	out := append(append(append([]byte{}, ct...), tag...), n...)
	return append(out, byte(8+len(n)+1+2), 0xfa, 0xfa)
}

// daveOpen reads a DAVE frame of Opus sealed with [key]: the frame's words, or an error. The 8-byte tag is checked
// by sealing the words again (Go's GCM takes no tag that short).
func daveOpen(key []byte, frame []byte) ([]byte, error) {
	if len(frame) < 12 || frame[len(frame)-1] != 0xfa || frame[len(frame)-2] != 0xfa {
		return nil, errors.New("no DAVE marker")
	}
	supp := int(frame[len(frame)-3])
	body := frame[:len(frame)-supp]
	tag := frame[len(frame)-supp : len(frame)-supp+8]
	var nonce uint32
	for i, shift := len(frame)-supp+8, 0; i < len(frame)-3; i, shift = i+1, shift+7 {
		nonce |= uint32(frame[i]&0x7f) << shift
	}
	block, _ := aes.NewCipher(key)
	g, _ := cipher.NewGCM(block)
	// GCM's keystream for the body: seal zeros of its length and XOR.
	zeros := make([]byte, len(body))
	stream := g.Seal(nil, daveNonce(nonce), zeros, nil)[:len(body)]
	words := make([]byte, len(body))
	for i := range body {
		words[i] = body[i] ^ stream[i]
	}
	again := g.Seal(nil, daveNonce(nonce), words, nil)
	if !bytes.Equal(again[len(words):len(words)+8], tag) {
		return nil, errors.New("the tag does not match")
	}
	return words, nil
}

// --- the stand-in voice server --------------------------------------------------------------------------------------

type fakeVoice struct {
	t    *testing.T
	srv  *httptest.Server
	udp  *net.UDPConn
	key  []byte
	tr   *transport
	dave bool

	mu       sync.Mutex
	ops      []map[string]any
	ws       *websocket.Conn
	seq      uint16
	client   *net.UDPAddr
	closeAt  int // a close code to end the voice gateway with, once set
	kp       chan []byte
	fromHelp chan rtpPacket

	// Carla, in the channel before the helper, with the MLS group.
	carla      *mls.Client
	group      []byte
	extSender  []byte
	helperKey  []byte
	carlaKey   []byte
	carlaNonce uint32
}

const carlaSSRC = 7777

func newFakeVoice(t *testing.T, dave bool) *fakeVoice {
	v := &fakeVoice{t: t, dave: dave, key: make([]byte, 32), kp: make(chan []byte, 4), fromHelp: make(chan rtpPacket, 64)}
	_, _ = rand.Read(v.key)
	tr, err := newTransport(modeAESGCM, v.key)
	if err != nil {
		t.Fatal(err)
	}
	v.tr = tr
	v.udp, err = net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	go v.serveUDP()
	if dave {
		v.makeGroup()
	}
	v.srv = httptest.NewServer(http.HandlerFunc(v.serveWS))
	t.Cleanup(func() {
		v.srv.Close()
		_ = v.udp.Close()
	})
	return v
}

// makeGroup is Carla's MLS group, as a Discord client already in the channel has it: ciphersuite 2, the gateway as
// its external sender, the channel's id as its group id.
func (v *fakeVoice) makeGroup() {
	t := v.t
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	pub, _ := priv.PublicKey.ECDH()
	v.extSender = append(mlsVector(pub.Bytes()), credentials.NewBasicCredentialFromUint64(1).Marshal()...)
	id, _ := strconv.ParseUint(carlaID, 10, 64)
	store := memorystore.NewStore()
	v.carla, err = mls.NewClient(binary.BigEndian.AppendUint64(nil, id), ciphersuite.MLS128DHKEMP256, mls.WithStorage(store, store), mls.WithCacheStrategy(mls.CacheNone))
	if err != nil {
		t.Fatal(err)
	}
	ch, _ := strconv.ParseUint(voiceID, 10, 64)
	kp, err := v.carla.FreshKeyPackageBytes(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	v.group, err = v.carla.CreateGroupWithExternalSender(context.Background(), binary.BigEndian.AppendUint64(nil, ch), kp, v.extSender)
	if err != nil {
		t.Fatal(err)
	}
}

// endpoint is the server's address as VOICE_SERVER_UPDATE gives one: a host and port.
func (v *fakeVoice) endpoint() string { return strings.TrimPrefix(v.srv.URL, "http://") }

func (v *fakeVoice) sendJSON(op int, d any) {
	v.mu.Lock()
	ws := v.ws
	v.seq++
	seq := v.seq
	v.mu.Unlock()
	b, _ := json.Marshal(map[string]any{"op": op, "d": d, "seq": seq})
	_ = ws.Write(context.Background(), websocket.MessageText, b)
}

func (v *fakeVoice) sendBinary(op byte, p []byte) {
	v.mu.Lock()
	ws := v.ws
	v.seq++
	seq := v.seq
	v.mu.Unlock()
	_ = ws.Write(context.Background(), websocket.MessageBinary, append(binary.BigEndian.AppendUint16(nil, seq), append([]byte{op}, p...)...))
}

func (v *fakeVoice) serveWS(w http.ResponseWriter, r *http.Request) {
	if r.URL.Query().Get("v") != "8" {
		http.Error(w, "no version", 400)
		return
	}
	ws, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	ws.SetReadLimit(1 << 20)
	v.mu.Lock()
	v.ws = ws
	v.mu.Unlock()
	v.sendJSON(vopHello, map[string]any{"heartbeat_interval": 1000, "v": 8})
	for {
		mt, data, err := ws.Read(context.Background())
		if err != nil {
			return
		}
		if mt == websocket.MessageBinary {
			if len(data) > 0 && data[0] == vopDaveKeyPackage {
				v.kp <- append([]byte(nil), data[1:]...)
				v.note(map[string]any{"op": float64(vopDaveKeyPackage)})
			}
			continue
		}
		var m map[string]any
		_ = json.Unmarshal(data, &m)
		v.note(m)
		d, _ := m["d"].(map[string]any)
		switch int(m["op"].(float64)) {
		case vopIdentify:
			port := v.udp.LocalAddr().(*net.UDPAddr).Port
			v.sendJSON(vopReady, map[string]any{"ssrc": 4242, "ip": "127.0.0.1", "port": port, "modes": []string{modeXChaCha, modeAESGCM}, "streams": []videoStream{{SSRC: 4243, RTX: 4244, RID: "100", Type: "video", Quality: 100}}})
		case vopSelectProtocol:
			key := make([]int, len(v.key))
			for i, b := range v.key {
				key[i] = int(b)
			}
			version := 0
			if v.dave {
				version = 1
			}
			// Carla is in the call already.
			v.sendJSON(vopClientsConnect, map[string]any{"user_ids": []string{carlaID}})
			v.sendJSON(vopSessionDesc, map[string]any{"mode": modeAESGCM, "secret_key": key, "dave_protocol_version": version, "video_codec": "VP8"})
			if v.dave {
				v.sendBinary(vopDaveExtSender, v.extSender)
				go v.invite()
			}
		case vopHeartbeat:
			v.sendJSON(vopHeartbeatAck, map[string]any{"t": d["t"]})
		}
		v.mu.Lock()
		code := v.closeAt
		v.mu.Unlock()
		if code != 0 {
			_ = ws.Close(websocket.StatusCode(code), "")
			return
		}
	}
}

// invite is Carla taking the helper into the group by the key package it sent: a commit (which Carla takes up) and
// a welcome for the helper, sent as op 30 with transition 0 (at once, nothing to wait for).
func (v *fakeVoice) invite() {
	t := v.t
	select {
	case kp := <-v.kp:
		_, welcome, err := v.carla.InviteMember(context.Background(), v.group, kp)
		if err != nil {
			t.Errorf("invite the helper: %v", err)
			return
		}
		v.mu.Lock()
		v.helperKey = daveKey(t, v.carla, v.group, meID)
		v.carlaKey = daveKey(t, v.carla, v.group, carlaID)
		v.mu.Unlock()
		v.sendBinary(vopDaveWelcome, append(binary.BigEndian.AppendUint16(nil, 0), welcome...))
	case <-time.After(5 * time.Second):
		t.Error("the helper sent no key package")
	}
}

func (v *fakeVoice) note(m map[string]any) {
	v.mu.Lock()
	v.ops = append(v.ops, m)
	v.mu.Unlock()
}

// op is the first op [n] the helper sent, or nil.
func (v *fakeVoice) op(n int) map[string]any {
	v.mu.Lock()
	defer v.mu.Unlock()
	for _, m := range v.ops {
		if m["op"] == float64(n) {
			return m
		}
	}
	return nil
}

func (v *fakeVoice) ops2(n int) []map[string]any {
	v.mu.Lock()
	defer v.mu.Unlock()
	var out []map[string]any
	for _, m := range v.ops {
		if m["op"] == float64(n) {
			out = append(out, m)
		}
	}
	return out
}

func (v *fakeVoice) serveUDP() {
	buf := make([]byte, 2048)
	for {
		n, from, err := v.udp.ReadFromUDP(buf)
		if err != nil {
			return
		}
		p := buf[:n]
		switch {
		case n == 74 && binary.BigEndian.Uint16(p) == 1:
			v.mu.Lock()
			v.client = from
			v.mu.Unlock()
			answer := make([]byte, 74)
			binary.BigEndian.PutUint16(answer, 2)
			binary.BigEndian.PutUint16(answer[2:], 70)
			copy(answer[4:], p[4:8])
			copy(answer[8:], "203.0.113.9")
			binary.BigEndian.PutUint16(answer[72:], 50123)
			_, _ = v.udp.WriteToUDP(answer, from)
		case n == 8:
			// A keep-alive.
		default:
			if pkt, ok := v.tr.open(p); ok {
				pkt.payload = append([]byte(nil), pkt.payload...)
				v.fromHelp <- pkt
			}
		}
	}
}

// carlaSays sends one frame of Carla's to the helper: DAVE-sealed where DAVE is on, under the transport, with an RTP
// header extension as Discord's own packets carry one.
func (v *fakeVoice) carlaSays(seq uint16, opus []byte) {
	v.mu.Lock()
	client, key := v.client, v.carlaKey
	v.carlaNonce++
	nonce := v.carlaNonce
	v.mu.Unlock()
	if client == nil {
		return
	}
	frame := opus
	if v.dave {
		if key == nil {
			return
		}
		frame = daveSeal(key, nonce, opus)
	}
	h := rtpHeader(seq, uint32(seq)*960, carlaSSRC)
	h[0] |= 0x10
	// One 32-bit word of extension: the audio level (id 1).
	h = append(h, 0xbe, 0xde, 0, 1)
	body := append([]byte{0x10, 0x7f, 0, 0}, frame...)
	_, _ = v.udp.WriteToUDP(v.tr.seal(h, body), client)
}

// --- the app's half: a pion peer, as the app's own WebRTC offers ------------------------------------------------------

type fakeApp struct {
	pc     *webrtc.PeerConnection
	mic    *webrtc.TrackLocalStaticRTP
	heard  chan []byte
	video  *webrtc.TrackLocalStaticRTP
	frames chan []byte
}

func newFakeApp(t *testing.T) *fakeApp {
	m := &webrtc.MediaEngine{}
	if err := m.RegisterDefaultCodecs(); err != nil {
		t.Fatal(err)
	}
	s := webrtc.SettingEngine{}
	s.SetIncludeLoopbackCandidate(true)
	s.SetIPFilter(func(ip net.IP) bool { return ip.IsLoopback() })
	s.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	pc, err := webrtc.NewAPI(webrtc.WithMediaEngine(m), webrtc.WithSettingEngine(s)).NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		t.Fatal(err)
	}
	mic, _ := webrtc.NewTrackLocalStaticRTP(webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2}, "mic", "app")
	if _, err := pc.AddTransceiverFromTrack(mic, webrtc.RTPTransceiverInit{Direction: webrtc.RTPTransceiverDirectionSendrecv}); err != nil {
		t.Fatal(err)
	}
	// The app offers a picture too, in every call.
	video, _ := webrtc.NewTrackLocalStaticRTP(webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeVP8, ClockRate: 90000}, "picture", "app")
	if _, err := pc.AddTransceiverFromTrack(video, webrtc.RTPTransceiverInit{Direction: webrtc.RTPTransceiverDirectionSendrecv}); err != nil {
		t.Fatal(err)
	}
	a := &fakeApp{pc: pc, mic: mic, heard: make(chan []byte, 64), video: video, frames: make(chan []byte, 8)}
	pc.OnTrack(func(tr *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
		var frame vp8Frame
		for {
			p, _, err := tr.ReadRTP()
			if err != nil {
				return
			}
			if tr.Kind() == webrtc.RTPCodecTypeVideo {
				if data := frame.push(p.SequenceNumber, p.Timestamp, p.Marker, p.Payload); data != nil {
					a.frames <- data
				}
				continue
			}
			a.heard <- append([]byte(nil), p.Payload...)
		}
	})
	t.Cleanup(func() { _ = pc.Close() })
	return a
}

func (a *fakeApp) offer(t *testing.T) string {
	o, err := a.pc.CreateOffer(nil)
	if err != nil {
		t.Fatal(err)
	}
	done := webrtc.GatheringCompletePromise(a.pc)
	_ = a.pc.SetLocalDescription(o)
	<-done
	return a.pc.LocalDescription().SDP
}

// --- the tests ------------------------------------------------------------------------------------------------------

// voiceSetup is a signed-in helper whose server has the voice channel Lounge with Ann in it (muted), and the stand-in
// voice server op 4 leads to.
func voiceSetup(t *testing.T, dave bool) (*harness, *fakeVoice) {
	h := setup(t)
	v := newFakeVoice(t, dave)
	h.f.voiceServer = v.endpoint()
	h.f.voiceStates = map[string][]*discordgo.VoiceState{serverID: {{GuildID: serverID, ChannelID: voiceID, UserID: annID, SelfMute: true}}}
	h.f.perms[voiceID] = discordgo.PermissionViewChannel | discordgo.PermissionVoiceConnect | discordgo.PermissionVoiceSpeak
	h.signIn()
	t.Cleanup(func() {
		if c := currentCall(); c != nil {
			c.leave(false)
		}
	})
	return h, v
}

func TestVoiceAvatarArrivesWithoutAnotherStateChange(t *testing.T) {
	h := setup(t)
	member := &discordgo.Member{User: &discordgo.User{ID: carlaID, Username: "Carla", Avatar: "abcd"}}
	h.f.voiceStates = map[string][]*discordgo.VoiceState{serverID: {{GuildID: serverID, ChannelID: voiceID, UserID: carlaID, Member: member}}}
	h.f.perms[voiceID] = discordgo.PermissionViewChannel
	h.f.files[userIcon(personOf(member.User, nil)).URL] = "PNG-Carla"
	h.signIn()
	r, err := do(request{Op: "voice_channels", Team: serverID})
	if err != nil || !strings.Contains(encode(t, r), `"avatar":null`) {
		t.Fatalf("initial list: %v %v", r, err)
	}
	e := h.waitFor("voice_avatar", func(e map[string]any) bool { return e["id"] == carlaID })
	path, ok := cachedAvatar(userIcon(personOf(member.User, nil)))
	if !ok || e["avatar"] != path {
		t.Fatalf("missing photo: %v", e)
	}
}

func TestVoiceChannelsListed(t *testing.T) {
	h, _ := voiceSetup(t, false)
	res, err := do(request{Op: "voice_channels", Team: serverID})
	if err != nil {
		t.Fatal(err)
	}
	// Ann's avatar is the helper's cached copy, a file whose path changes run to run.
	got := regexp.MustCompile(`"avatar":"[^"]*/avatars/[0-9a-f]+\.png"`).ReplaceAllString(encode(t, res), `"avatar":"cached"`)
	want := `[{"id":"` + voiceID + `","name":"Lounge","category":"","category_id":"","category_position":-1,"position":0,"stage":false,"can_connect":true,"can_speak":true,"limit":0,"bitrate":0,"people":[{"id":"` + annID + `","name":"Ann Lee","avatar":"cached","muted":true,"deafened":false,"video":false,"streaming":false,"speaking":false}]}]`
	if got != want {
		t.Fatalf("voice_channels:\n got %s\nwant %s", got, want)
	}
	// Someone coming into a voice channel is said, for the list to be read again.
	h.f.handler(&discordgo.VoiceStateUpdate{VoiceState: &discordgo.VoiceState{GuildID: serverID, ChannelID: voiceID, UserID: benID}})
	h.waitFor("voice_states", func(m map[string]any) bool { return m["team"] == serverID })
	// The text channels' list still leaves voice out.
	chans, _ := do(request{Op: "channels", Team: serverID})
	if strings.Contains(encode(t, chans), voiceID) {
		t.Fatal("a voice channel was listed among the text channels")
	}
}

// joinAndConnect joins Lounge and connects the app's peer for Carla; it gives the app.
func joinAndConnect(t *testing.T, h *harness, v *fakeVoice) *fakeApp {
	t.Helper()
	res, err := do(request{Op: "voice_join", Team: serverID, Channel: voiceID})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(encode(t, res), `"id":"`+annID+`"`) {
		t.Fatalf("voice_join said: %s", encode(t, res))
	}
	app := newFakeApp(t)
	ans, err := do(request{Op: "voice_offer", Who: whoArg{id: carlaID}, SDP: app.offer(t)})
	if err != nil {
		t.Fatal(err)
	}
	if err := app.pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: ans.(map[string]any)["sdp"].(string)}); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(ans.(map[string]any)["sdp"].(string), "127.0.0.1") {
		t.Fatal("the helper's answer offered more than the loopback")
	}
	// Carla's SSRC, as the voice gateway says when she speaks.
	v.sendJSON(vopSpeaking, map[string]any{"user_id": carlaID, "ssrc": carlaSSRC, "speaking": 1})
	h.waitFor("voice_speaking", func(m map[string]any) bool { return m["who"] == carlaID })
	return app
}

// hearCarla has Carla say [words] until the app hears them as they were said.
func hearCarla(t *testing.T, v *fakeVoice, app *fakeApp, words []byte) {
	t.Helper()
	deadline := time.Now().Add(8 * time.Second)
	for seq := uint16(100); time.Now().Before(deadline); seq++ {
		v.carlaSays(seq, words)
		select {
		case got := <-app.heard:
			if !bytes.Equal(got, words) {
				t.Fatalf("the app heard %x, not Carla's %x", got, words)
			}
			return
		case <-time.After(20 * time.Millisecond):
		}
	}
	t.Fatal("the app never heard Carla")
}

// speakToDiscord has the app's microphone say [words] until Discord's server has them; gives the packet.
func speakToDiscord(t *testing.T, v *fakeVoice, app *fakeApp, words []byte) rtpPacket {
	t.Helper()
	deadline := time.Now().Add(8 * time.Second)
	for seq := uint16(1); time.Now().Before(deadline); seq++ {
		_ = app.mic.WriteRTP(&rtp.Packet{Header: rtp.Header{Version: 2, SequenceNumber: seq, Timestamp: uint32(seq) * 960}, Payload: words})
		select {
		case p := <-v.fromHelp:
			return p
		case <-time.After(20 * time.Millisecond):
		}
	}
	t.Fatal("Discord never heard the microphone")
	return rtpPacket{}
}

func TestVoiceJoinWithoutDave(t *testing.T) {
	h, v := voiceSetup(t, false)
	app := joinAndConnect(t, h, v)

	// What was said to Discord: op 4 on the main gateway, then the voice gateway's Identify and Select Protocol.
	if !h.f.called("voice_state " + serverID + " " + voiceID + " mute=false deaf=false") {
		t.Fatal("no op 4 for the channel")
	}
	if !h.f.called("dial_voice wss://" + v.endpoint() + "/?v=8") {
		t.Fatal("the voice gateway was not opened at version 8")
	}
	id := v.op(vopIdentify)["d"].(map[string]any)
	if id["server_id"] != serverID || id["user_id"] != meID || id["session_id"] != "voice-session-1" || id["token"] != "voice-token-1" || id["max_dave_protocol_version"] != float64(1) {
		t.Fatalf("identify: %v", id)
	}
	sel := v.op(vopSelectProtocol)["d"].(map[string]any)
	data := sel["data"].(map[string]any)
	if sel["protocol"] != "udp" || data["address"] != "203.0.113.9" || data["port"] != float64(50123) || data["mode"] != modeAESGCM {
		t.Fatalf("select protocol: %v", sel)
	}

	// Carla's sound reaches the app as she sent it, through the transport and an RTP header extension.
	hearCarla(t, v, app, []byte("carla-opus-frame"))
	// The app's microphone reaches Discord as it was encoded, after op 5 said this side speaks.
	p := speakToDiscord(t, v, app, []byte("my-opus-frame-1"))
	if !bytes.Equal(p.payload, []byte("my-opus-frame-1")) || p.ssrc != 4242 {
		t.Fatalf("Discord heard %q from %d", p.payload, p.ssrc)
	}
	// Op 5 goes out on the gateway before the first packet on UDP; the stand-in may read them in either order.
	for end := time.Now().Add(2 * time.Second); v.op(vopSpeaking) == nil && time.Now().Before(end); {
		time.Sleep(10 * time.Millisecond)
	}
	if sp := v.op(vopSpeaking); sp == nil || sp["d"].(map[string]any)["speaking"] != float64(1) || sp["d"].(map[string]any)["ssrc"] != float64(4242) {
		t.Fatalf("no speaking before the sound: %v", sp)
	}
	// Quiet: five frames of silence and op 5 with nothing.
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) && len(v.ops2(vopSpeaking)) < 2 {
		time.Sleep(20 * time.Millisecond)
	}
	if sp := v.ops2(vopSpeaking); len(sp) < 2 || sp[1]["d"].(map[string]any)["speaking"] != float64(0) {
		t.Fatalf("speaking never ended: %v", sp)
	}
	silent := 0
	for len(v.fromHelp) > 0 {
		if isSilence((<-v.fromHelp).payload) {
			silent++
		}
	}
	if silent < 5 {
		t.Fatalf("%d frames of silence, not 5", silent)
	}

	// Muted: Discord is told, and nothing goes.
	if _, err := do(request{Op: "voice_mute", Mute: true}); err != nil {
		t.Fatal(err)
	}
	if !h.f.called("voice_state " + serverID + " " + voiceID + " mute=true deaf=false") {
		t.Fatal("muting did not tell Discord")
	}

	// Someone comes into the channel, and goes.
	h.f.handler(&discordgo.VoiceStateUpdate{VoiceState: &discordgo.VoiceState{GuildID: serverID, ChannelID: voiceID, UserID: benID}})
	h.waitFor("voice_member", func(m map[string]any) bool {
		p, _ := m["person"].(map[string]any)
		return p["id"] == benID && p["name"] == "Benny" && m["gone"] == nil
	})
	h.f.handler(&discordgo.VoiceStateUpdate{VoiceState: &discordgo.VoiceState{GuildID: serverID, UserID: benID}, BeforeUpdate: &discordgo.VoiceState{ChannelID: voiceID}})
	h.waitFor("voice_member", func(m map[string]any) bool { return m["gone"] == true })

	// Leaving tells Discord (op 4 with no channel).
	if _, err := do(request{Op: "voice_leave"}); err != nil {
		t.Fatal(err)
	}
	if !h.f.called("voice_state "+serverID+"  mute=false deaf=false") || currentCall() != nil {
		t.Fatal("leaving did not leave")
	}
}

func TestVoiceWithDave(t *testing.T) {
	h, v := voiceSetup(t, true)
	app := joinAndConnect(t, h, v)
	// The helper sent a key package, and was taken into Carla's group by the welcome.
	if v.op(vopDaveKeyPackage) == nil {
		t.Fatal("no key package")
	}
	// Carla's frames, sealed as DAVE seals them, are opened before the app hears them.
	hearCarla(t, v, app, []byte("carla-e2ee-frame"))
	// The microphone's go to Discord sealed: Discord's server can't read them, Carla can.
	p := speakToDiscord(t, v, app, []byte("my-e2ee-frame"))
	if bytes.Contains(p.payload, []byte("my-e2ee-frame")) {
		t.Fatal("the microphone went to Discord unsealed")
	}
	v.mu.Lock()
	key := v.helperKey
	v.mu.Unlock()
	words, err := daveOpen(key, p.payload)
	if err != nil || !bytes.Equal(words, []byte("my-e2ee-frame")) {
		t.Fatalf("Carla could not read the helper's frame: %q %v", words, err)
	}
}

func TestVoiceEndedByDiscord(t *testing.T) {
	h, v := voiceSetup(t, false)
	joinAndConnect(t, h, v)
	v.mu.Lock()
	v.closeAt = 4014
	v.mu.Unlock()
	// The next heartbeat is answered by the close.
	h.waitFor("voice_ended", func(m map[string]any) bool {
		return m["channel"] == voiceID && strings.Contains(m["error"].(string), "disconnected")
	})
	if currentCall() != nil {
		t.Fatal("the call was kept after Discord ended it")
	}
}

func TestVoiceJoinRefused(t *testing.T) {
	_, _ = voiceSetup(t, false)
	if _, err := do(request{Op: "voice_join", Team: serverID, Channel: chanID}); err == nil {
		t.Fatal("a text channel was joined as a voice one")
	}
	if _, err := do(request{Op: "voice_offer", Who: whoArg{id: annID}, SDP: "x"}); !errors.Is(err, errNoCall) {
		t.Fatalf("an offer outside a call: %v", err)
	}
}
