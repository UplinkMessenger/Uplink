// Package chrome is the browser this helper goes as: how Chrome 155 shakes hands, and the version the Discord library
// then says it is. Discord turns away the older handshake the library carries, Chrome 133's (403, code 40333, since
// 2026-12-23). The library's own newer copy needs Go 1.27, whose programs no longer run on macOS 12, so the two things
// Chrome has added since are written out here (refraction-networking/utls, u_parrots.go and u_chrome155.go, BSD-3-Clause).
package chrome

import (
	"crypto/rand"
	"encoding/hex"

	utls "github.com/refraction-networking/utls"
)

// Version is the Chrome both the handshake and the stated names belong to.
const Version = "155"

// The Discord library says it is whichever Chrome the handshake library calls its newest. Go sets up the packages that
// are ready in the order of their import paths, so this one comes before it. A test holds that to be so.
func init() { utls.HelloChrome_Auto.Version = Version }

// trusted is the list of certificate authorities Chrome 155 names, each by its number.
var trusted = func() (list []byte) {
	for _, id := range []string{
		"82df130201", "82df130206", "82df13020d", "82df13020e", "82df13020f", "82df130212", "82df130213", "82df130214",
		"839a648c9b2d0107", "839a648c9b2d0108", "839a648c9b2d0109", "839a648c9b2d010a", "839a648c9b2d010b", "839a648c9b2d010c", "839a648c9b2d010d", "839a648c9b2d0112", "839a648c9b2d0113",
		"d6790901", "d6790904", "d6790905", "d6790906", "d6790907", "d6790908", "d679090a", "d679090b", "d679090c", "d679090d", "d679090f",
	} {
		b, _ := hex.DecodeString(id)
		list = append(append(list, byte(len(b))), b...)
	}
	return append([]byte{byte(len(list) >> 8), byte(len(list))}, list...)
}()

// Hello is a fresh one for each connection: Chrome puts its extensions in a new order every time.
func Hello() utls.ClientHelloSpec {
	spec, err := utls.UTLSIdToSpec(utls.HelloChrome_133)
	if err != nil {
		panic(err)
	}
	b := make([]byte, 1)
	_, _ = rand.Read(b)
	grease := utls.SignatureScheme(uint16(b[0]&0xf0|0x0a) * 0x0101)
	for _, e := range spec.Extensions {
		if s, ok := e.(*utls.SignatureAlgorithmsExtension); ok {
			s.SupportedSignatureAlgorithms = append([]utls.SignatureScheme{grease, 0x0904, 0x0905, 0x0906}, s.SupportedSignatureAlgorithms...) // ML-DSA 44, 65 and 87
		}
	}
	last := len(spec.Extensions) - 1
	spec.Extensions = append(spec.Extensions[:last:last], &utls.GenericExtension{Id: 0xca34, Data: trusted}, spec.Extensions[last])
	spec.Extensions = utls.ShuffleChromeTLSExtensions(spec.Extensions)
	return spec
}
