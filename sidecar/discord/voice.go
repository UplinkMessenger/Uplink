package main

// Voice channels, joined as the person themselves (Matt, 2026-12-13: "is there a more reliable way we can join voice
// chats in discord from our app? the bot is kinda combersome it'd be better if we could just inspect how the web app
// does it and proxy through a bridge"). PROTOCOL.md, Voice, says what the app asks and is told.
//
// How it goes, as Discord's own clients do it (Discord's voice documentation, discord-userdoccers, and disgo's and
// discord.js's voice code, which this follows):
//
//  1. On the main gateway, op 4 (the voice state update) names the channel. Discord answers with two events, both
//     needed: VOICE_STATE_UPDATE (the person's own, carrying the voice session's id) and VOICE_SERVER_UPDATE (the
//     voice server's address and a token for it).
//  2. The voice gateway (wss://<endpoint>/?v=8): Hello, then Identify (with DAVE asked for), Ready (this side's SSRC
//     and the media server's address), IP discovery over UDP, Select Protocol (UDP, with an AEAD mode), and Session
//     Description (the transport's key and the DAVE version). Heartbeats carry the last sequence number heard.
//  3. DAVE, Discord's end-to-end encryption, which every voice channel has needed since 1 March 2026 (stage channels
//     excepted): an MLS group the voice gateway delivers for (ops 21 to 31), from which each person's frame keys come.
//     dave-go (github.com/thomas-vilte/dave-go, on mls-go) does all of it, in Go.
//  4. Opus and VP8 over RTP on UDP. DAVE protects frames and the transport protects individual packets.
//
// The sound goes between Discord and the app's own call screen through voice_rtc.go: each person's frames to the app
// as they came (DAVE opened, never decoded), the app's microphone to Discord as the app encoded it.
//
// The website's own client speaks WebRTC to Discord's media servers in place of UDP; Discord's desktop app speaks
// UDP, as this does. Everything else (the main gateway, the voice gateway's ops, DAVE) is the same for both.

import (
	"cmp"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"math/rand/v2"
	"net"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/coder/websocket"
	"github.com/disgoorg/godave"
	"github.com/google/uuid"
	"github.com/pion/rtp"
	"github.com/pion/webrtc/v4"
	davesession "github.com/thomas-vilte/dave-go/session"
)

const (
	// voiceGatewayVersion is the voice gateway's version asked for: 8, the one Discord's documentation names (with
	// sequence numbers, buffered resume and DAVE).
	voiceGatewayVersion = 8
	// voiceStateFlags is op 4's `flags` as Discord's website sends it: ALLOW_VOICE_RECORDING (1<<1). Not yet seen
	// from the website itself (README.md, Not tried against Discord).
	voiceStateFlags = 2
	// voiceWait is how long joining waits for each answer: Discord says nothing at all where a channel is full.
	voiceWait = 15 * time.Second
	// The voice gateway's ops (Discord's voice documentation and discord-userdoccers).
	vopIdentify          = 0
	vopSelectProtocol    = 1
	vopReady             = 2
	vopHeartbeat         = 3
	vopSessionDesc       = 4
	vopSpeaking          = 5
	vopHeartbeatAck      = 6
	vopResume            = 7
	vopHello             = 8
	vopResumed           = 9
	vopClientsConnect    = 11
	vopClientDisconnect  = 13
	vopSessionUpdate     = 14
	vopDavePrepare       = 21
	vopDaveExecute       = 22
	vopDaveReady         = 23
	vopDavePrepareEpoch  = 24
	vopDaveExtSender     = 25
	vopDaveKeyPackage    = 26
	vopDaveProposals     = 27
	vopDaveCommitWelcome = 28
	vopDaveAnnounce      = 29
	vopDaveWelcome       = 30
	vopDaveInvalid       = 31
)

// --- what the app is told -------------------------------------------------------------------------------------------

// voicerOut is someone in a voice channel, as the app is told them.
type voicerOut struct {
	ID        string  `json:"id"`
	Name      string  `json:"name"`
	Avatar    *string `json:"avatar"`
	Muted     bool    `json:"muted"`
	Deafened  bool    `json:"deafened"`
	Video     bool    `json:"video"`
	Streaming bool    `json:"streaming"`
	Speaking  bool    `json:"speaking"`
}

// voiceChannelOut is a server's voice or stage channel, as `voice_channels` lists it.
type voiceChannelOut struct {
	ID               string      `json:"id"`
	Name             string      `json:"name"`
	Category         string      `json:"category"`
	CategoryID       string      `json:"category_id"`
	CategoryPosition int         `json:"category_position"`
	Position         int         `json:"position"`
	Stage            bool        `json:"stage"`
	CanConnect       bool        `json:"can_connect"`
	CanSpeak         bool        `json:"can_speak"`
	Limit            int         `json:"limit"`
	Bitrate          int         `json:"bitrate"`
	People           []voicerOut `json:"people"`
}

func voiceKind(ch *discordgo.Channel) bool {
	return ch != nil && (ch.Type == discordgo.ChannelTypeGuildVoice || ch.Type == discordgo.ChannelTypeGuildStageVoice)
}

// may is whether the person has [perm] in a channel; true where it can't be worked out (Discord refuses what may not).
func (a *account) may(ch *discordgo.Channel, perm int64) bool {
	p, ok := a.cli.Permissions(ch.ID)
	return !ok || p&discordgo.PermissionAdministrator != 0 || p&perm != 0
}

