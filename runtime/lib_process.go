// Running other programs, for System.Process. A program gets this part of
// the runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_bytes "bytes"
	rt_context "context"
	rt_errors "errors"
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
	r, err := rt_ran(name, args, input)
	if err != nil {
		return "", err
	}
	if r.how != nil {
		if msg := rt_strings.TrimSpace(r.errors); msg != "" {
			return "", rt_fmt.Errorf("%s: %v: %s", name, r.how, msg)
		}
		return "", rt_fmt.Errorf("%s: %v", name, r.how)
	}
	return r.output, nil
}

// A program that ran: how it ended, what it printed, and what it printed on
// its standard error.
type rt_Ran struct {
	how            *rt_exec.ExitError
	output, errors string
}

// Its status: one that was ended by a signal has none of its own, and is -1.
func (r *rt_Ran) Status() int {
	if r.how == nil {
		return 0
	}
	return r.how.ExitCode()
}
func (r *rt_Ran) Output() string { return r.output }
func (r *rt_Ran) Errors() string { return r.errors }

// The same, whatever its status is: only one that could not be run is an
// error.
func rt_ran(name string, args List[string], input string) (*rt_Ran, error) {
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
	r := &rt_Ran{output: string(out), errors: stderr.String()}
	if err != nil {
		rt_stopIfEnded(ctx)
		if !rt_errors.As(err, &r.how) {
			return nil, rt_fmt.Errorf("%s: %v", name, err)
		}
	}
	return r, nil
}
