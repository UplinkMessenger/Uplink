package main

// The voice call's other half: Uplink's own call screen, which speaks WebRTC. The helper is a WebRTC peer for each
// person in the Discord channel, on this computer alone: each person's Opus from Discord goes to the app on
// that person's connection as it came (no decoding, no encoding again), and the app's microphone comes back as Opus
// on them, which goes to Discord as it is. So the app's call (lib/voice) treats a Discord channel as a call of its own
// with each person in it as a member, and draws it with the same screen.

import (
	"errors"
	"fmt"
	"net"
	"runtime"
	"sync"
	"time"

	"github.com/pion/ice/v4"
	"github.com/pion/rtcp"
	"github.com/pion/rtp"
	"github.com/pion/webrtc/v4"
)

// opusPT is the payload type Opus is offered under, as Chrome and the app's own WebRTC offer it.
const opusPT = 111

// rtcBridge is every connection to the app for one voice call, by the Discord member each carries.
type rtcBridge struct {
	api *webrtc.API

	mu    sync.Mutex
	peers map[string]*rtcPeer

	// onMic is given each Opus packet of the person's own microphone, with the member whose connection brought it (the
	// app sends its microphone on every connection; voice.go takes one). onState is told how a connection stands.
	onMic   func(from string, p *rtp.Packet)
	onVideo func(from string, p *rtp.Packet) bool
	onState func(who, state string)
}

// rtcPeer is the connection carrying one Discord member's sound to the app.
type rtcPeer struct {
	pc       *webrtc.PeerConnection
	out      *webrtc.TrackLocalStaticRTP
	video    *webrtc.TrackLocalStaticRTP
	videoOut videoPackets
	// The first sequence number and timestamp sent on it, and Discord's they stand for: each person's packets go out
	// numbered from where their connection started, so one who stops and starts again on Discord (a new SSRC, a
	// timestamp from anywhere) plays on.
	started          bool
	seqOff           uint16
	tsOff            uint32
	lastSeq, lastOut uint16
	lastTS, lastTSo  uint32
	lastAt           time.Time
}

// newRTCBridge makes the bridge, with Opus asked for at [bitrate] bits a second (the Discord channel's own): what the
// app's encoder is told to send, so a call carries no more than Discord's own clients would.
func newRTCBridge(bitrate int) (*rtcBridge, error) {
	return newLocalRTCBridge(bitrate, runtime.GOOS == "windows")
}

// The Windows WebRTC client can omit the loopback adapter. Give it a matching
// host address, but only accept ICE from this machine, including peer-reflexive
// candidates discovered during connectivity checks. Never trust the subnet or
// an address supplied in the SDP to decide what belongs to this machine.
func localRTCAddress(addrs []net.Addr) func(net.IP) bool {
	own := make(map[string]bool)
	for _, addr := range addrs {
		if n, ok := addr.(*net.IPNet); ok && n.IP.To4() != nil && n.IP.IsGlobalUnicast() {
			own[n.IP.String()] = true
		}
	}
	return func(ip net.IP) bool {
		return ip.To4() != nil && (ip.IsLoopback() || own[ip.String()])
	}
}

func newLocalRTCBridge(bitrate int, includeAdapters bool) (*rtcBridge, error) {
	m := &webrtc.MediaEngine{}
	if bitrate <= 0 {
		bitrate = 64000
	}
	opus := webrtc.RTPCodecParameters{
		RTPCodecCapability: webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2, SDPFmtpLine: fmt.Sprintf("minptime=10;useinbandfec=1;usedtx=1;maxaveragebitrate=%d", bitrate)},
		PayloadType:        opusPT,
	}
	if err := m.RegisterCodec(opus, webrtc.RTPCodecTypeAudio); err != nil {
		return nil, err
	}
	// One VP8 track carries the camera or the shared screen.
	vp8 := webrtc.RTPCodecParameters{RTPCodecCapability: webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeVP8, ClockRate: 90000, RTCPFeedback: []webrtc.RTCPFeedback{{Type: "nack", Parameter: "pli"}}}, PayloadType: 96}
	if err := m.RegisterCodec(vp8, webrtc.RTPCodecTypeVideo); err != nil {
		return nil, err
	}
	s := webrtc.SettingEngine{}
	s.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	if includeAdapters {
		// If enumeration fails, keep the loopback path.
		addrs, _ := net.InterfaceAddrs()
		local := localRTCAddress(addrs)
		s.SetIPFilter(local)
		s.SetRemoteIPFilter(local)
	} else {
		s.SetIPFilter(net.IP.IsLoopback)
	}
	s.SetIncludeLoopbackCandidate(true)
	s.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled)
	api := webrtc.NewAPI(webrtc.WithMediaEngine(m), webrtc.WithSettingEngine(s))
	return &rtcBridge{api: api, peers: map[string]*rtcPeer{}}, nil
}