// voicer is one voice state as the app is told it.
func (a *account) voicer(g *discordgo.Guild, vs *discordgo.VoiceState) voicerOut {
	m := vs.Member
	if m == nil || m.User == nil {
		for _, known := range a.cli.Members(g.ID) {
			if known != nil && known.User != nil && known.User.ID == vs.UserID {
				m = known
				break
			}
		}
	}
	who, known := seen.person(vs.UserID)
	if m != nil && m.User != nil {
		member := personOf(m.User, m)
		member.Avatar = cmp.Or(member.Avatar, who.Avatar)
		member.Name = cmp.Or(member.Name, who.Name)
		who, known = member, true
	}
	out := voicerOut{ID: vs.UserID, Name: who.Name, Muted: vs.Mute || vs.SelfMute || vs.Suppress, Deafened: vs.Deaf || vs.SelfDeaf, Video: vs.SelfVideo, Streaming: vs.SelfStream}
	if !known {
		id := vs.UserID
		if _, loading := a.voicePictures.LoadOrStore(id, true); !loading {
			spawn(func() {
				defer a.voicePictures.Delete(id)
				picturesAtOnce <- struct{}{}
				defer func() { <-picturesAtOnce }()
				if _, err := a.who(bg(), id); err == nil && !a.leftOut(g.ID) {
					event("voice_states", map[string]any{"team": g.ID})
				}
			})
		}
	} else if pic := userIcon(who); pic.URL != "" {
		// Send the photo as soon as it arrives, even if nobody changes voice
		// state again. Avoid launching a download per roster refresh.
		if path, ok := cachedAvatar(pic); ok {
			out.Avatar = &path
		} else if _, loading := a.voicePictures.LoadOrStore(pic.Key, true); !loading {
			spawn(func() {
				defer a.voicePictures.Delete(pic.Key)
				picturesAtOnce <- struct{}{}
				defer func() { <-picturesAtOnce }()
				if path := a.avatar(bg(), pic); path != "" && !a.leftOut(g.ID) {
					event("voice_avatar", map[string]any{"id": who.ID, "avatar": path})
				}
			})
		}
	}
	if c := currentCall(); c != nil && c.guild == g.ID {
		out.Speaking = c.speakingNow(vs.UserID)
	}
	return out
}

// voiceChannels is `voice_channels`: a server's voice and stage channels the person can see, in Discord's order,
// each with who is in it.
func (a *account) voiceChannels(team string) (any, error) {
	g, err := a.server(team)
	if err != nil {
		return nil, err
	}
	a.subscribe(g.ID)
	states := a.cli.VoiceStates(g.ID)
	cats := map[string]*discordgo.Channel{}
	for _, ch := range g.Channels {
		if ch != nil && ch.Type == discordgo.ChannelTypeGuildCategory {
			cats[ch.ID] = ch
		}
	}
	out := []voiceChannelOut{}
	for _, ch := range g.Channels {
		if !voiceKind(ch) || !a.canSee(ch) {
			continue
		}
		c := voiceChannelOut{ID: ch.ID, Name: ch.Name, CategoryPosition: -1, Position: ch.Position, Stage: ch.Type == discordgo.ChannelTypeGuildStageVoice,
			CanConnect: a.may(ch, discordgo.PermissionVoiceConnect), CanSpeak: a.may(ch, discordgo.PermissionVoiceSpeak), Limit: ch.UserLimit, Bitrate: ch.Bitrate, People: []voicerOut{}}
		if cat := cats[ch.ParentID]; cat != nil {
			c.Category, c.CategoryID, c.CategoryPosition = cat.Name, cat.ID, cat.Position
		}
		for _, vs := range states {
			if vs != nil && vs.ChannelID == ch.ID {
				c.People = append(c.People, a.voicer(g, vs))
			}
		}
		slices.SortStableFunc(c.People, func(x, y voicerOut) int {
			return byName(personOut{ID: x.ID, Name: x.Name}, personOut{ID: y.ID, Name: y.Name})
		})
		out = append(out, c)
	}
	slices.SortStableFunc(out, func(x, y voiceChannelOut) int {
		return channelOrder(channelOut{ID: x.ID, CategoryPosition: x.CategoryPosition, Position: x.Position, base: x.ID}, channelOut{ID: y.ID, CategoryPosition: y.CategoryPosition, Position: y.Position, base: y.ID})
	})
	return out, nil
}

// --- the call -------------------------------------------------------------------------------------------------------

