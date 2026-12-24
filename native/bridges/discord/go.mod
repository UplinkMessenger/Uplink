// Uplink's Discord helper, a Go module of its own. It signs in as a person through Beeper's fork of discordgo, and
// encrypts calls with a patched copy of dave-go (native/bridges/discord/third_party/dave-go/PATCHES.md).

module ghostmessaging/discordsidecar

go 1.26.0

toolchain go1.26.12

replace github.com/bwmarrin/discordgo => github.com/beeper/discordgo v0.0.0-20261223003057-254c365ffed5

replace github.com/imroc/req/v3 => github.com/beeper/req/v3 v3.0.0-20260808092221-1540c0bf3d1a

require (
	github.com/bwmarrin/discordgo v0.27.0
	github.com/coder/websocket v1.8.14
	github.com/disgoorg/godave v0.3.0
	github.com/google/uuid v1.6.0
	github.com/imroc/req/v3 v3.60.0
	github.com/pion/ice/v4 v4.4.10
	github.com/pion/rtcp v1.2.21
	github.com/pion/rtp v1.10.6
	github.com/pion/webrtc/v4 v4.2.30
	github.com/refraction-networking/utls v1.8.2
	github.com/rs/zerolog v1.35.1
	github.com/thomas-vilte/dave-go v0.6.0
	github.com/thomas-vilte/mls-go v1.8.0
	go.mau.fi/util v0.11.1
	golang.org/x/crypto v0.61.0
)

require (
	github.com/andybalholm/brotli v1.2.7 // indirect
	github.com/google/go-querystring v1.2.0 // indirect
	github.com/icholy/digest v1.2.0 // indirect
	github.com/klauspost/compress v1.20.2 // indirect
	github.com/mattn/go-colorable v0.1.14 // indirect
	github.com/mattn/go-isatty v0.0.20 // indirect
	github.com/pion/datachannel v1.6.4 // indirect
	github.com/pion/dtls/v3 v3.1.16 // indirect
	github.com/pion/interceptor v0.1.53 // indirect
	github.com/pion/logging v0.2.4 // indirect
	github.com/pion/mdns/v2 v2.2.2 // indirect
	github.com/pion/randutil v0.1.0 // indirect
	github.com/pion/sctp v1.12.3 // indirect
	github.com/pion/sdp/v3 v3.0.20 // indirect
	github.com/pion/srtp/v3 v3.1.3 // indirect
	github.com/pion/stun/v4 v4.0.1 // indirect
	github.com/pion/transport/v5 v5.1.7 // indirect
	github.com/pion/turn/v5 v5.1.4 // indirect
	github.com/quic-go/qpack v0.6.0 // indirect
	github.com/quic-go/quic-go v0.61.0 // indirect
	github.com/wlynxg/anet v0.0.5 // indirect
	golang.org/x/net v0.64.0 // indirect
	golang.org/x/sys v0.51.0 // indirect
	golang.org/x/text v0.45.0 // indirect
	golang.org/x/time v0.14.0 // indirect
)

replace github.com/thomas-vilte/dave-go => ./third_party/dave-go
