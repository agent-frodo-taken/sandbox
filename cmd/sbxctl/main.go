// sbxctl runs an sbx environment (a folder with an sbxenv.yaml) as a systemd
// user service, and handles login and config reloads for it.
package main

import (
	"errors"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strings"
)

const usage = `Usage: sbxctl [-C <folder>] <command>

Works on the sbx environment in the current folder (the one with sbxenv.yaml),
or in <folder> with -C.

Commands:
  install [--no-start]  Install sbxctl and the environment's systemd user service, then start it
  uninstall             Stop and remove the service
  login                 Log the agent in, then start the service and wait until it's up
  setup                 Run the agent in this terminal once, to answer first-run prompts
  reload [--force]      Apply config changes, recreating the sandbox only if needed
  start | stop | restart
  status                Service status
  logs                  Follow the service log
  unit                  Print the systemd unit sbxctl would install
`

func main() {
	global := flag.NewFlagSet("sbxctl", flag.ExitOnError)
	global.Usage = func() { fmt.Fprint(os.Stderr, usage) }
	dir := global.String("C", ".", "folder with sbxenv.yaml")
	_ = global.Parse(os.Args[1:])

	args := global.Args()
	if len(args) == 0 || args[0] == "help" {
		fmt.Print(usage)
		return
	}

	code, err := dispatch(*dir, args[0], args[1:])
	if err != nil {
		fmt.Fprintln(os.Stderr, "sbxctl:", err)
		if code == 0 {
			code = 1
		}
	}
	os.Exit(code)
}

func dispatch(dir, command string, args []string) (int, error) {
	env, err := LoadEnv(dir)
	if err != nil {
		return 1, err
	}
	svc := env.ServiceName()

	switch command {
	case "install":
		fs := flag.NewFlagSet("install", flag.ExitOnError)
		noStart := fs.Bool("no-start", false, "install and enable, but don't start")
		_ = fs.Parse(args)
		return 0, install(env, !*noStart)
	case "uninstall":
		return 0, uninstall(env)
	case "login":
		return 0, login(env)
	case "setup":
		return 0, setup(env)
	case "reload":
		fs := flag.NewFlagSet("reload", flag.ExitOnError)
		force := fs.Bool("force", false, "always recreate the sandbox")
		_ = fs.Parse(args)
		return 0, reload(env, *force)
	case "start", "restart":
		return 0, startAndWait(command, svc)
	case "stop":
		return 0, systemctl("stop", svc)
	case "status":
		_ = systemctl("status", svc, "--no-pager")
		return 0, nil
	case "logs":
		return 0, passthrough(exec.Command("journalctl", "--user", "-u", svc, "-f"))
	case "unit":
		unit, err := RenderUnit(env, installedBinary(), ServicePath())
		if err == nil {
			os.Stdout.Write(unit)
		}
		return 0, err
	case "_run": // the service's ExecStart
		return runService(env)
	default:
		fmt.Fprint(os.Stderr, usage)
		return 2, fmt.Errorf("unknown command %q", command)
	}
}

func install(env *Env, start bool) error {
	if err := checkPrerequisites(); err != nil {
		return err
	}
	exe, err := installSelf()
	if err != nil {
		return fmt.Errorf("installing sbxctl: %w", err)
	}
	fmt.Println("==> Installed", exe)

	if err := ensureEnvFile(env); err != nil {
		return err
	}
	if _, err := writeUnit(env); err != nil {
		return err
	}
	if err := systemctl("enable", env.ServiceName()); err != nil {
		return err
	}
	enableLinger()
	if !start {
		return nil
	}
	return startAndWait("start", env.ServiceName())
}

func uninstall(env *Env) error {
	_ = systemctl("disable", "--now", env.ServiceName())
	if err := os.Remove(UnitPath(env)); err != nil && !os.IsNotExist(err) {
		return err
	}
	if err := systemctl("daemon-reload"); err != nil {
		return err
	}
	fmt.Printf("==> Removed %s. Left in place: %s and %s\n", env.ServiceName(), env.EnvFile(), installedBinary())
	return nil
}

// login stops the service, runs the agent's interactive login inside the
// sandbox, checks it worked, then starts the service and waits for it.
func login(env *Env) error {
	stopIfActive(env)
	if err := interactive(sbxCommand(env, false, "env", "run", "--", "auth", "login")); err != nil {
		return fmt.Errorf("login failed: %w", err)
	}
	fmt.Println("==> Checking the login")
	if err := passthrough(sbxCommand(env, false, "env", "run", "--", "auth", "status", "--text")); err != nil {
		return errors.New("still not logged in; the service was left stopped")
	}
	return startAndWait("start", env.ServiceName())
}