// voiceCall is being in one voice channel: the main gateway's half (who the voice server is), the voice gateway, the
// UDP connection and DAVE, and the connections to the app (rtc).
type voiceCall struct {
	a       *account
	guild   string
	channel string
	me      string
	bitrate int

	mu sync.Mutex
	// What the main gateway said for this call: the voice session's id, and the voice server and its token.
	sessionID, endpoint, token string
	gotState, gotServer        chan struct{}
	stateOnce, serverOnce      sync.Once
	mute, deaf                 bool

	ctx    context.Context
	cancel context.CancelFunc
	ended  atomic.Bool

	// The voice gateway.
	ws     *websocket.Conn
	wsLock sync.Mutex
	seq    atomic.Int64
	nonce  atomic.Int64

	// What Ready and Session Description said, and the UDP connection.
	ssrc uint32
	udp  *net.UDPConn
	tr   *transport
	dave godave.Session

	// Each SSRC's user (op 5), those in the call as the voice gateway says (ops 11 and 13), who speaks now.
	users    map[uint32]string
	speaking map[string]bool

	rtc *rtcBridge

	// stateLock serializes main gateway state changes. mu protects the
	// negotiated stream, active send flags and incoming SSRC ownership.
	stateLock            sync.Mutex
	videoNegotiated      bool // stateLock
	videoStream          videoStream
	vp8, videoOn, screen bool
	sinks                map[uint32]*videoSink
	source               videoSource // sendLock

	// Sending: whose connection the microphone is taken from, the numbers this side's packets go under, and
	// whether Discord was told this side is speaking.
	sendLock    sync.Mutex
	micFrom     string
	micAt       time.Time
	sendSeq     uint16
	sendTS      uint32
	tsOff       uint32
	tsSet       bool
	lastAppTS   uint32
	talking     bool
	lastVoiceAt time.Time
}

var (
	callLock sync.Mutex
	call     *voiceCall
)

func currentCall() *voiceCall {
	callLock.Lock()
	defer callLock.Unlock()
	return call
}

func (c *voiceCall) speakingNow(user string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.speaking[user]
}

// errNoCall is a voice op with no call.
var errNoCall = errors.New("not in a Discord voice channel")

// voiceJoin is `voice_join`: into [r.Channel] of server [r.Team], leaving any call before. Answers once the voice
// connection is up and DAVE has begun, with who is in the channel.
func (a *account) voiceJoin(r request) (any, error) {
	g, err := a.server(r.Team)
	if err != nil {
		return nil, err
	}
	ch := a.cli.Channel(r.Channel)
	if ch == nil || ch.GuildID != g.ID || !voiceKind(ch) {
		return nil, errors.New("that is not a voice channel of this server")
	}
	if !a.may(ch, discordgo.PermissionVoiceConnect) {
		return nil, errors.New("you may not join that voice channel")
	}
	if ch.UserLimit > 0 {
		n := 0
		for _, vs := range a.cli.VoiceStates(g.ID) {
			if vs != nil && vs.ChannelID == ch.ID && vs.UserID != a.me {
				n++
			}
		}
		if n >= ch.UserLimit && !a.may(ch, discordgo.PermissionVoiceMoveMembers) {
			return nil, errors.New("that voice channel is full")
		}
	}
	if old := currentCall(); old != nil {
		old.leave(false)
	}
	rtc, err := newRTCBridge(ch.Bitrate)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	c := &voiceCall{a: a, guild: g.ID, channel: ch.ID, me: a.me, bitrate: ch.Bitrate, mute: r.Mute, deaf: r.Deaf,
		gotState: make(chan struct{}), gotServer: make(chan struct{}), ctx: ctx, cancel: cancel,
		users: map[uint32]string{}, sinks: map[uint32]*videoSink{}, speaking: map[string]bool{}, rtc: rtc,
		sendSeq: uint16(rand.Uint32()), sendTS: rand.Uint32()}
	rtc.onMic = c.fromMic
	rtc.onVideo = c.fromVideo
	rtc.onState = func(who, state string) {
		if !c.ended.Load() {
			event("voice_link", map[string]any{"who": who, "state": state})
		}
	}
	callLock.Lock()
	call = c
	callLock.Unlock()
	if err := a.cli.SendVoiceState(g.ID, ch.ID, r.Mute, r.Deaf, false); err != nil {
		c.leave(false)
		return nil, err
	}
	if err := c.connect(); err != nil {
		c.leave(true)
		return nil, err
	}
	people := []voicerOut{}
	for _, vs := range a.cli.VoiceStates(g.ID) {
		if vs != nil && vs.ChannelID == ch.ID && vs.UserID != a.me {
			people = append(people, a.voicer(g, vs))
		}
	}
	return map[string]any{"people": people, "dave": c.daveVersion(), "video": c.videoReady(),
		"can_video": c.videoReady() && c.videoAllowed()}, nil
}

// daveNow is the call's DAVE session as it is now (a new voice session makes a new one).
func (c *voiceCall) daveNow() godave.Session {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.dave
}

func (c *voiceCall) daveVersion() int {
	d := c.daveNow()
	if d == nil {
		return 0
	}
	if d.Ready() {
		return 1
	}
	return 0
}

// onVoiceState is the main gateway's VOICE_STATE_UPDATE: someone came into a voice channel, changed (muted, deafened)
// or went. The app is told the server's channels changed; in the call's own channel, who came, changed or went.
func (a *account) onVoiceState(ev *discordgo.VoiceStateUpdate) {
	if ev == nil || ev.VoiceState == nil || a.leftOut(ev.GuildID) {
		return
	}
	vs := ev.VoiceState
	before := ""
	if ev.BeforeUpdate != nil {
		before = ev.BeforeUpdate.ChannelID
	}
	a.voiceChanged(vs, before)
	event("voice_states", map[string]any{"team": vs.GuildID})
}