// fresh makes [who]'s connection anew (any before it closed), with the track their sound goes out on.
func (b *rtcBridge) fresh(who string) (*rtcPeer, error) {
	b.close(who)
	pc, err := b.api.NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		return nil, err
	}
	out, err := webrtc.NewTrackLocalStaticRTP(webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2}, "discord-"+who, "discord-"+who)
	if err != nil {
		_ = pc.Close()
		return nil, err
	}
	video, err := webrtc.NewTrackLocalStaticRTP(webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeVP8, ClockRate: 90000}, "video-"+who, "discord-"+who)
	if err != nil {
		_ = pc.Close()
		return nil, err
	}
	p := &rtcPeer{pc: pc, out: out, video: video}
	pc.OnTrack(func(t *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
		for {
			pkt, _, err := t.ReadRTP()
			if err != nil {
				return
			}
			if t.Kind() == webrtc.RTPCodecTypeVideo && b.onVideo != nil && b.onVideo(who, pkt) {
				_ = pc.WriteRTCP([]rtcp.Packet{&rtcp.PictureLossIndication{MediaSSRC: uint32(t.SSRC())}})
			}
			if t.Kind() == webrtc.RTPCodecTypeAudio && b.onMic != nil {
				b.onMic(who, pkt)
			}
		}
	})
	pc.OnConnectionStateChange(func(s webrtc.PeerConnectionState) {
		if b.onState != nil {
			b.onState(who, s.String())
		}
	})
	b.mu.Lock()
	b.peers[who] = p
	b.mu.Unlock()
	return p, nil
}

// addOwn puts [who]'s sound on [p] as an answer to the app's offer would carry it: on the offer's own audio line.
func (p *rtcPeer) addOwn() error {
	audio, video := false, false
	for _, t := range p.pc.GetTransceivers() {
		audio = audio || t.Kind() == webrtc.RTPCodecTypeAudio
		video = video || t.Kind() == webrtc.RTPCodecTypeVideo
	}
	if !audio {
		return errors.New("the app's offer had no sound")
	}
	// Taken onto the offer's own audio line (pion reuses the transceiver the offer made), which then sends both ways.
	s, err := p.pc.AddTrack(p.out)
	if err != nil {
		return err
	}
	drain(s)
	if video {
		s, err = p.pc.AddTrack(p.video)
		if err != nil {
			return err
		}
		drain(s)
	}
	return nil
}

// drain reads what comes back about a sender (RTCP), as a sender must have read.
func drain(s *webrtc.RTPSender) {
	go func() {
		buf := make([]byte, 1500)
		for {
			if _, _, err := s.Read(buf); err != nil {
				return
			}
		}
	}()
}

// settle includes all local candidates in the SDP. The helper never trickles
// more candidates after sending this description.
func settle(pc *webrtc.PeerConnection, desc webrtc.SessionDescription) (string, error) {
	done := webrtc.GatheringCompletePromise(pc)
	if err := pc.SetLocalDescription(desc); err != nil {
		return "", err
	}
	select {
	case <-done:
	case <-time.After(5 * time.Second):
	}
	return pc.LocalDescription().SDP, nil
}

// answer takes the app's offer for [who]'s connection, made anew, and gives the answer.
func (b *rtcBridge) answer(who, sdp string) (string, error) {
	p, err := b.fresh(who)
	if err != nil {
		return "", err
	}
	if err := p.pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: sdp}); err != nil {
		b.close(who)
		return "", err
	}
	if err := p.addOwn(); err != nil {
		b.close(who)
		return "", err
	}
	a, err := p.pc.CreateAnswer(nil)
	if err != nil {
		b.close(who)
		return "", err
	}
	return settle(p.pc, a)
}

