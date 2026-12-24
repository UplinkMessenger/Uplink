// Tests native/bridges/discord/voice_rtc.go, the call between the helper and Uplink on one computer: only this
// computer's own addresses are let in, and sound still arrives where the app offers a network adapter's address and
// never loopback, as on Windows.

package main

import (
	"bytes"
	"net"
	"testing"
	"time"

	"github.com/pion/webrtc/v4"
)

func TestRTCOnlyThisComputer(t *testing.T) {
	ip, subnet, err := net.ParseCIDR("192.168.10.8/24")
	if err != nil {
		t.Fatal(err)
	}
	subnet.IP = ip
	own := localRTCAddress([]net.Addr{subnet})
	for _, addr := range []string{"127.0.0.1", "192.168.10.8"} {
		if !own(net.ParseIP(addr)) {
			t.Errorf("rejected local address %s", addr)
		}
	}
	for _, addr := range []string{"192.168.10.9", "10.0.0.1", "203.0.113.5", "0.0.0.0", "224.0.0.1", "::"} {
		if own(net.ParseIP(addr)) {
			t.Errorf("accepted non-local address %s", addr)
		}
	}
	if localRTCAddress(nil)(ip) || !localRTCAddress(nil)(net.IPv4(127, 0, 0, 1)) {
		t.Fatal("without interface addresses only loopback should work")
	}
}

// Unlike newFakeApp, this peer neither offers nor accepts loopback. It sends
// the initial SDP before gathering candidates, as flutter_webrtc does.
func TestVoiceWindowsHostOnly(t *testing.T) {
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		t.Fatal(err)
	}
	own := localRTCAddress(addrs)
	var host net.IP
	for _, addr := range addrs {
		if n, ok := addr.(*net.IPNet); ok && !n.IP.IsLoopback() && own(n.IP) {
			host = n.IP
			break
		}
	}
	if host == nil {
		t.Skip("no non-loopback IPv4 adapter")
	}
	b, err := newLocalRTCBridge(64000, true)
	if err != nil {
		t.Fatal(err)
	}
	defer b.closeAll()
	s := webrtc.SettingEngine{}
	s.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	s.SetIPFilter(host.Equal)
	s.SetRemoteIPFilter(host.Equal)
	pc, err := webrtc.NewAPI(webrtc.WithSettingEngine(s)).NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		t.Fatal(err)
	}
	defer pc.Close()
	if _, err = pc.AddTransceiverFromKind(webrtc.RTPCodecTypeAudio); err != nil {
		t.Fatal(err)
	}
	heard := make(chan bool, 1)
	sound := []byte("voice")
	pc.OnTrack(func(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
		packet, _, err := track.ReadRTP()
		heard <- err == nil && bytes.Equal(packet.Payload, sound)
	})
	offer, err := pc.CreateOffer(nil)
	if err != nil {
		t.Fatal(err)
	}
	if err = pc.SetLocalDescription(offer); err != nil {
		t.Fatal(err)
	}
	answer, err := b.answer("member", offer.SDP)
	if err != nil {
		t.Fatal(err)
	}
	if err = pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: answer}); err != nil {
		t.Fatal(err)
	}
	deadline := time.After(5 * time.Second)
	for i := uint16(1); ; i++ {
		b.play("member", i, uint32(i)*960, sound)
		select {
		case ok := <-heard:
			if !ok {
				t.Fatal("wrong audio packet")
			}
			return
		case <-deadline:
			t.Fatalf("audio did not connect over a local adapter (%s)", pc.ConnectionState())
		case <-time.After(20 * time.Millisecond):
		}
	}
}
