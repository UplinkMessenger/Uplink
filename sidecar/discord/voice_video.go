package main

import (
	"encoding/json"
	"errors"
	"strconv"
	"strings"
	"time"

	"github.com/bwmarrin/discordgo"
	"github.com/disgoorg/godave"
	"github.com/pion/rtp"
	"github.com/pion/rtp/codecs"
	davesession "github.com/thomas-vilte/dave-go/session"
)

// Discord assigns the SSRCs in Ready. Payload numbers are local to Select
// Protocol and independent of what the app negotiated over loopback.
const (
	vp8PT         = 105
	vopVideo      = 12
	vopSinkWants  = 15
	maxVideoFrame = 4 << 20
)

type videoStream struct {
	SSRC    uint32 `json:"ssrc"`
	RTX     uint32 `json:"rtx_ssrc"`
	RID     string `json:"rid"`
	Quality int    `json:"quality"`
	Active  bool   `json:"active"`
	Type    string `json:"type"`
}

// DAVE operates on complete compressed frames, excluding the VP8 payload
// descriptors. Never join partial frames across a loss, timestamp or sender.
type vp8Frame struct {
	ts   uint32
	next uint16
	data []byte
}

func (f *vp8Frame) push(seq uint16, ts uint32, last bool, payload []byte) []byte {
	var packet codecs.VP8Packet
	part, err := packet.Unmarshal(payload)
	if err != nil || len(part) == 0 {
		f.data = nil
		return nil
	}
	if packet.S == 1 && packet.PID == 0 {
		f.ts, f.data = ts, nil
	} else if len(f.data) == 0 || f.ts != ts || f.next != seq {
		f.data = nil
		return nil
	}
	if len(part)+len(f.data) > maxVideoFrame {
		f.data = nil
		return nil
	}
	f.data = append(f.data, part...)
	f.next = seq + 1
	if !last {
		return nil
	}
	frame := f.data
	f.data = nil
	return frame
}

// One sequence and picture ID per output track even if the input track
// changes (another simulcast layer, participant connection, or capture).
type videoPackets struct {
	pay           codecs.VP8Payloader
	seq           uint16
	lastTS, outTS uint32
}

func (p *videoPackets) write(ts uint32, frame []byte, send func(uint16, uint32, bool, []byte)) {
	delta := ts - p.lastTS
	if delta == 0 || delta > 90000 {
		delta = 3000
	}
	p.lastTS, p.outTS = ts, p.outTS+delta
	p.pay.EnablePictureID = true
	parts := p.pay.Payload(1150, frame)
	for i, part := range parts {
		p.seq++
		send(p.seq, p.outTS, i == len(parts)-1, part)
	}
}

type videoSource struct {
	from               string
	at, lastKeyRequest time.Time
	frame              vp8Frame
	packets            videoPackets
}

type videoSink struct {
	user  string
	frame vp8Frame
}

func (c *voiceCall) videoReady() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.videoStream.SSRC != 0 && c.vp8
}

func (c *voiceCall) videoAllowed() bool {
	ch := c.a.cli.Channel(c.channel)
	return ch != nil && ch.Type == discordgo.ChannelTypeGuildVoice && c.a.may(ch, discordgo.PermissionVoiceStreamVideo)
}

// Called after negotiation and when the local video source changes. Hold the
// send lock through the announcement so no RTP can precede it or follow stop.
func (c *voiceCall) setVideo(on, screen bool) error {
	c.stateLock.Lock()
	defer c.stateLock.Unlock()
	if c.ended.Load() {
		return errNoCall
	}
	if on {
		if !c.videoAllowed() {
			return errors.New("video is not allowed in this channel")
		}
		if !c.videoReady() {
			return errors.New("Discord has not negotiated VP8 video")
		}
	}
	c.mu.Lock()
	mute, deaf := c.mute, c.deaf
	c.mu.Unlock()
	if err := c.a.cli.SendVoiceState(c.guild, c.channel, mute, deaf, on); err != nil && on {
		return err
	}
	if err := c.announceVideo(on, screen); err != nil {
		_ = c.a.cli.SendVoiceState(c.guild, c.channel, mute, deaf, false)
		return err
	}
	return nil
}

func (c *voiceCall) announceVideo(on, screen bool) error {
	c.sendLock.Lock()
	defer c.sendLock.Unlock()
	c.mu.Lock()
	ssrc, stream := c.ssrc, c.videoStream
	c.videoOn, c.screen = false, false
	c.source = videoSource{packets: c.source.packets}
	c.mu.Unlock()
	msg := map[string]any{"audio_ssrc": ssrc, "video_ssrc": 0, "rtx_ssrc": 0, "streams": []videoStream{}}
	if on {
		if stream.SSRC == 0 || !c.videoReady() {
			return errors.New("video is unavailable")
		}
		msg["video_ssrc"], msg["rtx_ssrc"] = stream.SSRC, stream.RTX
		msg["streams"] = []map[string]any{{
			"type": "video", "rid": stream.RID, "quality": stream.Quality, "active": true,
			"ssrc": stream.SSRC, "rtx_ssrc": stream.RTX, "max_framerate": 30, "max_bitrate": 12000000,
			"max_resolution": map[string]any{"type": "source", "width": 0, "height": 0},
		}}
	}
	if err := c.sendJSON(vopVideo, msg); err != nil {
		return err
	}
	c.mu.Lock()
	c.videoOn, c.screen = on, on && screen
	c.mu.Unlock()
	return nil
}

