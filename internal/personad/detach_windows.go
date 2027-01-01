//go:build windows

package personad

import "os/exec"

func detach(cmd *exec.Cmd) {}