// setup runs the agent in the terminal so first-run prompts (workspace trust,
// "Enable Remote Control?") can be answered, then hands over to the service.
func setup(env *Env) error {
	stopIfActive(env)
	fmt.Println("Answer the agent's first-run prompts, check it works, then press Ctrl-C")
	fmt.Println("to hand over to the service.")
	_ = interactive(sbxCommand(env, false, "env", "run"))
	return startAndWait("start", env.ServiceName())
}

// reload applies config changes. Claude settings are reloaded by Claude itself,
// so the sandbox is only recreated when the sandbox definition or the unit changed.
func reload(env *Env, force bool) error {
	if err := env.CheckSettings(); err != nil {
		return err
	}
	unitChanged, err := writeUnit(env)
	if err != nil {
		return err
	}
	hash, err := env.SandboxHash()
	if err != nil {
		return err
	}

	plan := planReload(unitChanged, hash != readStamp(env), force)
	switch {
	case !isActive(env.ServiceName()):
		return startAndWait("start", env.ServiceName())
	case plan.Restart:
		fmt.Println("==> Recreating the sandbox:", strings.Join(plan.Reasons, ", "))
		return startAndWait("restart", env.ServiceName())
	default:
		fmt.Println("==> Sandbox unchanged; nothing to restart.")
		fmt.Println("    Claude applies changes to its settings files itself.")
		return nil
	}
}

type reloadPlan struct {
	Restart bool
	Reasons []string
}

func planReload(unitChanged, sandboxChanged, force bool) reloadPlan {
	var p reloadPlan
	if unitChanged {
		p.Reasons = append(p.Reasons, "service unit changed")
	}
	if sandboxChanged {
		p.Reasons = append(p.Reasons, "sandbox config changed ("+envFileName+", kits or env file)")
	}
	if force {
		p.Reasons = append(p.Reasons, "--force")
	}
	p.Restart = len(p.Reasons) > 0
	return p
}

// writeUnit renders the unit and writes it if it differs from the installed
// one, reloading systemd. It reports whether anything changed.
func writeUnit(env *Env) (bool, error) {
	unit, err := RenderUnit(env, installedBinary(), ServicePath())
	if err != nil {
		return false, err
	}
	path := UnitPath(env)
	if old, err := os.ReadFile(path); err == nil && string(old) == string(unit) {
		return false, nil
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return false, err
	}
	if err := os.WriteFile(path, unit, 0o644); err != nil {
		return false, err
	}
	fmt.Println("==> Wrote", path)
	return true, systemctl("daemon-reload")
}

func checkPrerequisites() error {
	if _, err := exec.LookPath("systemctl"); err != nil {
		return errors.New("systemctl not found; sbxctl needs a systemd-based Linux host")
	}
	if exec.Command("systemctl", "--user", "show-environment").Run() != nil {
		return errors.New("no systemd user manager; log in normally (not via su/sudo) and retry")
	}
	if _, err := exec.LookPath("sbx"); err != nil {
		return errors.New("sbx not found in PATH")
	}
	return nil
}

// installedBinary is where install puts sbxctl; the unit runs it from there,
// so the service doesn't depend on where you built or downloaded it.
func installedBinary() string { return filepath.Join(binHome(), "sbxctl") }

// installSelf copies the running binary to installedBinary. It writes a temp
// file and renames it, so it works while the service runs the old binary.
func installSelf() (string, error) {
	dst := installedBinary()
	src, err := os.Executable()
	if err != nil {
		return "", err
	}
	if src, err = filepath.EvalSymlinks(src); err != nil {
		return "", err
	}
	if src == dst {
		return dst, nil
	}
	data, err := os.ReadFile(src)
	if err != nil {
		return "", err
	}
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return "", err
	}
	tmp := dst + ".new"
	if err := os.WriteFile(tmp, data, 0o755); err != nil {
		return "", err
	}
	return dst, os.Rename(tmp, dst)
}

func ensureEnvFile(env *Env) error {
	path := env.EnvFile()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	if _, err := os.Stat(path); os.IsNotExist(err) {
		header := fmt.Sprintf("# KEY=value lines, loaded by %s.service\n", env.ServiceName())
		if err := os.WriteFile(path, []byte(header), 0o600); err != nil {
			return err
		}
	}
	return os.Chmod(path, 0o600)
}

func stopIfActive(env *Env) {
	if isActive(env.ServiceName()) {
		fmt.Println("==> Stopping", env.ServiceName())
		_ = systemctl("stop", env.ServiceName())
	}
}

// passthrough runs cmd with its output on the terminal.
func passthrough(cmd *exec.Cmd) error {
	cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
	return cmd.Run()
}

// interactive runs cmd attached to the terminal. Ctrl-C goes to cmd only, so
// sbxctl survives it and can carry on.
func interactive(cmd *exec.Cmd) error {
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	// Catch (rather than ignore) SIGINT: an ignored signal stays ignored in the
	// child, a caught one is reset to the default there.
	ch := make(chan os.Signal, 1)
	signal.Notify(ch, os.Interrupt)
	defer signal.Stop(ch)
	return cmd.Run()
}