// voiceChanged is one person's voice state come, changed or gone ([vs] with no channel), [before] the channel they
// were in: the call is told when it is its own channel.
func (a *account) voiceChanged(vs *discordgo.VoiceState, before string) {
	if c := currentCall(); c != nil && c.guild == vs.GuildID {
		if vs.UserID == a.me {
			c.ownState(vs)
		} else if g := a.cli.Guild(vs.GuildID); g != nil {
			switch {
			case vs.ChannelID == c.channel:
				event("voice_member", map[string]any{"person": a.voicer(g, vs)})
			case before == c.channel:
				c.rtc.close(vs.UserID)
				event("voice_member", map[string]any{"person": voicerOut{ID: vs.UserID}, "gone": true})
			}
		}
	}
}

// ownState is the person's own voice state: the voice session's id the first time; later, put out of the channel or
// moved by someone else.
func (c *voiceCall) ownState(vs *discordgo.VoiceState) {
	c.mu.Lock()
	first := c.sessionID == ""
	if vs.SessionID != "" {
		c.sessionID = vs.SessionID
	}
	c.mu.Unlock()
	if first {
		c.stateOnce.Do(func() { close(c.gotState) })
		return
	}
	switch {
	case vs.ChannelID == "":
		c.endWith("You were disconnected from the voice channel.")
	case vs.ChannelID != c.channel:
		c.endWith("You were moved to another voice channel in Discord.")
	}
}

// onVoiceServer is the main gateway's VOICE_SERVER_UPDATE: where the call's voice server is, and its token. A null
// endpoint is the server being moved: another will follow. One that comes while the call is up moves it there.
func (a *account) onVoiceServer(ev *discordgo.VoiceServerUpdate) {
	c := currentCall()
	if c == nil || ev == nil || ev.GuildID != c.guild || ev.Endpoint == "" {
		return
	}
	c.mu.Lock()
	moving := c.endpoint != "" && c.ws != nil
	c.endpoint, c.token = ev.Endpoint, ev.Token
	c.mu.Unlock()
	c.serverOnce.Do(func() { close(c.gotServer) })
	if moving {
		spawn(func() {
			log.Info().Msg("Discord moved the voice call to another server")
			if err := c.reconnect(false); err != nil {
				c.endWith("Discord's voice server could not be reached.")
			}
		})
	}
}

// connect waits for the main gateway's two answers, then connects the voice gateway and UDP.
func (c *voiceCall) connect() error {
	for _, ch := range []chan struct{}{c.gotState, c.gotServer} {
		select {
		case <-ch:
		case <-c.ctx.Done():
			return errors.New("left the voice channel")
		case <-time.After(voiceWait):
			return errors.New("Discord did not let you into the voice channel (it may be full)")
		}
	}
	return c.reconnect(false)
}

// voiceURL is the voice gateway's address for an endpoint Discord gave (a host and port, no scheme).
func voiceURL(endpoint string) string {
	e := strings.TrimPrefix(strings.TrimPrefix(endpoint, "wss://"), "ws://")
	return fmt.Sprintf("wss://%s/?v=%d", strings.TrimSuffix(e, "/"), voiceGatewayVersion)
}

// reconnect opens the voice gateway (again): with [resume], the same session taken up where it was (op 7); without, a
// new one (Identify, a new UDP connection, DAVE afresh). Returns once the call is up.
func (c *voiceCall) reconnect(resume bool) error {
	c.mu.Lock()
	endpoint := c.endpoint
	old := c.ws
	c.ws = nil
	c.mu.Unlock()
	if old != nil {
		_ = old.Close(websocket.StatusNormalClosure, "")
	}
	dctx, cancel := context.WithTimeout(c.ctx, voiceWait)
	defer cancel()
	ws, err := c.a.cli.DialVoice(dctx, voiceURL(endpoint))
	if err != nil {
		return fmt.Errorf("could not reach Discord's voice server: %w", err)
	}
	ws.SetReadLimit(1 << 20)
	c.mu.Lock()
	c.ws = ws
	c.mu.Unlock()
	if !resume {
		c.seq.Store(-1)
		c.newDave()
	}
	up := make(chan error, 1)
	spawn(func() { c.listen(ws, resume, up) })
	select {
	case err := <-up:
		return err
	case <-time.After(voiceWait):
		return errors.New("Discord's voice server did not answer")
	case <-c.ctx.Done():
		return errors.New("left the voice channel")
	}
}

// newDave makes the call's DAVE session afresh (a new voice session starts its MLS group over).
func (c *voiceCall) newDave() {
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	d := newDaveSession(logger, godave.UserID(c.me), c)
	if id, err := strconv.ParseUint(c.channel, 10, 64); err == nil {
		d.SetChannelID(godave.ChannelID(id))
	}
	c.mu.Lock()
	old := c.dave
	c.dave = d
	c.tr = nil
	c.vp8 = false
	c.mu.Unlock()
	if old != nil {
		_ = old.Close()
	}
}

// newDaveSession makes a DAVE session; the tests may put a stand-in in its place.
var newDaveSession godave.SessionCreateFunc = davesession.CreateFunc(davesession.WithStrictEncrypt())

