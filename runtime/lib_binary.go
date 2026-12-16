// Integers as bytes, for Data.ByteString.Binary. A program gets this part
// of the runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_binary "encoding/binary"
	rt_errors "errors"
)

// --- runtime ---

var rt_fewBytes = rt_errors.New("not enough bytes")

// The integer in the first bytes, if there are enough.
func rt_getWord16le(b []byte) (uint16, error) {
	if len(b) < 2 {
		return 0, rt_fewBytes
	}
	return rt_binary.LittleEndian.Uint16(b), nil
}

func rt_getWord32le(b []byte) (uint32, error) {
	if len(b) < 4 {
		return 0, rt_fewBytes
	}
	return rt_binary.LittleEndian.Uint32(b), nil
}

func rt_getWord64le(b []byte) (uint64, error) {
	if len(b) < 8 {
		return 0, rt_fewBytes
	}
	return rt_binary.LittleEndian.Uint64(b), nil
}

func rt_getWord16be(b []byte) (uint16, error) {
	if len(b) < 2 {
		return 0, rt_fewBytes
	}
	return rt_binary.BigEndian.Uint16(b), nil
}

func rt_getWord32be(b []byte) (uint32, error) {
	if len(b) < 4 {
		return 0, rt_fewBytes
	}
	return rt_binary.BigEndian.Uint32(b), nil
}

func rt_getWord64be(b []byte) (uint64, error) {
	if len(b) < 8 {
		return 0, rt_fewBytes
	}
	return rt_binary.BigEndian.Uint64(b), nil
}

func rt_putWord16le(x uint16) []byte {
	return rt_binary.LittleEndian.AppendUint16(make([]byte, 0, 2), x)
}
func rt_putWord32le(x uint32) []byte {
	return rt_binary.LittleEndian.AppendUint32(make([]byte, 0, 4), x)
}
func rt_putWord64le(x uint64) []byte {
	return rt_binary.LittleEndian.AppendUint64(make([]byte, 0, 8), x)
}
func rt_putWord16be(x uint16) []byte { return rt_binary.BigEndian.AppendUint16(make([]byte, 0, 2), x) }
func rt_putWord32be(x uint32) []byte { return rt_binary.BigEndian.AppendUint32(make([]byte, 0, 4), x) }
func rt_putWord64be(x uint64) []byte { return rt_binary.BigEndian.AppendUint64(make([]byte, 0, 8), x) }
