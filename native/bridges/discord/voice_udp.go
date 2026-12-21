package main

// Discord's voice UDP, as its website's client speaks it once the voice gateway has said where to send (voice.go):
// IP discovery, RTP packets of Opus and VP8, and the transport's own encryption around them. DAVE, the end-to-end layer
// inside it, is handled in voice.go and voice_video.go.

import (
	"crypto/aes"
	"crypto/cipher"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"strings"
	"time"

	"golang.org/x/crypto/chacha20poly1305"
)

// The transport encryption modes Discord takes today, best first, as its clients ask for them. Every mode from before
// these (xsalsa20_poly1305 and its kin) was turned off by Discord in November 2024.
const (
	modeAESGCM   = "aead_aes256_gcm_rtpsize"
	modeXChaCha  = "aead_xchacha20_poly1305_rtpsize"
	rtpHeaderLen = 12
	// rtpType is the payload type Discord's Opus goes as; rtpVersion the first byte of a header with no extension.
	rtpType    = 0x78
	rtpVersion = 0x80
)

// pickMode is the mode to ask for among those Discord's Ready offers: AES-GCM where offered, else XChaCha20.
func pickMode(offered []string) (string, error) {
	for _, want := range []string{modeAESGCM, modeXChaCha} {
		for _, m := range offered {
			if m == want {
				return want, nil
			}
		}
	}
	return "", fmt.Errorf("Discord offered no voice encryption this helper knows (%s)", strings.Join(offered, ", "))
}

// transport seals and opens RTP packets with the session's key, as `rtpsize` modes do: the RTP header (and an
// extension's 4-byte header) is authenticated in the clear, the rest sealed, and a 4-byte counter appended as the
// nonce's first bytes.
type transport struct {
	aead  cipher.AEAD
	xchac bool
	// The next nonce this side sends. Discord takes any that rises.
	nonce uint32
}

func newTransport(mode string, key []byte) (*transport, error) {
	if len(key) != 32 {
		return nil, errors.New("the voice key is not 32 bytes")
	}
	switch mode {
	case modeAESGCM:
		block, err := aes.NewCipher(key)
		if err != nil {
			return nil, err
		}
		g, err := cipher.NewGCM(block)
		if err != nil {
			return nil, err
		}
		return &transport{aead: g}, nil
	case modeXChaCha:
		x, err := chacha20poly1305.NewX(key)
		if err != nil {
			return nil, err
		}
		return &transport{aead: x, xchac: true}, nil
	}
	return nil, fmt.Errorf("unknown voice encryption %q", mode)
}

// fullNonce is the AEAD's nonce from the 4 bytes carried on the wire: those first, zeros after.
func (t *transport) fullNonce(four []byte) []byte {
	n := make([]byte, t.aead.NonceSize())
	copy(n, four)
	return n
}

// seal makes a media packet with [header] (including the extension preamble) in the clear, [payload] sealed, the
// nonce's 4 bytes at the end.
func (t *transport) seal(header, payload []byte) []byte {
	t.nonce++
	var four [4]byte
	binary.BigEndian.PutUint32(four[:], t.nonce)
	out := make([]byte, 0, len(header)+len(payload)+t.aead.Overhead()+4)
	out = append(out, header...)
	out = t.aead.Seal(out, t.fullNonce(four[:]), payload, header)
	return append(out, four[:]...)
}

// rtpPacket is one received packet, opened: who sent it (ssrc), where it stands (sequence, timestamp) and its media payload.
type rtpPacket struct {
	ssrc      uint32
	sequence  uint16
	timestamp uint32
	pt        byte
	marker    bool
	payload   []byte
}