// listen reads the voice gateway until it closes, acting on each op. [up] is told once the call is up (Session
// Description taken, or Resumed), or what stopped it.
func (c *voiceCall) listen(ws *websocket.Conn, resume bool, up chan<- error) {
	said := false
	tell := func(err error) {
		if !said {
			said = true
			up <- err
		}
	}
	hb := make(chan struct{})
	defer close(hb)
	for {
		mt, data, err := ws.Read(c.ctx)
		if err != nil {
			tell(err)
			c.lost(ws, err)
			return
		}
		if mt == websocket.MessageBinary {
			if len(data) < 3 {
				continue
			}
			c.seq.Store(int64(binary.BigEndian.Uint16(data)))
			c.binaryOp(data[2], data[3:])
			continue
		}
		var m struct {
			Op  int             `json:"op"`
			D   json.RawMessage `json:"d"`
			Seq *int64          `json:"seq"`
		}
		if json.Unmarshal(data, &m) != nil {
			continue
		}
		if m.Seq != nil {
			c.seq.Store(*m.Seq)
		}
		switch m.Op {
		case vopHello:
			var d struct {
				Interval float64 `json:"heartbeat_interval"`
			}
			_ = json.Unmarshal(m.D, &d)
			go c.heartbeat(ws, time.Duration(d.Interval)*time.Millisecond, hb)
			if resume {
				c.mu.Lock()
				d := map[string]any{"server_id": c.guild, "session_id": c.sessionID, "token": c.token, "seq_ack": c.seq.Load()}
				c.mu.Unlock()
				err = c.sendJSON(vopResume, d)
			} else {
				c.mu.Lock()
				d := map[string]any{"server_id": c.guild, "user_id": c.me, "channel_id": c.channel, "video": true, "streams": []map[string]any{{"type": "video", "rid": "100", "quality": 100}}, "session_id": c.sessionID, "token": c.token, "max_dave_protocol_version": c.dave.MaxSupportedProtocolVersion()}
				c.mu.Unlock()
				err = c.sendJSON(vopIdentify, d)
			}
			if err != nil {
				tell(err)
			}
		case vopReady:
			var d struct {
				SSRC    uint32        `json:"ssrc"`
				IP      string        `json:"ip"`
				Port    int           `json:"port"`
				Modes   []string      `json:"modes"`
				Streams []videoStream `json:"streams"`
			}
			if err := json.Unmarshal(m.D, &d); err != nil {
				tell(err)
				continue
			}
			if err := c.ready(d.SSRC, d.IP, d.Port, d.Modes, d.Streams); err != nil {
				tell(err)
				_ = ws.Close(websocket.StatusNormalClosure, "")
				return
			}
		case vopSessionDesc:
			var d struct {
				Mode  string `json:"mode"`
				Key   []int  `json:"secret_key"`
				Dave  int    `json:"dave_protocol_version"`
				Video string `json:"video_codec"`
			}
			if err := json.Unmarshal(m.D, &d); err != nil {
				tell(err)
				continue
			}
			key := make([]byte, len(d.Key))
			for i, b := range d.Key {
				key[i] = byte(b)
			}
			tr, err := newTransport(d.Mode, key)
			if err != nil {
				tell(err)
				continue
			}
			c.mu.Lock()
			c.tr = tr
			c.mu.Unlock()
			c.daveNow().AssignSsrcToCodec(c.ssrc, godave.CodecOpus)
			c.daveNow().OnSelectProtocolAck(uint16(d.Dave))
			if err := c.startVideo(d.Video); err != nil {
				tell(err)
				return
			}
			log.Info().Str("mode", d.Mode).Int("dave", d.Dave).Msg("in the Discord voice channel")
			tell(nil)
		case vopSessionUpdate:
			var d struct {
				Video string `json:"video_codec"`
			}
			if json.Unmarshal(m.D, &d) == nil && d.Video != "" {
				if err := c.startVideo(d.Video); err != nil {
					log.Warn().Err(err).Msg("voice codec update")
				}
			}
		case vopResumed:
			tell(nil)
		case vopHeartbeatAck:
		case vopVideo:
			c.remoteVideo(m.D)
		case vopSpeaking:
			var d struct {
				User     string `json:"user_id"`
				SSRC     uint32 `json:"ssrc"`
				Speaking int    `json:"speaking"`
			}
			if json.Unmarshal(m.D, &d) == nil && d.User != "" {
				c.mu.Lock()
				c.users[d.SSRC] = d.User
				c.speaking[d.User] = d.Speaking != 0
				c.mu.Unlock()
				event("voice_speaking", map[string]any{"who": d.User, "speaking": d.Speaking != 0})
			}
		case vopClientsConnect:
			var d struct {
				Users []string `json:"user_ids"`
			}
			if json.Unmarshal(m.D, &d) == nil {
				for _, u := range d.Users {
					c.daveNow().AddUser(godave.UserID(u))
				}
			}
		case vopClientDisconnect:
			var d struct {
				User string `json:"user_id"`
			}
			if json.Unmarshal(m.D, &d) == nil && d.User != "" {
				c.daveNow().RemoveUser(godave.UserID(d.User))
				c.mu.Lock()
				delete(c.speaking, d.User)
				c.clearVideoLocked(d.User)
				for s, u := range c.users {
					if u == d.User {
						delete(c.users, s)
					}
				}
				c.mu.Unlock()
			}
		case vopDavePrepare:
			var d struct {
				Version    uint16 `json:"protocol_version"`
				Transition uint16 `json:"transition_id"`
			}
			if json.Unmarshal(m.D, &d) == nil {
				c.daveNow().OnDavePrepareTransition(d.Transition, d.Version)
			}
		case vopDaveExecute:
			var d struct {
				Transition uint16 `json:"transition_id"`
			}
			if json.Unmarshal(m.D, &d) == nil {
				c.daveNow().OnDaveExecuteTransition(d.Transition)
			}
		case vopDavePrepareEpoch:
			var d struct {
				Version uint16 `json:"protocol_version"`
				Epoch   int    `json:"epoch"`
			}
			if json.Unmarshal(m.D, &d) == nil {
				c.daveNow().OnDavePrepareEpoch(d.Epoch, d.Version)
			}
		}
	}
}

