// log/slog, for System.Log. A program gets this part of the runtime only if
// it uses one of its functions; see runtime.go.
package main

import (
	rt_context "context"
	rt_json "encoding/json"
	rt_slog "log/slog"
	rt_os "os"
	rt_strings "strings"
	rt_atomic "sync/atomic"
)

// --- runtime ---

// Where the lines go, from every goroutine.
var rt_logger rt_atomic.Pointer[rt_slog.Logger]

func rt_log() *rt_slog.Logger {
	if l := rt_logger.Load(); l != nil {
		return l
	}
	rt_logger.CompareAndSwap(nil, rt_logTo(false, 1, true))
	return rt_logger.Load()
}

func rt_logTo(asJson bool, least rt_Int, time bool) *rt_slog.Logger {
	options := &rt_slog.HandlerOptions{Level: rt_logLevel(least)}
	if !time {
		options.ReplaceAttr = func(groups []string, a rt_slog.Attr) rt_slog.Attr {
			// the line's own, and not a field of that name
			if _, own := a.Value.Any().(interface{ UnixNano() int64 }); own && a.Key == rt_slog.TimeKey && len(groups) == 0 {
				return rt_slog.Attr{}
			}
			return a
		}
	}
	if asJson {
		return rt_slog.New(rt_slog.NewJSONHandler(rt_os.Stderr, options))
	}
	return rt_slog.New(rt_slog.NewTextHandler(rt_os.Stderr, options))
}

// Debug, Info, Warn and Error, from 0 on, as slog numbers them: by fours,
// from -4.
func rt_logLevel(l rt_Int) rt_slog.Level { return rt_slog.Level(4 * (int(l) - 1)) }

func rt_logSet(asJson bool, least rt_Int, time bool) { rt_logger.Store(rt_logTo(asJson, least, time)) }

func rt_logOn(l rt_Int) bool { return rt_log().Enabled(rt_context.Background(), rt_logLevel(l)) }

// A line, whose fields are the members of a JSON object, in their order.
func rt_logWrite(l rt_Int, message, fields string) {
	attrs := []rt_slog.Attr{}
	d := rt_json.NewDecoder(rt_strings.NewReader(fields))
	d.Token()
	for d.More() {
		name, err := d.Token()
		var value rt_json.RawMessage
		if err != nil || d.Decode(&value) != nil {
			break
		}
		attrs = append(attrs, rt_slog.Any(name.(string), rt_logValue(value)))
	}
	rt_log().LogAttrs(rt_context.Background(), rt_logLevel(l), message, attrs...)
}

// A text is written as one, which slog quotes if it has to, and the rest as
// JSON: a number with its digits, a list or an object whole.
func rt_logValue(value rt_json.RawMessage) any {
	var s string
	if value[0] == '"' && rt_json.Unmarshal(value, &s) == nil {
		return s
	}
	return rt_logJson(value)
}

type rt_logJson []byte

func (j rt_logJson) MarshalJSON() ([]byte, error) { return j, nil }
func (j rt_logJson) MarshalText() ([]byte, error) { return j, nil }
