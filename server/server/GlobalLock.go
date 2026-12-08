package server

import (
	"sync"
)

const (
	LockOwnerNone   = ""
	LockOwnerLocal  = "local"
	LockOwnerRemote = "remote"
)

type LockSnapshot struct {
	Running         bool
	Owner           string
	ActiveOperation string
	RemoteSessionID string
}

var (
	operationMutex     sync.Mutex
	IsOperationRunning bool
	lockOwner          string
	activeOperation    string
	remoteSessionID    string
)

// TryLockOperation attempts to lock the system for local operation execution.
// Returns true if successful, false if the system is already busy.
func TryLockOperation() bool {
	return TryLockLocalOperation("local")
}

// TryLockLocalOperation attempts to lock the system for a named local operation.
func TryLockLocalOperation(op string) bool {
	operationMutex.Lock()
	if IsOperationRunning {
		operationMutex.Unlock()
		return false
	}
	IsOperationRunning = true
	lockOwner = LockOwnerLocal
	activeOperation = op
	remoteSessionID = ""
	operationMutex.Unlock()
	NotifyServerStatusChanged()
	return true
}

// TryLockRemoteOperation attempts to lock the system for a CORE remote operation.
func TryLockRemoteOperation(op, sessionID string) bool {
	operationMutex.Lock()
	if IsOperationRunning {
		operationMutex.Unlock()
		return false
	}
	IsOperationRunning = true
	lockOwner = LockOwnerRemote
	activeOperation = op
	remoteSessionID = sessionID
	operationMutex.Unlock()
	NotifyServerStatusChanged()
	return true
}

// UnlockOperation unlocks the system.
func UnlockOperation() {
	operationMutex.Lock()
	IsOperationRunning = false
	lockOwner = LockOwnerNone
	activeOperation = ""
	remoteSessionID = ""
	operationMutex.Unlock()
	NotifyServerStatusChanged()
}

// UnlockRemoteOperation unlocks the system only when held by CORE (and matching sessionID if given).
func UnlockRemoteOperation(sessionID string) bool {
	operationMutex.Lock()
	if !IsOperationRunning || lockOwner != LockOwnerRemote {
		operationMutex.Unlock()
		return false
	}
	if sessionID != "" && remoteSessionID != "" && remoteSessionID != sessionID {
		operationMutex.Unlock()
		return false
	}
	IsOperationRunning = false
	lockOwner = LockOwnerNone
	activeOperation = ""
	remoteSessionID = ""
	operationMutex.Unlock()
	NotifyServerStatusChanged()
	return true
}

func IsLockedByRemote() bool {
	operationMutex.Lock()
	defer operationMutex.Unlock()
	return IsOperationRunning && lockOwner == LockOwnerRemote
}

func IsLockedByLocal() bool {
	operationMutex.Lock()
	defer operationMutex.Unlock()
	return IsOperationRunning && lockOwner == LockOwnerLocal
}

func GetLockSnapshot() LockSnapshot {
	operationMutex.Lock()
	defer operationMutex.Unlock()
	return LockSnapshot{
		Running:         IsOperationRunning,
		Owner:           lockOwner,
		ActiveOperation: activeOperation,
		RemoteSessionID: remoteSessionID,
	}
}

func LocalBusyMessage(defaultMsg string) string {
	if IsLockedByRemote() {
		return "Remote operation (CORE) in progress"
	}
	return defaultMsg
}

func writeRemoteBusyHTTP(c interface {
	IndentedJSON(code int, obj any)
}) {
	c.IndentedJSON(409, map[string]any{
		"code":    "REMOTE_OPERATION_ACTIVE",
		"OK":      false,
		"Message": "Remote operation (CORE) in progress",
		"ok":      false,
		"message": "Remote operation (CORE) in progress",
	})
}