// binaryOp is one of DAVE's binary ops from the voice gateway (its sequence number already taken).
func (c *voiceCall) binaryOp(op byte, p []byte) {
	switch op {
	case vopDaveExtSender:
		c.daveNow().OnDaveMLSExternalSenderPackage(p)
	case vopDaveProposals:
		c.daveNow().OnDaveMLSProposals(p)
	case vopDaveAnnounce:
		if len(p) >= 2 {
			c.daveNow().OnDaveMLSPrepareCommitTransition(binary.BigEndian.Uint16(p), p[2:])
		}
	case vopDaveWelcome:
		if len(p) >= 2 {
			c.daveNow().OnDaveMLSWelcome(binary.BigEndian.Uint16(p), p[2:])
		}
	}
}

// The calls DAVE makes to send to the voice gateway (godave.Callbacks).

func (c *voiceCall) SendMLSKeyPackage(kp []byte) error { return c.sendBinary(vopDaveKeyPackage, kp) }
func (c *voiceCall) SendMLSCommitWelcome(cw []byte) error {
	return c.sendBinary(vopDaveCommitWelcome, cw)
}
func (c *voiceCall) SendReadyForTransition(id uint16) error {
	return c.sendJSON(vopDaveReady, map[string]any{"transition_id": id})
}
func (c *voiceCall) SendInvalidCommitWelcome(id uint16) error {
	return c.sendJSON(vopDaveInvalid, map[string]any{"transition_id": id})
}

func (c *voiceCall) conn() *websocket.Conn {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.ws
}

func (c *voiceCall) sendJSON(op int, d any) error {
	ws := c.conn()
	if ws == nil {
		return errNoCall
	}
	b, err := json.Marshal(map[string]any{"op": op, "d": d})
	if err != nil {
		return err
	}
	c.wsLock.Lock()
	defer c.wsLock.Unlock()
	ctx, cancel := context.WithTimeout(c.ctx, 5*time.Second)
	defer cancel()
	return ws.Write(ctx, websocket.MessageText, b)
}

func (c *voiceCall) sendBinary(op byte, p []byte) error {
	ws := c.conn()
	if ws == nil {
		return errNoCall
	}
	c.wsLock.Lock()
	defer c.wsLock.Unlock()
	ctx, cancel := context.WithTimeout(c.ctx, 5*time.Second)
	defer cancel()
	return ws.Write(ctx, websocket.MessageBinary, append([]byte{op}, p...))
}

// heartbeat says op 3 every [every] (with the last sequence number heard) until [stop] closes.
func (c *voiceCall) heartbeat(ws *websocket.Conn, every time.Duration, stop <-chan struct{}) {
	if every <= 0 {
		every = 13750 * time.Millisecond
	}
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		n := time.Now().UnixMilli()
		c.nonce.Store(n)
		if c.conn() != ws {
			return
		}
		_ = c.sendJSON(vopHeartbeat, map[string]any{"t": n, "seq_ack": c.seq.Load()})
		select {
		case <-stop:
			return
		case <-c.ctx.Done():
			return
		case <-t.C:
		}
	}
}

// ready is Ready: this side's SSRC and where the media server is. UDP connected there, this side's address found by
// IP discovery and said back with the mode chosen (Select Protocol).
func (c *voiceCall) ready(ssrc uint32, ip string, port int, modes []string, streams []videoStream) error {
	mode, err := pickMode(modes)
	if err != nil {
		return err
	}
	raddr, err := net.ResolveUDPAddr("udp", net.JoinHostPort(ip, strconv.Itoa(port)))
	if err != nil {
		return err
	}
	conn, err := net.DialUDP("udp", nil, raddr)
	if err != nil {
		return err
	}
	addr, myPort, err := discover(conn, ssrc)
	if err != nil {
		_ = conn.Close()
		return err
	}
	c.mu.Lock()
	if c.udp != nil {
		_ = c.udp.Close()
	}
	c.ssrc, c.udp, c.tr = ssrc, conn, nil
	c.videoStream, c.vp8 = videoStream{}, false
	c.users = map[uint32]string{}
	c.sinks = map[uint32]*videoSink{}
	for _, stream := range streams {
		if stream.SSRC != 0 && (stream.RID == "100" || stream.RID == "") {
			stream.RID, stream.Quality = "100", 100
			c.videoStream = stream
			break
		}
	}
	c.mu.Unlock()
	spawn(func() { c.readUDP(conn) })
	spawn(func() { c.keepAlive(conn) })
	return c.sendJSON(vopSelectProtocol, map[string]any{
		"protocol": "udp",
		"data":     map[string]any{"address": addr, "port": myPort, "mode": mode},
		"codecs": []map[string]any{{"name": "opus", "type": "audio", "priority": 1000, "payload_type": rtpType},
			{"name": "VP8", "type": "video", "priority": 1000, "payload_type": vp8PT, "rtx_payload_type": vp8PT + 1, "encode": true, "decode": true}},
		// As Discord's clients name each connection.
		"rtc_connection_id": uuid.NewString(),
	})
}