// offer makes [who]'s connection anew and gives its offer: sound and video both ways. The app's answer comes to [took].
func (b *rtcBridge) offer(who string) (string, error) {
	p, err := b.fresh(who)
	if err != nil {
		return "", err
	}
	t, err := p.pc.AddTransceiverFromTrack(p.out, webrtc.RTPTransceiverInit{Direction: webrtc.RTPTransceiverDirectionSendrecv})
	if err != nil {
		b.close(who)
		return "", err
	}
	drain(t.Sender())
	tv, err := p.pc.AddTransceiverFromTrack(p.video, webrtc.RTPTransceiverInit{Direction: webrtc.RTPTransceiverDirectionSendrecv})
	if err != nil {
		b.close(who)
		return "", err
	}
	drain(tv.Sender())
	o, err := p.pc.CreateOffer(nil)
	if err != nil {
		b.close(who)
		return "", err
	}
	return settle(p.pc, o)
}

// took is the app's answer to [offer].
func (b *rtcBridge) took(who, sdp string) error {
	p := b.peer(who)
	if p == nil {
		return errors.New("no connection for that person")
	}
	return p.pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: sdp})
}

// candidate is a way to connect the app found for [who]'s connection.
func (b *rtcBridge) candidate(who string, c webrtc.ICECandidateInit) error {
	p := b.peer(who)
	if p == nil {
		return nil
	}
	return p.pc.AddICECandidate(c)
}

func (b *rtcBridge) peer(who string) *rtcPeer {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.peers[who]
}

// play sends one Opus packet of [who]'s to the app, numbered on from what their connection has had.
func (b *rtcBridge) play(who string, seq uint16, ts uint32, opus []byte) {
	b.mu.Lock()
	p := b.peers[who]
	if p == nil {
		b.mu.Unlock()
		return
	}
	outSeq, outTS := p.place(seq, ts, time.Now())
	b.mu.Unlock()
	_ = p.out.WriteRTP(&rtp.Packet{Header: rtp.Header{Version: 2, PayloadType: opusPT, SequenceNumber: outSeq, Timestamp: outTS}, Payload: opus})
}

// place is where a packet Discord numbered [seq] at [ts] goes out: in step with Discord's numbers while they run on,
// and placed after the last one sent (by the time gone since) where they jump, as when someone's SSRC changed or they
// came back from a while silent.
func (p *rtcPeer) place(seq uint16, ts uint32, now time.Time) (uint16, uint32) {
	jump := !p.started
	if p.started {
		ds := int16(seq - p.lastSeq)
		dt := int32(ts - p.lastTS)
		// More than a second either way in numbers or in time is not the same stream running on.
		jump = ds > 50 || ds < -50 || dt > 48000 || dt < -48000
	}
	if jump {
		nextSeq := p.lastOut + 1
		nextTS := p.lastTSo + 960
		if p.started {
			if gone := now.Sub(p.lastAt); gone > 20*time.Millisecond {
				nextTS = p.lastTSo + uint32(gone.Milliseconds()*48)
			}
		}
		p.seqOff = nextSeq - seq
		p.tsOff = nextTS - ts
		p.started = true
	}
	outSeq, outTS := seq+p.seqOff, ts+p.tsOff
	if int16(seq-p.lastSeq) > 0 || jump {
		p.lastSeq, p.lastTS, p.lastOut, p.lastTSo, p.lastAt = seq, ts, outSeq, outTS, now
	}
	return outSeq, outTS
}

// close lets go of [who]'s connection.
func (b *rtcBridge) close(who string) {
	b.mu.Lock()
	p := b.peers[who]
	delete(b.peers, who)
	b.mu.Unlock()
	if p != nil {
		_ = p.pc.Close()
	}
}

// closeAll lets go of every connection.
func (b *rtcBridge) closeAll() {
	b.mu.Lock()
	ps := b.peers
	b.peers = map[string]*rtcPeer{}
	b.mu.Unlock()
	for _, p := range ps {
		_ = p.pc.Close()
	}
}
