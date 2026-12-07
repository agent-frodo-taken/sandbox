package main

import (
	"bytes"
	_ "embed"
	"fmt"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"strings"
	"text/template"
)

//go:embed sbxctl.service.tmpl
var unitTemplateText string

var unitTemplate = template.Must(template.New("unit").Parse(unitTemplateText))

// UnitPath is where the user unit for env lives.
func UnitPath(env *Env) string {
	return filepath.Join(configHome(), "systemd", "user", env.ServiceName()+".service")
}

// RenderUnit fills in the embedded unit template for env. exe is the sbxctl
// binary the service runs; pathDirs become the service's PATH.
func RenderUnit(env *Env, exe string, pathDirs []string) ([]byte, error) {
	data := map[string]string{
		"EnvDir":    unitEscape(env.Dir),
		"Service":   env.ServiceName(),
		"Name":      unitEscape(env.Name),
		"WorkDir":   unitEscape(env.Dir),
		"PathEnv":   unitQuote("PATH=" + strings.Join(pathDirs, ":")),
		"EnvFile":   unitEscape(env.EnvFile()),
		"ExecStart": unitQuote(exe) + " -C " + unitQuote(env.Dir) + " _run",
	}
	var buf bytes.Buffer
	if err := unitTemplate.Execute(&buf, data); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// ServicePath is the PATH the service runs with: where sbx and docker live,
// plus the usual system directories. User services don't read your shell
// profile, so without this a sbx in ~/.local/bin wouldn't be found.
func ServicePath() []string {
	var dirs []string
	seen := map[string]bool{}
	add := func(d string) {
		if d != "" && !seen[d] {
			seen[d] = true
			dirs = append(dirs, d)
		}
	}
	for _, tool := range []string{"sbx", "docker"} {
		if p, err := exec.LookPath(tool); err == nil {
			add(filepath.Dir(p))
		}
	}
	for _, d := range []string{"/usr/local/bin", "/usr/bin", "/bin"} {
		add(d)
	}
	return dirs
}

// unitEscape escapes % so systemd doesn't read it as a specifier.
func unitEscape(s string) string { return strings.ReplaceAll(s, "%", "%%") }

// unitQuote makes s a single, quoted word in a unit file.
func unitQuote(s string) string {
	s = strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(unitEscape(s))
	return `"` + s + `"`
}

// systemctl runs `systemctl --user args...` with output to the terminal.
func systemctl(args ...string) error {
	cmd := exec.Command("systemctl", append([]string{"--user"}, args...)...)
	cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
	return cmd.Run()
}

func isActive(service string) bool {
	return exec.Command("systemctl", "--user", "is-active", "--quiet", service).Run() == nil
}

// startAndWait runs `systemctl --user <verb> <service>`. The unit is
// Type=notify, so this returns only once the agent is up, or the start failed.
func startAndWait(verb, service string) error {
	fmt.Printf("==> %s %s (waits until the agent is up)...\n", verb, service)
	_ = exec.Command("systemctl", "--user", "reset-failed", service).Run()
	if err := systemctl(verb, service); err != nil {
		fmt.Fprintln(os.Stderr, "\nThe agent did not come up. Last log lines:")
		journal := exec.Command("journalctl", "--user", "-u", service, "-n", "30", "--no-pager")
		journal.Stdout, journal.Stderr = os.Stderr, os.Stderr
		_ = journal.Run()
		fmt.Fprintln(os.Stderr, "\nNot logged in? Run: sbxctl login")
		fmt.Fprintln(os.Stderr, "Stuck at a first-run prompt? Run: sbxctl setup")
		return fmt.Errorf("%s did not start", service)
	}
	fmt.Printf("==> %s is up.\n", service)
	return nil
}

// enableLinger keeps user services running after logout and starts them at boot.
func enableLinger() {
	u, err := user.Current()
	if err != nil {
		return
	}
	name := u.Username
	out, _ := exec.Command("loginctl", "show-user", name, "-p", "Linger", "--value").Output()
	if strings.TrimSpace(string(out)) == "yes" {
		return
	}
	if err := exec.Command("loginctl", "enable-linger", name).Run(); err != nil {
		fmt.Fprintf(os.Stderr, "warning: could not enable lingering; run: sudo loginctl enable-linger %s\n", name)
	}
}
