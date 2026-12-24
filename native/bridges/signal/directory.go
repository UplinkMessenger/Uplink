// Finding one person on Signal by a full phone number or username: the `lookup` request
// (native/bridges/signal/PROTOCOL.md). The answer is their account id (ACI), the only one messages are sent to, never
// the one that goes with their number (PNI).

package main

import (
	"context"
	"errors"
	"regexp"
	"strconv"
	"strings"

	"github.com/google/uuid"
	"go.mau.fi/mautrix-signal/pkg/signalmeow"
)

var internationalNumber = regexp.MustCompile("^\\+[1-9][0-9]{6,14}$")

// The send path addresses ACIs. Do not expose a PNI as a messageable ACI.
func lookupPerson(ctx context.Context, c *signalmeow.Client, query string) ([]map[string]string, error) {
	var aci uuid.UUID
	result := map[string]string{}
	switch {
	case internationalNumber.MatchString(query):
		n, _ := strconv.ParseUint(query[1:], 10, 64)
		rows, err := c.LookupPhone(ctx, n)
		if err != nil {
			return nil, err
		}
		aci = rows[n].ACI
		result["number"] = query
	case signalmeow.SignalUsernameRegex.MatchString(query):
		who, err := c.ResolveUsername(ctx, query)
		if err != nil {
			return nil, err
		}
		aci, _ = who.ToACIAndPNI()
		result["handle"] = strings.TrimPrefix(query, "@")
	default:
		return nil, errors.New("enter a complete Signal username or international number")
	}
	if aci == uuid.Nil || aci == c.Store.ACI {
		return []map[string]string{}, nil
	}
	result["id"] = aci.String()
	return []map[string]string{result}, nil
}
