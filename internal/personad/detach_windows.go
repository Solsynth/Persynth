//go:build windows

package personad

import (
	"os/exec"
	"syscall"
)

const createDetachedProcess = 0x00000008

func detach(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow:    true,
		CreationFlags: syscall.CREATE_NEW_PROCESS_GROUP | createDetachedProcess,
	}
}
