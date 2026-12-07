package main

import (
	"bytes"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// newEnv writes a minimal sbx environment into a temp folder and points the
// XDG directories at another temp folder.
func newEnv(t *testing.T) *Env {
	t.Helper()
	dir := t.TempDir()
	home := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", filepath.Join(home, "config"))
	t.Setenv("XDG_STATE_HOME", filepath.Join(home, "state"))
	t.Setenv("XDG_BIN_HOME", filepath.Join(home, "bin"))

	write(t, filepath.Join(dir, envFileName), `name: test env
agent: claude
workspace: ./workspace
kits:
  - source: ./kits/network
  - source: registry.example/remote-kit
`)
	write(t, filepath.Join(dir, "kits/network/spec.yaml"), "allow: [github.com]\n")
	write(t, filepath.Join(dir, "workspace/.claude/settings.json"), `{"permissions":{}}`)

	env, err := LoadEnv(dir)
	if err != nil {
		t.Fatal(err)
	}
	return env
}

func write(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestLoadEnv(t *testing.T) {
	env := newEnv(t)
	if env.Name != "test env" || env.Agent != "claude" {
		t.Errorf("name/agent = %q/%q", env.Name, env.Agent)
	}
	if want := filepath.Join(env.Dir, "workspace"); env.Workspace != want {
		t.Errorf("workspace = %q, want %q", env.Workspace, want)
	}
	if len(env.KitDirs) != 1 || !strings.HasSuffix(env.KitDirs[0], "kits/network") {
		t.Errorf("kit dirs = %v, want only the local kit", env.KitDirs)
	}
	if got := env.ServiceName(); got != "sbxctl-test-env" {
		t.Errorf("service name = %q", got)
	}
}

func TestLoadEnvMissing(t *testing.T) {
	_, err := LoadEnv(t.TempDir())
	if err == nil || !strings.Contains(err.Error(), "-C") {
		t.Fatalf("want a hint about -C, got %v", err)
	}
}

func TestSandboxHash(t *testing.T) {
	env := newEnv(t)
	base := mustHash(t, env)

	write(t, filepath.Join(env.Workspace, ".claude/settings.json"), `{"permissions":{"allow":["Bash(go *)"]}}`)
	if mustHash(t, env) != base {
		t.Error("a settings change must not change the sandbox hash")
	}

	write(t, filepath.Join(env.Dir, "kits/network/spec.yaml"), "allow: [github.com, go.dev]\n")
	kitHash := mustHash(t, env)
	if kitHash == base {
		t.Error("a kit change must change the sandbox hash")
	}

	write(t, env.EnvFile(), "FOO=bar\n")
	if mustHash(t, env) == kitHash {
		t.Error("an env file change must change the sandbox hash")
	}
}

func mustHash(t *testing.T, env *Env) string {
	t.Helper()
	h, err := env.SandboxHash()
	if err != nil {
		t.Fatal(err)
	}
	return h
}

func TestCheckSettings(t *testing.T) {
	env := newEnv(t)
	if err := env.CheckSettings(); err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(env.Workspace, ".claude/settings.local.json"), `{`)
	if err := env.CheckSettings(); err == nil {
		t.Fatal("want an error for invalid JSON")
	}
}

func TestPlanReload(t *testing.T) {
	if p := planReload(false, false, false); p.Restart {
		t.Errorf("nothing changed: %+v", p)
	}
	if p := planReload(false, true, false); !p.Restart {
		t.Errorf("sandbox changed: %+v", p)
	}
	if p := planReload(true, false, false); !p.Restart {
		t.Errorf("unit changed: %+v", p)
	}
	if p := planReload(false, false, true); !p.Restart {
		t.Errorf("forced: %+v", p)
	}
}

func TestRenderUnit(t *testing.T) {
	env := newEnv(t)
	unit, err := RenderUnit(env, "/opt/my tools/sbxctl", []string{"/usr/bin", "/bin"})
	if err != nil {
		t.Fatal(err)
	}
	s := string(unit)
	for _, want := range []string{
		"Type=notify",
		"WorkingDirectory=" + env.Dir,
		`ExecStart="/opt/my tools/sbxctl" -C "` + env.Dir + `" _run`,
		`Environment="PATH=/usr/bin:/bin"`,
		"EnvironmentFile=-" + env.EnvFile(),
	} {
		if !strings.Contains(s, want) {
			t.Errorf("unit lacks %q:\n%s", want, s)
		}
	}
}

func TestUnitQuote(t *testing.T) {
	if got := unitQuote(`a "b" 100%`); got != `"a \"b\" 100%%"` {
		t.Errorf("got %s", got)
	}
}

func TestCopyUntilReady(t *testing.T) {
	in := "starting\r\nopen https://claude.ai/code?x\nagain claude.ai/code\n"
	var out bytes.Buffer
	calls := 0
	copyUntilReady(strings.NewReader(in), &out, "claude.ai/code", func() { calls++ })
	if calls != 1 {
		t.Errorf("onReady called %d times, want 1", calls)
	}
	if want := "starting\nopen https://claude.ai/code?x\nagain claude.ai/code\n"; out.String() != want {
		t.Errorf("output = %q", out.String())
	}

	calls = 0
	copyUntilReady(strings.NewReader("Enable Remote Control? (y/n)"), &out, "claude.ai/code", func() { calls++ })
	if calls != 0 {
		t.Error("a prompt must not count as ready")
	}
}

func TestSdNotify(t *testing.T) {
	sock := filepath.Join(t.TempDir(), "notify")
	conn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: sock, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	t.Setenv("NOTIFY_SOCKET", sock)

	if err := sdNotify("READY=1"); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 64)
	n, err := conn.Read(buf)
	if err != nil || string(buf[:n]) != "READY=1" {
		t.Fatalf("got %q, %v", buf[:n], err)
	}
}
