// Running other programs, for System.Process. A program gets this part of
// the runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_bytes "bytes"
	rt_context "context"
	rt_fmt "fmt"
	rt_exec "os/exec"
	rt_strings "strings"
	rt_time "time"
)

// --- runtime ---

// Runs a program with its arguments, giving it input on its standard input,
// and gives what it printed on its standard output. A program that cannot be
// started, or that ends with a status other than 0, is an error, with what
// it printed on its standard error. If its thread is cancelled the program
// is killed, and what it started that still holds its output is not waited
// for longer than a moment.
func rt_readProcess(name string, args List[string], input string) (string, error) {
	var as []string
	for l := args; l != nil; l = l.F1.force() {
		as = append(as, l.F0)
	}
	ctx := rt_scoped(rt_context.Background())
	cmd := rt_exec.CommandContext(ctx, name, as...)
	cmd.Cancel = func() error {
		cmd.WaitDelay = 100 * rt_time.Millisecond
		return cmd.Process.Kill()
	}
	cmd.Stdin = rt_strings.NewReader(input)
	var stderr rt_bytes.Buffer
	cmd.Stderr = &stderr
	out, err := cmd.Output()
	if err != nil {
		rt_stopIfEnded(ctx)
		if msg := rt_strings.TrimSpace(stderr.String()); msg != "" {
			return "", rt_fmt.Errorf("%s: %v: %s", name, err, msg)
		}
		return "", rt_fmt.Errorf("%s: %v", name, err)
	}
	return string(out), nil
}