// keepAlive sends what keeps the UDP way open through routers while nobody speaks: an 8-byte counter every five
// seconds, as discord.js does. Between, it looks every tenth of a second whether this side has stopped speaking.
func (c *voiceCall) keepAlive(conn *net.UDPConn) {
	t := time.NewTicker(100 * time.Millisecond)
	defer t.Stop()
	var n uint32
	b := make([]byte, 8)
	for tick := 1; ; tick++ {
		select {
		case <-c.ctx.Done():
			return
		case <-t.C:
		}
		c.speakingTimeout()
		if tick%50 != 0 {
			continue
		}
		n++
		binary.LittleEndian.PutUint32(b, n)
		if _, err := conn.Write(b); err != nil {
			return
		}
	}
}

// readUDP takes each packet Discord relays: opened (the transport, then DAVE) and played to the app on its sender's
// connection.
func (c *voiceCall) readUDP(conn *net.UDPConn) {
	buf := make([]byte, 2048)
	for {
		n, err := conn.Read(buf)
		if err != nil {
			return
		}
		c.mu.Lock()
		tr := c.tr
		c.mu.Unlock()
		if tr == nil {
			continue
		}
		p, ok := tr.open(buf[:n])
		if !ok {
			continue
		}
		c.mu.Lock()
		if c.udp != conn || c.tr != tr {
			c.mu.Unlock()
			continue
		}
		if p.pt == vp8PT {
			c.mu.Unlock()
			c.receiveVideo(p)
			continue
		}
		user := c.users[p.ssrc]
		deaf := c.deaf
		c.mu.Unlock()
		if user == "" || user == c.me || deaf {
			continue
		}
		opus := p.payload
		if !isSilence(opus) {
			out := make([]byte, c.daveNow().MaxDecryptedFrameSize(godave.UserID(user), len(opus)))
			k, err := c.daveNow().Decrypt(godave.UserID(user), opus, out)
			if err != nil {
				continue // not yet keyed for this sender, or a frame from before a transition
			}
			opus = out[:k]
		}
		c.rtc.play(user, p.sequence, p.timestamp, opus)
	}
}

func isSilence(opus []byte) bool {
	return len(opus) == len(silence) && opus[0] == silence[0] && opus[1] == silence[1] && opus[2] == silence[2]
}

// fromMic is a packet of the person's microphone, from the app on [from]'s connection. The app sends it on every
// connection; the first that brings it is taken, and another only once that one has been quiet a second (it closed,
// or its person left). A packet of a few bytes is the encoder's own silence (DTX): nothing to send, and after a
// little of it Discord is told this side stopped speaking, as its clients say.
func (c *voiceCall) fromMic(from string, pkt *rtp.Packet) {
	now := time.Now()
	c.sendLock.Lock()
	defer c.sendLock.Unlock()
	if c.micFrom != from {
		if c.micFrom != "" && now.Sub(c.micAt) < time.Second {
			return
		}
		c.micFrom = from
		c.tsSet = false
	}
	c.micAt = now
	c.mu.Lock()
	mute, tr, conn := c.mute || c.deaf, c.tr, c.udp
	c.mu.Unlock()
	if mute || tr == nil || conn == nil || len(pkt.Payload) <= 3 {
		return
	}
	if !c.daveNow().Ready() {
		// Not yet in the group: nothing is sent unsealed.
		return
	}
	if !c.talking {
		if err := c.sendJSON(vopSpeaking, map[string]any{"speaking": 1, "delay": 0, "ssrc": c.ssrc}); err != nil {
			return
		}
		c.talking = true
	}
	c.lastVoiceAt = now
	// The app's own timestamps (48 kHz, as Discord's), moved to this side's numbers.
	if !c.tsSet {
		c.tsOff = c.sendTS + 960 - pkt.Timestamp
		c.tsSet = true
	}
	ts := pkt.Timestamp + c.tsOff
	if int32(ts-c.sendTS) <= 0 {
		ts = c.sendTS + 960
		c.tsOff = ts - pkt.Timestamp
	}
	c.sendTS = ts
	sealed := make([]byte, c.daveNow().MaxEncryptedFrameSize(len(pkt.Payload)))
	n, err := c.daveNow().Encrypt(c.ssrc, pkt.Payload, sealed)
	if err != nil {
		return
	}
	c.sendSeq++
	_, _ = conn.Write(tr.seal(rtpHeader(c.sendSeq, c.sendTS, c.ssrc), sealed[:n]))
}

// speakingTimeout ends this side's speaking once its microphone has said nothing for a while: five frames of silence,
// then op 5 with nothing, as Discord's clients do. Looked at every tenth of a second (keepAlive).
func (c *voiceCall) speakingTimeout() {
	c.sendLock.Lock()
	defer c.sendLock.Unlock()
	if !c.talking || time.Since(c.lastVoiceAt) < 200*time.Millisecond {
		return
	}
	c.talking = false
	c.mu.Lock()
	tr, conn := c.tr, c.udp
	c.mu.Unlock()
	if tr != nil && conn != nil {
		for i := 0; i < 5; i++ {
			c.sendSeq++
			c.sendTS += 960
			_, _ = conn.Write(tr.seal(rtpHeader(c.sendSeq, c.sendTS, c.ssrc), silence))
		}
	}
	_ = c.sendJSON(vopSpeaking, map[string]any{"speaking": 0, "delay": 0, "ssrc": c.ssrc})
}

