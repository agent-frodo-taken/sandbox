package main

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
)

// Settings for `sbxctl _run`, read from the environment (the env file).
const (
	readyPatternVar = "SBXCTL_READY_PATTERN" // text that marks the agent as up
	usePTYVar       = "SBXCTL_USE_PTY"       // "1": run sbx under a pseudo-terminal
	defaultReady    = "claude.ai/code"       // Remote Control prints its session link
)

// runService is the service's main process. It starts `sbx env run`, copies
// its output to the journal, and tells systemd the service is ready once the
// output contains the ready pattern. It returns sbx's exit code.
func runService(env *Env) (int, error) {
	if err := writeStamp(env); err != nil {
		return 1, err
	}

	cmd := sbxCommand(env, os.Getenv(usePTYVar) == "1", "env", "run")
	// stdout and stderr share one pipe so the journal keeps their order.
	out, w, err := os.Pipe()
	if err != nil {
		return 1, err
	}
	cmd.Stdout, cmd.Stderr = w, w
	if err := cmd.Start(); err != nil {
		return 1, err
	}
	w.Close() // the child has its own copy; reading ends when it exits
	forwardSignals(cmd.Process)

	pattern, set := os.LookupEnv(readyPatternVar)
	if !set {
		pattern = defaultReady
	}
	if pattern == "" {
		notifyReady()
	}
	copyUntilReady(out, os.Stdout, pattern, notifyReady)

	err = cmd.Wait()
	var exitErr *exec.ExitError
	if errors.As(err, &exitErr) {
		return exitErr.ExitCode(), nil
	}
	return 0, err
}

// copyUntilReady copies src to dst line by line and calls onReady once, at the
// first line containing pattern. An empty pattern never matches.
func copyUntilReady(src io.Reader, dst io.Writer, pattern string, onReady func()) {
	ready := pattern == ""
	sc := bufio.NewScanner(src)
	sc.Buffer(make([]byte, 64*1024), 1024*1024)
	for sc.Scan() {
		line := strings.TrimRight(sc.Text(), "\r")
		fmt.Fprintln(dst, line)
		if !ready && strings.Contains(line, pattern) {
			ready = true
			onReady()
		}
	}
}

// sbxCommand builds `sbx args...` to run in the environment's folder. With
// usePTY it runs under script(1), for an sbx that refuses to run without a
// terminal.
func sbxCommand(env *Env, usePTY bool, args ...string) *exec.Cmd {
	var cmd *exec.Cmd
	if usePTY {
		cmd = exec.Command("script", "-qfec", shellJoin(append([]string{"sbx"}, args...)), "/dev/null")
	} else {
		cmd = exec.Command("sbx", args...)
	}
	cmd.Dir = env.Dir
	return cmd
}

// forwardSignals passes SIGTERM and SIGINT on to the child, so a stop lets
// sbx shut the sandbox down instead of killing sbxctl out from under it.
func forwardSignals(p *os.Process) {
	ch := make(chan os.Signal, 1)
	signal.Notify(ch, syscall.SIGTERM, syscall.SIGINT)
	go func() {
		for sig := range ch {
			_ = p.Signal(sig)
		}
	}()
}

func writeStamp(env *Env) error {
	hash, err := env.SandboxHash()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(env.StampFile()), 0o755); err != nil {
		return err
	}
	return os.WriteFile(env.StampFile(), []byte(hash+"\n"), 0o644)
}

func readStamp(env *Env) string {
	data, _ := os.ReadFile(env.StampFile())
	return strings.TrimSpace(string(data))
}

func notifyReady() {
	if err := sdNotify("READY=1\nSTATUS=Agent is up"); err != nil {
		fmt.Fprintln(os.Stderr, "sbxctl: notifying systemd:", err)
	}
}

// sdNotify sends a state message to systemd over $NOTIFY_SOCKET. Outside
// systemd (no socket) it does nothing.
func sdNotify(state string) error {
	addr := os.Getenv("NOTIFY_SOCKET")
	if addr == "" {
		return nil
	}
	if addr[0] == '@' { // abstract socket
		addr = "\x00" + addr[1:]
	}
	conn, err := net.DialUnix("unixgram", nil, &net.UnixAddr{Name: addr, Net: "unixgram"})
	if err != nil {
		return err
	}
	defer conn.Close()
	_, err = conn.Write([]byte(state))
	return err
}

// shellJoin quotes args for sh -c.
func shellJoin(args []string) string {
	quoted := make([]string, len(args))
	for i, a := range args {
		quoted[i] = "'" + strings.ReplaceAll(a, "'", `'\''`) + "'"
	}
	return strings.Join(quoted, " ")
}
