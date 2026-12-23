// Go's uuid, for Data.UUID, where one is its text. A program gets this part
// of the runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_errors "errors"
	rt_uuid "uuid"
)

// --- runtime ---

func rt_uuidV4() string { return rt_uuid.NewV4().String() }

func rt_uuidV7() string { return rt_uuid.NewV7().String() }

func rt_uuidParse(s string) (string, error) {
	u, err := rt_uuid.Parse(s)
	if err != nil {
		return "", err
	}
	return u.String(), nil
}

// The bytes of a text that is one.
func rt_uuidBytes(s string) []byte {
	u := rt_uuid.MustParse(s)
	return u[:]
}

func rt_uuidFromBytes(b []byte) (string, error) {
	if len(b) != len(rt_uuid.UUID{}) {
		return "", rt_errors.New("a UUID has 16 bytes")
	}
	return rt_uuid.UUID(b).String(), nil
}