// open reads a packet Discord relayed: an RTP media packet, sealed as [seal] seals. RTCP (payload types 72 to 76
// with the marker, 200 to 204 as a whole byte) and anything too short is not one: ok false.
func (t *transport) open(p []byte) (rtpPacket, bool) {
	if len(p) < rtpHeaderLen+4+t.aead.Overhead() || p[0]>>6 != 2 {
		return rtpPacket{}, false
	}
	if pt := p[1]; pt >= 200 && pt <= 204 {
		return rtpPacket{}, false
	}
	if pt := p[1] & 0x7f; pt != rtpType && pt != vp8PT {
		return rtpPacket{}, false
	}
	csrcs := int(p[0] & 0x0f)
	clear := rtpHeaderLen + 4*csrcs
	ext := p[0]&0x10 != 0
	extWords := 0
	if ext {
		if len(p) < clear+4 {
			return rtpPacket{}, false
		}
		extWords = int(binary.BigEndian.Uint16(p[clear+2:]))
		// Only the extension's own header is in the clear: what it carries is sealed with the frame.
		clear += 4
	}
	if clear > len(p)-4 {
		return rtpPacket{}, false
	}
	body := p[clear : len(p)-4]
	if len(body) < t.aead.Overhead() {
		return rtpPacket{}, false
	}
	plain, err := t.aead.Open(nil, t.fullNonce(p[len(p)-4:]), body, p[:clear])
	if err != nil {
		return rtpPacket{}, false
	}
	if ext {
		if len(plain) < extWords*4 {
			return rtpPacket{}, false
		}
		plain = plain[extWords*4:]
	}
	if p[0]&0x20 != 0 {
		if len(plain) == 0 {
			return rtpPacket{}, false
		}
		pad := int(plain[len(plain)-1])
		if pad == 0 || pad > len(plain) {
			return rtpPacket{}, false
		}
		plain = plain[:len(plain)-pad]
	}
	return rtpPacket{
		pt: p[1] & 0x7f, marker: p[1]&0x80 != 0,
		ssrc:      binary.BigEndian.Uint32(p[8:]),
		sequence:  binary.BigEndian.Uint16(p[2:]),
		timestamp: binary.BigEndian.Uint32(p[4:]),
		payload:   plain,
	}, true
}

// rtpHeader is the 12-byte header this side sends a frame under.
func rtpHeader(sequence uint16, timestamp, ssrc uint32) []byte {
	h := make([]byte, rtpHeaderLen)
	h[0] = rtpVersion
	h[1] = rtpType
	binary.BigEndian.PutUint16(h[2:], sequence)
	binary.BigEndian.PutUint32(h[4:], timestamp)
	binary.BigEndian.PutUint32(h[8:], ssrc)
	return h
}

// discoveryRequest is IP discovery's ask: type 1, length 70, the SSRC, then room for the address and port.
func discoveryRequest(ssrc uint32) []byte {
	b := make([]byte, 74)
	binary.BigEndian.PutUint16(b[0:], 1)
	binary.BigEndian.PutUint16(b[2:], 70)
	binary.BigEndian.PutUint32(b[4:], ssrc)
	return b
}

// discoveryAnswer reads IP discovery's answer (type 2): the address and port Discord sees this side at.
func discoveryAnswer(b []byte) (string, int, error) {
	if len(b) < 74 || binary.BigEndian.Uint16(b[0:]) != 2 {
		return "", 0, errors.New("Discord's voice server gave no address")
	}
	addr := b[8:72]
	if i := strings.IndexByte(string(addr), 0); i >= 0 {
		addr = addr[:i]
	}
	if net.ParseIP(string(addr)) == nil {
		return "", 0, errors.New("Discord's voice server gave an address that is not one")
	}
	return string(addr), int(binary.BigEndian.Uint16(b[72:])), nil
}

// discover asks Discord's voice server where it sees [conn], a few times over a few seconds as UDP may lose one.
func discover(conn *net.UDPConn, ssrc uint32) (string, int, error) {
	buf := make([]byte, 1500)
	for try := 0; try < 5; try++ {
		if _, err := conn.Write(discoveryRequest(ssrc)); err != nil {
			return "", 0, err
		}
		_ = conn.SetReadDeadline(time.Now().Add(time.Second))
		n, err := conn.Read(buf)
		if err != nil {
			var ne net.Error
			if errors.As(err, &ne) && ne.Timeout() {
				continue
			}
			return "", 0, err
		}
		_ = conn.SetReadDeadline(time.Time{})
		return discoveryAnswer(buf[:n])
	}
	return "", 0, errors.New("Discord's voice server did not answer")
}

// silence is Opus's frame of silence: five of them are sent when someone stops talking, so others' decoders don't
// stretch the last sound out.
var silence = []byte{0xf8, 0xff, 0xfe}