// lost is the voice gateway closed under the call. Discord's codes say whether to take the session up again (4015,
// the server restarted, or the network), start a new one (4006, the session no longer valid) or end (4014 put out,
// 4022 the call ended, 4017 DAVE needed and not done).
func (c *voiceCall) lost(ws *websocket.Conn, err error) {
	if c.ended.Load() || c.conn() != ws {
		return
	}
	code := websocket.CloseStatus(err)
	log.Warn().Int("code", int(code)).Msg("Discord's voice connection closed")
	switch code {
	case 4014:
		c.endWith("You were disconnected from the voice channel.")
		return
	case 4022:
		c.endWith("The call ended.")
		return
	case 4017:
		c.endWith("Discord asked for end-to-end encryption this helper could not set up.")
		return
	case 4004, 4011, 4016, 4020:
		c.endWith(fmt.Sprintf("Discord's voice server refused the connection (%d).", code))
		return
	}
	spawn(func() {
		for try := 0; try < 3 && !c.ended.Load(); try++ {
			time.Sleep(time.Duration(try) * 2 * time.Second)
			if c.reconnect(code != 4006) == nil {
				return
			}
		}
		c.endWith("The voice connection to Discord was lost.")
	})
}

// endWith ends the call from Discord's side (or its connection's), and tells the app why.
func (c *voiceCall) endWith(why string) {
	if c.ended.Load() {
		return
	}
	c.leave(true)
	event("voice_ended", map[string]any{"team": c.guild, "channel": c.channel, "error": why})
}

// leave ends the call: Discord told (op 4 with no channel) where [tell], the connections closed.
func (c *voiceCall) leave(tell bool) {
	if c.ended.Swap(true) {
		return
	}
	callLock.Lock()
	if call == c {
		call = nil
	}
	callLock.Unlock()
	if tell {
		c.stateLock.Lock()
		_ = c.a.cli.SendVoiceState(c.guild, "", false, false, false)
		c.stateLock.Unlock()
	}
	c.cancel()
	c.mu.Lock()
	ws, udp := c.ws, c.udp
	c.ws, c.udp = nil, nil
	c.mu.Unlock()
	if ws != nil {
		_ = ws.Close(websocket.StatusNormalClosure, "")
	}
	if udp != nil {
		_ = udp.Close()
	}
	if d := c.daveNow(); d != nil {
		_ = d.Close()
	}
	c.rtc.closeAll()
}

// setMute is `voice_mute`: muted or deafened as Discord's own buttons say it (op 4 again, the same channel).
func (c *voiceCall) setMute(mute, deaf bool) error {
	c.stateLock.Lock()
	defer c.stateLock.Unlock()
	if c.ended.Load() {
		return errNoCall
	}
	c.mu.Lock()
	c.mute, c.deaf = mute, deaf
	video := c.videoOn
	c.mu.Unlock()
	if mute || deaf {
		c.sendLock.Lock()
		c.lastVoiceAt = time.Time{}
		c.sendLock.Unlock()
		c.speakingTimeout()
	}
	return c.a.cli.SendVoiceState(c.guild, c.channel, mute, deaf, video)
}

// --- the ops --------------------------------------------------------------------------------------------------------

// voiceOp answers the voice ops other than voice_channels and voice_join.
func (a *account) voiceOp(r request) (any, error) {
	c := currentCall()
	if c == nil || c.a != a {
		if r.Op == "voice_leave" {
			return nil, nil
		}
		return nil, errNoCall
	}
	switch r.Op {
	case "voice_leave":
		c.leave(true)
		return nil, nil
	case "voice_video":
		if r.Channel != "" && r.Channel != c.channel {
			return nil, errNoCall
		}
		return nil, c.setVideo(r.Video || r.Screen, r.Screen)
	case "voice_mute":
		return nil, c.setMute(r.Mute, r.Deaf)
	case "voice_offer":
		sdp, err := c.rtc.answer(r.Who.id, r.SDP)
		if err != nil {
			return nil, err
		}
		return map[string]any{"sdp": sdp}, nil
	case "voice_connect":
		sdp, err := c.rtc.offer(r.Who.id)
		if err != nil {
			return nil, err
		}
		return map[string]any{"sdp": sdp}, nil
	case "voice_answer":
		return nil, c.rtc.took(r.Who.id, r.SDP)
	case "voice_ice":
		var cand webrtc.ICECandidateInit
		if len(r.Candidate) == 0 || json.Unmarshal(r.Candidate, &cand) != nil {
			return nil, errors.New("not a way to connect")
		}
		return nil, c.rtc.candidate(r.Who.id, cand)
	}
	return nil, fmt.Errorf("the Discord helper does not know %q", r.Op)
}

// dialVoice opens a voice gateway as the website does: Chrome's handshake and the website's headers.
func dialVoice(ctx context.Context, hc *http.Client, url string) (*websocket.Conn, error) {
	h := http.Header{}
	for k, v := range discordgo.DroidWSHeaders {
		h.Set(k, v)
	}
	ws, _, err := websocket.Dial(ctx, url, &websocket.DialOptions{HTTPClient: hc, HTTPHeader: h, CompressionMode: websocket.CompressionDisabled})
	return ws, err
}
