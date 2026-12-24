// Tests directory.go: a person is looked up by one complete international number, and part of one, two at once or a
// bare name is refused before anything is asked. Signal's and WhatsApp's helpers each hold this same file.

package main

import (
	"context"
	"testing"
)

func TestLookupRejectsPartialAndMultipleContacts(t *testing.T) {
	for _, q := range []string{"", "+", "555", "Alex", "@alex", "+15550123456,+15550123457", "+01234567890", "+1555012345678901"} {
		if _, err := lookupPerson(context.Background(), nil, q); err == nil {
			t.Errorf("accepted %q", q)
		}
	}
	if !internationalNumber.MatchString("+15550123456") {
		t.Fatal("valid number rejected")
	}
}
