// Ed25519's signatures, for Crypto.Ed25519. A program gets this part of the
// runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_ed25519 "crypto/ed25519"
	rt_rand "crypto/rand"
	rt_errors "errors"
)

// --- runtime ---

// Go's reader of random bytes does not fail: the program ends if the system
// has none to give.
func rt_edSeed() []byte {
	seed := make([]byte, rt_ed25519.SeedSize)
	rt_rand.Read(seed)
	return seed
}

func rt_edPublic(seed []byte) []byte {
	return rt_ed25519.NewKeyFromSeed(seed).Public().(rt_ed25519.PublicKey)
}

func rt_edSign(seed, message []byte) []byte {
	return rt_ed25519.Sign(rt_ed25519.NewKeyFromSeed(seed), message)
}

func rt_edVerify(key, message, signature []byte) bool {
	return rt_ed25519.Verify(key, message, signature)
}

// A key of the size that they have.
func rt_edKey(b []byte) ([]byte, error) {
	if len(b) != rt_ed25519.SeedSize {
		return nil, rt_errors.New("a key has 32 bytes")
	}
	return b, nil
}
