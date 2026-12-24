// Finding one person on WhatsApp by a full phone number: the `lookup` request (native/bridges/whatsapp/PROTOCOL.md).
// WhatsApp has no search by name, and nobody looked up is added to the contacts.

package main

import (
	"context"
	"errors"
	"regexp"

	"go.mau.fi/whatsmeow"
)

var internationalNumber = regexp.MustCompile("^\\+[1-9][0-9]{6,14}$")

// Check just the number explicitly entered. Do not import it into contacts.
func lookupPerson(ctx context.Context, c *whatsmeow.Client, query string) ([]map[string]string, error) {
	if !internationalNumber.MatchString(query) {
		return nil, errors.New("enter one international phone number")
	}
	rows, err := c.IsOnWhatsApp(ctx, []string{query})
	if err != nil {
		return nil, err
	}
	out := []map[string]string{}
	if len(rows) == 1 && rows[0].IsIn && !rows[0].JID.IsEmpty() {
		jid := chatID(c, rows[0].JID)
		if jid != c.Store.ID.ToNonAD() {
			out = append(out, map[string]string{"id": jid.String(), "number": query})
		}
	}
	return out, nil
}
