// Holds native/bridges/discord/chrome/chrome.go to a real Chrome's handshake: its nineteen extensions, the filler ones
// first and last, and the two things Chrome has added since the library's own copy. Discord refuses a sign-in whose
// handshake is older.

package chrome

import (
	"testing"

	utls "github.com/refraction-networking/utls"
)

func TestHello(t *testing.T) {
	spec := Hello()
	added := 0
	for _, e := range spec.Extensions {
		switch x := e.(type) {
		case *utls.GenericExtension:
			if x.Id == 0xca34 && len(x.Data) == 2+int(x.Data[0])<<8+int(x.Data[1]) {
				added++
			}
		case *utls.SignatureAlgorithmsExtension:
			if len(x.SupportedSignatureAlgorithms) == 12 && x.SupportedSignatureAlgorithms[0]&0x0f0f == 0x0a0a {
				added++
			}
		}
	}
	_, first := spec.Extensions[0].(*utls.UtlsGREASEExtension)
	_, end := spec.Extensions[len(spec.Extensions)-1].(*utls.UtlsGREASEExtension)
	if added != 2 || !first || !end || len(spec.Extensions) != 19 {
		t.Fatalf("not Chrome's hello: %d of 2 additions, %d extensions", added, len(spec.Extensions))
	}
}
