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
