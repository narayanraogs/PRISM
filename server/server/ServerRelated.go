package server

import (
	"net/http"
	"prismServer/database"
	"prismServer/logger"
	"prismServer/utils"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/gorilla/websocket"
	"github.com/shirou/gopsutil/v3/cpu"
	"github.com/shirou/gopsutil/v3/mem"
)

var upgrader = websocket.Upgrader{
	ReadBufferSize:  1024,
	WriteBufferSize: 1024,
	CheckOrigin: func(r *http.Request) bool {
		return true
	},
}

var (
	metricsOnce      sync.Once
	metricsMu        sync.RWMutex
	cachedCPUUsed    float64
	cachedMemoryUsed float64

	statusSubMu       sync.Mutex
	statusSubscribers = make(map[chan struct{}]struct{})
)

func startMetricsCollector() {
	metricsOnce.Do(func() {
		sample := func() {
			var memPct float64
			var cpuPct float64
			if v, err := mem.VirtualMemory(); err == nil {
				memPct = v.UsedPercent
			}
			if c, err := cpu.Percent(time.Second, false); err == nil && len(c) > 0 {
				cpuPct = c[0]
			}
			metricsMu.Lock()
			cachedMemoryUsed = memPct
			cachedCPUUsed = cpuPct
			metricsMu.Unlock()
		}
		go func() {
			sample()
			ticker := time.NewTicker(4 * time.Second)
			defer ticker.Stop()
			for range ticker.C {
				sample()
			}
		}()
	})
}

func getCachedSystemMetrics() (float64, float64) {
	startMetricsCollector()
	metricsMu.RLock()
	defer metricsMu.RUnlock()
	return cachedMemoryUsed, cachedCPUUsed
}

// NotifyServerStatusChanged triggers an immediate status push to all /serverStatus subscribers.
// Never call while holding operationMutex if a subscriber might acquire locks synchronously.
func NotifyServerStatusChanged() {
	statusSubMu.Lock()
	defer statusSubMu.Unlock()
	for ch := range statusSubscribers {
		select {
		case ch <- struct{}{}:
		default:
		}
	}
}

func subscribeServerStatus() chan struct{} {
	ch := make(chan struct{}, 1)
	statusSubMu.Lock()
	statusSubscribers[ch] = struct{}{}
	statusSubMu.Unlock()
	return ch
}

func unsubscribeServerStatus(ch chan struct{}) {
	statusSubMu.Lock()
	delete(statusSubscribers, ch)
	statusSubMu.Unlock()
}

func buildServerStatusSnapshot() ServerStatus {
	var status ServerStatus
	status.SatelliteName = utils.GetSatelliteName()
	if tp, ok := database.GetSelectedTestPhase(); ok && tp != "" {
		status.TestPhase = tp
	} else if tp := utils.GetTestPhase(); tp != "" {
		status.TestPhase = tp
	} else {
		status.TestPhase = "Unknown"
	}

	lockSnap := GetLockSnapshot()
	status.IsOperationRunning = lockSnap.Running
	status.LockOwner = lockSnap.Owner
	status.ActiveOperation = lockSnap.ActiveOperation
	status.MemoryUsed, status.CPUUsed = getCachedSystemMetrics()
	status.Remote = coreRemote.GetUIState()
	return status
}

func serverStatus(c *gin.Context) {
	conn, err := upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		if logger.Log != nil {
			logger.Log.Error("Error upgrading connection", "Error", err)
		}
		return
	}
	defer conn.Close()

	startMetricsCollector()
	notifyCh := subscribeServerStatus()
	defer unsubscribeServerStatus(notifyCh)

	doneCh := make(chan struct{})
	go func() {
		defer close(doneCh)
		for {
			if _, _, err := conn.ReadMessage(); err != nil {
				return
			}
		}
	}()

	writeStatus := func() bool {
		status := buildServerStatusSnapshot()
		_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
		if err := conn.WriteJSON(status); err != nil {
			if logger.Log != nil {
				logger.Log.Error("Error writing JSON", "Error", err)
			}
			return false
		}
		return true
	}

	// Immediate initial snapshot
	if !writeStatus() {
		return
	}

	timer := time.NewTicker(5 * time.Second)
	defer timer.Stop()

	for {
		select {
		case <-doneCh:
			return
		case <-notifyCh:
			if !writeStatus() {
				return
			}
		case <-timer.C:
			if !writeStatus() {
				return
			}
		}
	}
}