func (c *voiceCall) startVideo(codec string) error {
	c.stateLock.Lock()
	defer c.stateLock.Unlock()
	if c.ended.Load() {
		return errNoCall
	}
	c.mu.Lock()
	c.vp8 = strings.EqualFold(codec, "VP8")
	stream, on, screen, mute, deaf := c.videoStream, c.videoOn, c.screen, c.mute, c.deaf
	c.mu.Unlock()
	ready := c.videoReady()
	allowed := ready && c.videoAllowed()
	if ready {
		c.daveNow().AssignSsrcToCodec(stream.SSRC, davesession.CodecVP8)
	}
	if ready || on {
		if err := c.announceVideo(on && allowed, screen); err != nil {
			return err
		}
	}
	if on && !allowed {
		_ = c.a.cli.SendVoiceState(c.guild, c.channel, mute, deaf, false)
	}
	if c.videoNegotiated {
		event("voice_video_state", map[string]any{"channel": c.channel, "video": ready, "can_video": allowed})
	}
	c.videoNegotiated = true
	if ready {
		return c.sendJSON(vopSinkWants, map[string]int{"any": 100})
	}
	return nil
}

// A Discord media SSRC belongs to the person in op 12, independently
// of who is speaking. Subscribe to one active layer per camera.
func (c *voiceCall) remoteVideo(raw json.RawMessage) {
	var d struct {
		User    string        `json:"user_id"`
		Audio   uint32        `json:"audio_ssrc"`
		Video   uint32        `json:"video_ssrc"`
		Streams []videoStream `json:"streams"`
	}
	if json.Unmarshal(raw, &d) != nil || d.User == "" || d.User == c.me {
		return
	}
	best := videoStream{SSRC: d.Video}
	if len(d.Streams) > 0 {
		best = videoStream{}
		for _, s := range d.Streams {
			if s.Active && s.SSRC != 0 && (best.SSRC == 0 || s.Quality > best.Quality) {
				best = s
			}
		}
	}
	c.mu.Lock()
	if d.Audio != 0 {
		c.users[d.Audio] = d.User
	}
	c.clearVideoLocked(d.User)
	if best.SSRC != 0 {
		c.sinks[best.SSRC] = &videoSink{user: d.User}
	}
	wants := map[string]int{"any": 0}
	for s := range c.sinks {
		wants[strconv.FormatUint(uint64(s), 10)] = 100
	}
	ready := c.vp8
	c.mu.Unlock()
	if ready {
		_ = c.sendJSON(vopSinkWants, wants)
	}
}

func (c *voiceCall) clearVideoLocked(user string) {
	for s, sink := range c.sinks {
		if sink.user == user {
			delete(c.sinks, s)
		}
	}
}

func (c *voiceCall) receiveVideo(p rtpPacket) {
	c.mu.Lock()
	sink := c.sinks[p.ssrc]
	if sink == nil || !c.vp8 {
		c.mu.Unlock()
		return
	}
	d := c.dave
	frame := sink.frame.push(p.sequence, p.timestamp, p.marker, p.payload)
	c.mu.Unlock()
	if frame == nil || d == nil {
		return
	}
	peer := c.rtc.peer(sink.user)
	if peer == nil {
		return
	}
	user := godave.UserID(sink.user)
	out := make([]byte, d.MaxDecryptedFrameSize(user, len(frame)))
	n, err := d.Decrypt(user, frame, out)
	if err != nil || n == 0 {
		return
	}
	peer.videoOut.write(p.timestamp, out[:n], func(seq uint16, ts uint32, last bool, part []byte) {
		_ = peer.video.WriteRTP(&rtp.Packet{Header: rtp.Header{Version: 2, SequenceNumber: seq, Timestamp: ts, Marker: last}, Payload: part})
	})
}

// fromVideo elects a single local WebRTC source, just like fromMic. Ask
// for a key frame on handoff and periodically so late viewers can start.
func (c *voiceCall) fromVideo(from string, p *rtp.Packet) bool {
	c.sendLock.Lock()
	defer c.sendLock.Unlock()
	c.mu.Lock()
	stream, d, tr, conn := c.videoStream, c.dave, c.tr, c.udp
	on, screen := c.videoOn && c.vp8, c.screen
	c.mu.Unlock()
	if !on || c.ended.Load() || tr == nil || conn == nil || d == nil || !d.Ready() {
		return false
	}
	now := time.Now()
	s := &c.source
	if s.from != from {
		if s.from != "" && now.Sub(s.at) < time.Second {
			return false
		}
		s.from, s.frame, s.lastKeyRequest = from, vp8Frame{}, time.Time{}
	}
	s.at = now
	request := now.Sub(s.lastKeyRequest) > 3*time.Second
	if request {
		s.lastKeyRequest = now
	}
	frame := s.frame.push(p.SequenceNumber, p.Timestamp, p.Marker, p.Payload)
	if frame == nil {
		return request
	}
	sealed := make([]byte, d.MaxEncryptedFrameSize(len(frame)))
	n, err := d.Encrypt(stream.SSRC, frame, sealed)
	if err != nil || n == 0 {
		return request
	}
	s.packets.write(p.Timestamp, sealed[:n], func(seq uint16, ts uint32, last bool, part []byte) {
		header := rtpHeader(seq, ts, stream.SSRC)
		header[0] |= 0x10
		header[1] = vp8PT
		if last {
			header[1] |= 0x80
		}
		// RFC 8285: playout delay (6), RID (11), content type (7).
		// Only the extension preamble stays outside transport encryption.
		ext := []byte{0x62, 0, 0, 50, 0xb2, '1', '0', '0', 0x70, 0, 0, 0}
		if screen {
			ext[9] = 1
		}
		header = append(header, 0xbe, 0xde, 0, 3)
		_, _ = conn.Write(tr.seal(header, append(ext, part...)))
	})
	return request
}
