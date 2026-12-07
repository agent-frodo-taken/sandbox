package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"sort"

	"gopkg.in/yaml.v3"
)

const envFileName = "sbxenv.yaml"

// Env is one sbx environment: a folder with an sbxenv.yaml, where
// `sbx env run` is run. Everything sbxctl knows about it comes from that
// file, so the same binary works for any environment.
type Env struct {
	Dir       string   // absolute folder that holds sbxenv.yaml
	Name      string   // `name:` from sbxenv.yaml
	Agent     string   // `agent:` from sbxenv.yaml
	Workspace string   // absolute path of `workspace:`, or "" if unset
	KitDirs   []string // absolute paths of local `kits[].source` entries
}

type sbxenvFile struct {
	Name      string `yaml:"name"`
	Agent     string `yaml:"agent"`
	Workspace string `yaml:"workspace"`
	Kits      []struct {
		Source string `yaml:"source"`
	} `yaml:"kits"`
}

func LoadEnv(dir string) (*Env, error) {
	dir, err := filepath.Abs(dir)
	if err != nil {
		return nil, err
	}
	data, err := os.ReadFile(filepath.Join(dir, envFileName))
	if err != nil {
		if os.IsNotExist(err) {
			return nil, fmt.Errorf("no %s in %s: run sbxctl from your sbx environment's folder, or pass -C <folder>", envFileName, dir)
		}
		return nil, err
	}
	var f sbxenvFile
	if err := yaml.Unmarshal(data, &f); err != nil {
		return nil, fmt.Errorf("%s: %w", envFileName, err)
	}
	if f.Name == "" {
		return nil, fmt.Errorf("%s has no name", envFileName)
	}

	env := &Env{Dir: dir, Name: f.Name, Agent: f.Agent}
	if f.Workspace != "" {
		env.Workspace = env.resolve(f.Workspace)
	}
	for _, kit := range f.Kits {
		// Only local kits affect the hash; remote ones are sbx's business.
		if p := env.resolve(kit.Source); isDir(p) {
			env.KitDirs = append(env.KitDirs, p)
		}
	}
	return env, nil
}

func (e *Env) resolve(p string) string {
	if filepath.IsAbs(p) {
		return p
	}
	return filepath.Join(e.Dir, p)
}

var unitUnsafe = regexp.MustCompile(`[^A-Za-z0-9_.:-]`)

// ServiceName is the systemd unit name (without .service) for this environment.
func (e *Env) ServiceName() string {
	return "sbxctl-" + unitUnsafe.ReplaceAllString(e.Name, "-")
}

// EnvFile holds KEY=value lines the service loads; secrets go here.
func (e *Env) EnvFile() string {
	return filepath.Join(configHome(), "sbxctl", e.Name+".env")
}

// StampFile records the sandbox hash the running service started with.
func (e *Env) StampFile() string {
	return filepath.Join(stateHome(), "sbxctl", e.Name+".sha256")
}

// SettingsFiles are the agent's project settings inside the workspace.
// Claude watches these and applies changes live, so they don't need a restart.
func (e *Env) SettingsFiles() []string {
	if e.Workspace == "" {
		return nil
	}
	return []string{
		filepath.Join(e.Workspace, ".claude", "settings.json"),
		filepath.Join(e.Workspace, ".claude", "settings.local.json"),
	}
}

// CheckSettings fails if a settings file exists but isn't valid JSON: Claude
// ignores a settings file it can't parse.
func (e *Env) CheckSettings() error {
	for _, p := range e.SettingsFiles() {
		data, err := os.ReadFile(p)
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return err
		}
		if !json.Valid(data) {
			return fmt.Errorf("%s is not valid JSON", p)
		}
	}
	return nil
}

// SandboxHash covers everything that defines the sandbox itself: sbxenv.yaml,
// local kits and the env file. If it changes, the sandbox must be recreated.
func (e *Env) SandboxHash() (string, error) {
	files := []string{filepath.Join(e.Dir, envFileName)}
	for _, dir := range e.KitDirs {
		err := filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
			if err == nil && d.Type().IsRegular() {
				files = append(files, p)
			}
			return err
		})
		if err != nil {
			return "", err
		}
	}
	if _, err := os.Stat(e.EnvFile()); err == nil {
		files = append(files, e.EnvFile())
	}
	sort.Strings(files)

	h := sha256.New()
	for _, p := range files {
		data, err := os.ReadFile(p)
		if err != nil {
			return "", err
		}
		fmt.Fprintf(h, "%s\x00%d\x00", p, len(data))
		h.Write(data)
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

func configHome() string { return xdgDir("XDG_CONFIG_HOME", ".config") }
func stateHome() string  { return xdgDir("XDG_STATE_HOME", ".local/state") }
func binHome() string    { return xdgDir("XDG_BIN_HOME", ".local/bin") }

func xdgDir(envVar, fallback string) string {
	if d := os.Getenv(envVar); d != "" {
		return d
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, fallback)
}

func isDir(p string) bool {
	st, err := os.Stat(p)
	return err == nil && st.IsDir()
}
