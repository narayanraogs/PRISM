package server

import (
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"prismServer/driver"
	"prismServer/executeTest"
	"prismServer/logger"
	"prismServer/remote"
	"prismServer/resultsDB"
	"prismServer/utils"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/gorilla/websocket"
)

const (
	remotePingPeriod = 10 * time.Second
	remotePongWait   = 25 * time.Second
	remoteWriteWait  = 10 * time.Second
)

func auditLogInfo(msg string, args ...any) {
	if logger.Log != nil {
		logger.Log.Info(msg, args...)
	} else {
		slog.Info(msg, args...)
	}
}

func auditLogWarn(msg string, args ...any) {
	if logger.Log != nil {
		logger.Log.Warn(msg, args...)
	} else {
		slog.Warn(msg, args...)
	}
}

// Runner & hardware hooks (real implementations by default, mockable in unit tests).
type remoteRunRequest struct {
	Configuration string
	TestType      string
	TestCategory  string
	Remark        string
	ExtraParams   map[string]any
}

type remoteRunningHandle interface {
	RunTests()
	Abort()
	GetLastError() string
}

type realOrchestratorHandle struct {
	orch *executeTest.Orchestrator
}

func (r *realOrchestratorHandle) RunTests()            { r.orch.RunTests() }
func (r *realOrchestratorHandle) Abort()               { r.orch.Abort() }
func (r *realOrchestratorHandle) GetLastError() string { return r.orch.LastError }

type remoteConnSession struct {
	id            uint64
	conn          *websocket.Conn
	clientIP      string
	eventsEnabled bool
	sendCh        chan remote.Envelope
	done          chan struct{}
	closeOnce     sync.Once
}

func (s *remoteConnSession) enqueue(env remote.Envelope) bool {
	select {
	case <-s.done:
		return false
	default:
	}
	select {
	case s.sendCh <- env:
		return true
	case <-s.done:
		return false
	default:
		// Slow/stalled client; wait briefly before dropping
		select {
		case s.sendCh <- env:
			return true
		case <-time.After(2 * time.Second):
			return false
		case <-s.done:
			return false
		}
	}
}

func (s *remoteConnSession) close() {
	s.closeOnce.Do(func() {
		close(s.done)
		_ = s.conn.Close()
	})
}

type RemoteManager struct {
	mu                 sync.Mutex
	activeConn         *remoteConnSession
	connSeq            uint64
	sessionSeq         uint64
	staged             remote.StagedParams
	state              string
	activeAction       string
	sessionID          string
	testID             int64
	currentTest        string
	currentStep        string
	progressPercent    float64
	startedAt          time.Time
	elapsedMS          int64
	lastError          string
	latestProgress     *executeTest.TestProgressResponse
	lastResult         map[string]any
	lastUISafeResult   map[string]any
	activeHandle       remoteRunningHandle
	pendingAbort       bool
	stopReason         string
	graceDeadline      time.Time
	graceCancelCh      chan struct{}
	disconnectGraceSec int

	// Injectable dependencies for unit tests
	capsLoader    func() remote.CapabilityData
	runnerFactory func(req remoteRunRequest, comm chan executeTest.TestProgressResponse, input chan string) remoteRunningHandle
	tsmRouteFn    func(tsmName, path string) (bool, string)
	tsmAttnFn     func(tsmName string, attnNo int, attnVal float64) (bool, string)
	spectrumFn    func(saName string) (bool, string, string)
	screenshotFn  func(vsaName, profile string) (bool, string, string)
}

func newRemoteManager() *RemoteManager {
	m := &RemoteManager{
		staged:             remote.DefaultStagedParams(),
		state:              remote.StateIDLE,
		disconnectGraceSec: utils.Config.Remote.DisconnectGraceSec,
	}
	m.resetDefaultHooks()
	return m
}

func (m *RemoteManager) resetDefaultHooks() {
	m.capsLoader = remote.LoadCapabilityDataFromDB
	m.runnerFactory = func(req remoteRunRequest, comm chan executeTest.TestProgressResponse, input chan string) remoteRunningHandle {
		orch := executeTest.NewOrchestrator(
			[]string{req.Configuration},
			[]string{req.TestType},
			[]string{req.TestCategory},
			[]string{req.Remark},
			req.ExtraParams,
			comm,
			input,
		)
		orch.RemoteMode = true
		return &realOrchestratorHandle{orch: orch}
	}
	m.tsmRouteFn = func(tsmName, path string) (bool, string) {
		var tsm driver.TSM
		if !tsm.LoadDevice(tsmName) {
			return false, "Failed to load TSM device"
		}
		resp := tsm.SetDriverStatus(path)
		if !resp.Success {
			msg := resp.ErrorMessage
			if msg == "" {
				msg = "Failed to set TSM route"
			}
			return false, msg
		}
		return true, resp.Result["DriverPath"].String
	}
	m.tsmAttnFn = func(tsmName string, attnNo int, attnVal float64) (bool, string) {
		var tsm driver.TSM
		if !tsm.LoadDevice(tsmName) {
			return false, "Failed to load TSM device"
		}
		resp := tsm.SetAttn(attnNo, attnVal)
		if !resp.Success {
			msg := resp.ErrorMessage
			if msg == "" {
				msg = "Failed to set TSM attenuator"
			}
			return false, msg
		}
		return true, "TSM attenuator updated"
	}
	m.spectrumFn = func(saName string) (bool, string, string) {
		var dev driver.SA
		if !dev.LoadDevice(saName) {
			return false, "", "Unable to Load Device [Database Error]"
		}
		resp := dev.GetSpectrumDump()
		if !resp.Success {
			return false, "", resp.ErrorMessage
		}
		return true, resp.Result["SpectrumDump"].String, ""
	}
	m.screenshotFn = func(vsaName, profile string) (bool, string, string) {
		var dev driver.VSA
		if !dev.LoadDevice(vsaName) {
			return false, "", "Unable to Load Device [Database Error]"
		}
		resp := dev.GetScreenshot(profile)
		if !resp.Success {
			return false, "", resp.ErrorMessage
		}
		return true, resp.Result["Screenshot"].String, ""
	}
}

var coreRemote = newRemoteManager()

func GetCoreRemoteProgressSnapshot() (executeTest.TestProgressResponse, bool) {
	coreRemote.mu.Lock()
	defer coreRemote.mu.Unlock()
	if coreRemote.latestProgress == nil || (coreRemote.state != remote.StateRUNNING && coreRemote.state != remote.StatePROCESSING) {
		return executeTest.TestProgressResponse{}, false
	}
	return *coreRemote.latestProgress, true
}

func NotifyRemoteCapabilitiesChanged(reason string) {
	coreRemote.emitEvent(remote.EventCapabilitiesChanged, map[string]any{
		"reason": reason,
	})
}

func (m *RemoteManager) getCaps() remote.CapabilityData {
	if m.capsLoader != nil {
		return m.capsLoader()
	}
	return remote.LoadCapabilityDataFromDB()
}

func (m *RemoteManager) getUIPhaseLocked() string {
	switch m.state {
	case remote.StateRUNNING, remote.StatePROCESSING:
		return "RUNNING"
	case remote.StateCOMPLETED:
		return "RESULTS"
	case remote.StateFAILED:
		return "FAILED"
	default:
		if m.staged.Configuration != "" || m.staged.TestType != "" || m.staged.TSM != "" || m.staged.SA != "" || m.staged.VSA != "" {
			return "STAGED"
		}
		return "IDLE"
	}
}

func (m *RemoteManager) GetUIState() RemoteUIState {
	m.mu.Lock()
	defer m.mu.Unlock()

	graceRemaining := 0
	if !m.graceDeadline.IsZero() && (m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING) {
		rem := int(time.Until(m.graceDeadline).Seconds())
		if rem < 0 {
			rem = 0
		}
		// Round up partial second if still before deadline
		if time.Until(m.graceDeadline) > 0 && time.Until(m.graceDeadline) > time.Duration(rem)*time.Second {
			rem++
		}
		graceRemaining = rem
	}

	var elapsed int64 = m.elapsedMS
	if (m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING) && !m.startedAt.IsZero() {
		elapsed = time.Since(m.startedAt).Milliseconds()
	}

	var progressCopy *executeTest.TestProgressResponse
	if m.latestProgress != nil {
		cp := *m.latestProgress
		progressCopy = &cp
	}

	var lastResultCopy map[string]any
	if m.lastUISafeResult != nil {
		lastResultCopy = make(map[string]any, len(m.lastUISafeResult))
		for k, v := range m.lastUISafeResult {
			lastResultCopy[k] = v
		}
	}

	clientIP := ""
	connected := false
	if m.activeConn != nil {
		connected = true
		clientIP = m.activeConn.clientIP
	}

	return RemoteUIState{
		Connected:          connected,
		ClientIP:           clientIP,
		State:              m.state,
		ActiveAction:       m.activeAction,
		SessionID:          m.sessionID,
		TestID:             m.testID,
		Phase:              m.getUIPhaseLocked(),
		DisconnectGraceSec: utils.Config.Remote.DisconnectGraceSec,
		GraceRemainingSec:  graceRemaining,
		StagedParams:       m.staged,
		Progress:           progressCopy,
		LastResult:         lastResultCopy,
		LastError:          m.lastError,
		ElapsedMS:          elapsed,
	}
}

func (m *RemoteManager) emitEvent(eventName string, data any) {
	m.mu.Lock()
	sess := m.activeConn
	clientIP := ""
	if sess != nil {
		clientIP = sess.clientIP
	}
	m.mu.Unlock()

	auditLogInfo("remote event", "event", eventName, "client_ip", clientIP, "connected", sess != nil)

	if sess == nil || !sess.eventsEnabled {
		return
	}
	sess.enqueue(remote.NewEventEnvelope(eventName, data))
}

func (m *RemoteManager) cancelGraceTimerLocked() {
	if m.graceCancelCh != nil {
		close(m.graceCancelCh)
		m.graceCancelCh = nil
	}
	m.graceDeadline = time.Time{}
}

func (m *RemoteManager) startGraceTimerLocked(sessID string) {
	m.cancelGraceTimerLocked()
	graceSec := utils.Config.Remote.DisconnectGraceSec
	if graceSec <= 0 {
		m.triggerDisconnectAbortLocked("disconnect_timeout")
		return
	}
	cancelCh := make(chan struct{})
	m.graceCancelCh = cancelCh
	m.graceDeadline = time.Now().Add(time.Duration(graceSec) * time.Second)

	go func(targetSession string, ch chan struct{}, deadline time.Time) {
		ticker := time.NewTicker(1 * time.Second)
		defer ticker.Stop()
		NotifyServerStatusChanged()
		for {
			select {
			case <-ch:
				return
			case <-ticker.C:
				if time.Now().After(deadline) {
					m.mu.Lock()
					if m.sessionID == targetSession && m.activeConn == nil && m.state == remote.StateRUNNING {
						m.graceDeadline = time.Time{}
						m.graceCancelCh = nil
						m.triggerDisconnectAbortLocked("disconnect_timeout")
					}
					m.mu.Unlock()
					NotifyServerStatusChanged()
					return
				}
				NotifyServerStatusChanged()
			}
		}
	}(sessID, cancelCh, m.graceDeadline)
}

func (m *RemoteManager) triggerDisconnectAbortLocked(reason string) {
	if m.state != remote.StateRUNNING {
		return
	}
	m.state = remote.StatePROCESSING
	m.stopReason = reason
	if m.activeHandle != nil {
		handle := m.activeHandle
		go handle.Abort()
	} else {
		m.pendingAbort = true
	}
}

func (m *RemoteManager) buildRunSnapshotLocked(caps remote.CapabilityData) remote.RunSnapshot {
	elapsed := m.elapsedMS
	if (m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING) && !m.startedAt.IsZero() {
		elapsed = time.Since(m.startedAt).Milliseconds()
	}
	return remote.RunSnapshot{
		State:           m.state,
		ActiveAction:    m.activeAction,
		SessionID:       m.sessionID,
		TestID:          m.testID,
		CurrentTest:     m.currentTest,
		CurrentStep:     m.currentStep,
		ProgressPercent: m.progressPercent,
		ElapsedMS:       elapsed,
		LocalBusy:       IsLockedByLocal(),
		LastError:       m.lastError,
	}
}

func coreRemoteWS(c *gin.Context) {
	coreRemote.handleWS(c)
}

func (m *RemoteManager) handleWS(c *gin.Context) {
	cfg := utils.Config.Remote
	clientIP := remote.ExtractClientIP(c.Request.RemoteAddr)

	if !cfg.Enabled {
		auditLogWarn("remote WS rejected: remote disabled", "client_ip", clientIP)
		c.JSON(http.StatusForbidden, gin.H{
			"code":    "REMOTE_DISABLED",
			"message": "Remote control is disabled in host configuration",
			"error":   "remote control disabled",
		})
		return
	}

	if !remote.IsIPAllowed(clientIP, cfg.AllowedIPs) {
		auditLogWarn("remote WS rejected: IP not allowed", "client_ip", clientIP)
		c.JSON(http.StatusForbidden, gin.H{
			"code":    "IP_NOT_ALLOWED",
			"message": fmt.Sprintf("Client IP %s is not in remote.allowed_ips", clientIP),
			"error":   "client IP not allowed for remote control",
		})
		return
	}

	m.mu.Lock()
	if m.activeConn != nil {
		existingIP := m.activeConn.clientIP
		m.mu.Unlock()
		auditLogWarn("remote WS rejected: already connected", "client_ip", clientIP, "existing_ip", existingIP)
		c.JSON(http.StatusConflict, gin.H{
			"code":      "ALREADY_CONNECTED",
			"message":   fmt.Sprintf("Another remote controller is already connected from %s", existingIP),
			"error":     "another remote controller is already connected",
			"client_ip": existingIP,
		})
		return
	}

	conn, err := upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		m.mu.Unlock()
		auditLogWarn("remote WS upgrade failed", "client_ip", clientIP, "error", err)
		return
	}

	eventsEnabled := !strings.EqualFold(c.Query("events"), "false")
	m.connSeq++
	sess := &remoteConnSession{
		id:            m.connSeq,
		conn:          conn,
		clientIP:      clientIP,
		eventsEnabled: eventsEnabled,
		sendCh:        make(chan remote.Envelope, 64),
		done:          make(chan struct{}),
	}
	m.activeConn = sess
	// If CORE reconnected during grace countdown, cancel auto-stop timer
	m.cancelGraceTimerLocked()

	caps := m.getCaps()
	manifest := remote.BuildDescribeManifest(caps)
	connectedPayload := map[string]any{
		"protocol_version":  remote.ProtocolVersion,
		"software":          remote.SoftwareID,
		"software_version":  caps.SoftwareVersion,
		"satellite":         caps.Satellite,
		"system_name":       caps.SystemName,
		"test_phase":        caps.TestPhase,
		"capabilities_hash": manifest.CapabilitiesHash,
		"state":             m.state,
		"active_action":     m.activeAction,
		"session_id":        m.sessionID,
		"test_id":           m.testID,
		"local_busy":        IsLockedByLocal(),
		"params":            m.staged.ToMap(),
	}
	m.mu.Unlock()

	auditLogInfo("remote WS connected", "client_ip", clientIP, "events", eventsEnabled)

	// Start dedicated writer goroutine with 10s Ping keepalive
	var writerWG sync.WaitGroup
	writerWG.Add(1)
	go func() {
		defer writerWG.Done()
		pingTicker := time.NewTicker(remotePingPeriod)
		defer pingTicker.Stop()
		for {
			select {
			case <-sess.done:
				return
			case env := <-sess.sendCh:
				_ = conn.SetWriteDeadline(time.Now().Add(remoteWriteWait))
				if err := conn.WriteJSON(env); err != nil {
					auditLogWarn("remote WS write failed", "client_ip", clientIP, "error", err)
					sess.close()
					return
				}
			case <-pingTicker.C:
				_ = conn.SetWriteDeadline(time.Now().Add(remoteWriteWait))
				if err := conn.WriteControl(websocket.PingMessage, []byte("keepalive"), time.Now().Add(remoteWriteWait)); err != nil {
					auditLogWarn("remote WS ping failed", "client_ip", clientIP, "error", err)
					sess.close()
					return
				}
			}
		}
	}()

	if eventsEnabled {
		sess.enqueue(remote.NewEventEnvelope(remote.EventConnected, connectedPayload))
	}
	NotifyServerStatusChanged()

	_ = conn.SetReadDeadline(time.Now().Add(remotePongWait))
	conn.SetPongHandler(func(string) error {
		return conn.SetReadDeadline(time.Now().Add(remotePongWait))
	})

	defer func() {
		sess.close()
		writerWG.Wait()

		m.mu.Lock()
		isCurrent := m.activeConn == sess
		if isCurrent {
			m.activeConn = nil
			if m.state == remote.StateRUNNING {
				m.startGraceTimerLocked(m.sessionID)
			}
		}
		m.mu.Unlock()

		auditLogInfo("remote WS disconnected", "client_ip", clientIP)
		NotifyServerStatusChanged()
	}()

	for {
		_ = conn.SetReadDeadline(time.Now().Add(remotePongWait))
		msgType, rawBytes, err := conn.ReadMessage()
		if err != nil {
			return
		}
		if msgType != websocket.TextMessage && msgType != websocket.BinaryMessage {
			continue
		}
		resp := m.processIncomingMessage(clientIP, rawBytes)
		auditLogInfo("remote response", "client_ip", clientIP, "request_id", resp.RequestID, "type", resp.Type, "code", resp.Code, "ok", resp.OK != nil && *resp.OK)
		sess.enqueue(resp)
	}
}

func (m *RemoteManager) processIncomingMessage(clientIP string, raw []byte) remote.Envelope {
	var req remote.Envelope
	if err := json.Unmarshal(raw, &req); err != nil {
		return remote.NewResponseEnvelope("", "", false, remote.CodeInvalidPacket, "malformed JSON request", nil)
	}
	if req.Version != remote.ProtocolVersion {
		return remote.NewResponseEnvelope(req.RequestID, req.Type, false, remote.CodeInvalidPacket, fmt.Sprintf("unsupported protocol version %q", req.Version), nil)
	}
	if req.Kind != remote.KindRequest {
		return remote.NewResponseEnvelope(req.RequestID, req.Type, false, remote.CodeInvalidPacket, fmt.Sprintf("invalid packet kind %q, expected %q", req.Kind, remote.KindRequest), nil)
	}
	if strings.TrimSpace(req.RequestID) == "" {
		return remote.NewResponseEnvelope("", req.Type, false, remote.CodeInvalidPacket, "missing request_id", nil)
	}

	switch req.Type {
	case remote.TypeSet:
		auditLogInfo("remote request", "client_ip", clientIP, "request_id", req.RequestID, "type", req.Type)
		return m.handleSet(req)
	case remote.TypeRead:
		auditLogInfo("remote request", "client_ip", clientIP, "request_id", req.RequestID, "type", req.Type)
		return m.handleRead(req)
	case remote.TypeAction:
		auditLogInfo("remote request", "client_ip", clientIP, "request_id", req.RequestID, "type", req.Type, "action", req.Action)
		return m.handleAction(req)
	default:
		return remote.NewResponseEnvelope(req.RequestID, req.Type, false, remote.CodeInvalidPacket, fmt.Sprintf("unsupported request type %q", req.Type), nil)
	}
}

func (m *RemoteManager) handleSet(req remote.Envelope) remote.Envelope {
	caps := m.getCaps()

	m.mu.Lock()
	if m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING {
		st := m.state
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeSet, false, remote.CodeInvalidState, fmt.Sprintf("cannot modify parameters while remote state is %s", st), nil)
	}
	next, verr := remote.ValidateAndApplySet(m.staged, req.Params, caps)
	if verr != nil {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeSet, false, verr.Code, verr.Message, nil)
	}
	m.staged = next
	if m.state == remote.StateCOMPLETED || m.state == remote.StateFAILED {
		m.state = remote.StateIDLE
		m.elapsedMS = 0
		m.lastError = ""
		m.latestProgress = nil
	}
	paramsMap := m.staged.ToMap()
	m.mu.Unlock()

	NotifyServerStatusChanged()
	return remote.NewResponseEnvelope(req.RequestID, remote.TypeSet, true, remote.CodeOK, "Parameters updated", map[string]any{
		"params": paramsMap,
	})
}

func (m *RemoteManager) handleRead(req remote.Envelope) remote.Envelope {
	var keys []string
	if len(req.Params) > 0 && strings.TrimSpace(string(req.Params)) != "null" {
		if err := json.Unmarshal(req.Params, &keys); err != nil {
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeRead, false, remote.CodeInvalidPacket, "read params must be a JSON string array", nil)
		}
	}

	caps := m.getCaps()
	m.mu.Lock()
	runSnap := m.buildRunSnapshotLocked(caps)
	staged := m.staged
	m.mu.Unlock()

	data, verr := remote.BuildReadSnapshot(caps, staged, runSnap, keys)
	if verr != nil {
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeRead, false, verr.Code, verr.Message, nil)
	}
	return remote.NewResponseEnvelope(req.RequestID, remote.TypeRead, true, remote.CodeOK, "OK", data)
}

func (m *RemoteManager) handleAction(req remote.Envelope) remote.Envelope {
	if strings.TrimSpace(req.Action) == "" {
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidPacket, "missing action field", nil)
	}

	switch req.Action {
	case remote.ActionDescribe:
		caps := m.getCaps()
		manifest := remote.BuildDescribeManifest(caps)
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, "Capabilities described", manifest)

	case remote.ActionResetParams:
		return m.actionResetParams(req)

	case remote.ActionStartTest:
		return m.actionStartAsync(req, remote.ActionStartTest)

	case remote.ActionRFUplink:
		return m.actionStartAsync(req, remote.ActionRFUplink)

	case remote.ActionRemoveRFUplink:
		return m.actionStartAsync(req, remote.ActionRemoveRFUplink)

	case remote.ActionStopTest:
		return m.actionStopTest(req)

	case remote.ActionRouteTSM:
		return m.actionRouteTSM(req)

	case remote.ActionSetTSMAttn:
		return m.actionSetTSMAttn(req)

	case remote.ActionSpectrumDump:
		return m.actionSpectrumDump(req)

	case remote.ActionScreenshot:
		return m.actionScreenshot(req)

	case remote.ActionCheckData:
		return m.actionCheckData(req)

	default:
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeUnknownAction, fmt.Sprintf("unknown action %q", req.Action), nil)
	}
}

func (m *RemoteManager) applyOptionalActionArgs(base remote.StagedParams, rawArgs json.RawMessage, allowedKeys []string, caps remote.CapabilityData) (remote.StagedParams, *remote.ValidationError) {
	trimmed := strings.TrimSpace(string(rawArgs))
	if trimmed == "" || trimmed == "null" || trimmed == "{}" {
		return base, nil
	}
	var rawMap map[string]json.RawMessage
	if err := json.Unmarshal(rawArgs, &rawMap); err != nil || rawMap == nil {
		return base, &remote.ValidationError{Code: remote.CodeInvalidPacket, Message: "action args must be a JSON object"}
	}
	allowedSet := make(map[string]bool, len(allowedKeys))
	for _, k := range allowedKeys {
		allowedSet[k] = true
	}
	for k := range rawMap {
		if !allowedSet[k] {
			return base, &remote.ValidationError{Code: remote.CodeUnknownParam, Message: fmt.Sprintf("unknown action arg %q", k)}
		}
	}
	return remote.ValidateAndApplySet(base, rawArgs, caps)
}

func (m *RemoteManager) actionResetParams(req remote.Envelope) remote.Envelope {
	m.mu.Lock()
	if m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING {
		st := m.state
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidState, fmt.Sprintf("cannot reset_params while remote state is %s", st), nil)
	}
	m.staged = remote.DefaultStagedParams()
	if m.state == remote.StateCOMPLETED || m.state == remote.StateFAILED {
		m.state = remote.StateIDLE
	}
	m.elapsedMS = 0
	m.lastError = ""
	m.latestProgress = nil
	paramsMap := m.staged.ToMap()
	m.mu.Unlock()

	NotifyServerStatusChanged()
	return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, "Parameters reset to defaults", map[string]any{
		"params": paramsMap,
	})
}

func containsStr(slice []string, item string) bool {
	for _, s := range slice {
		if s == item {
			return true
		}
	}
	return false
}

func (m *RemoteManager) actionStartAsync(req remote.Envelope, actionName string) remote.Envelope {
	caps := m.getCaps()

	m.mu.Lock()
	if m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING {
		st := m.state
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidState, fmt.Sprintf("cannot execute %s while state is %s", actionName, st), nil)
	}

	var allowedArgs []string
	switch actionName {
	case remote.ActionStartTest:
		allowedArgs = []string{"configuration", "test_type", "test_category", "remark", "power"}
	case remote.ActionRFUplink:
		allowedArgs = []string{"configuration", "power", "doppler", "fast_uplink"}
	case remote.ActionRemoveRFUplink:
		allowedArgs = []string{"configuration"}
	}

	candidate, verr := m.applyOptionalActionArgs(m.staged, req.Args, allowedArgs, caps)
	if verr != nil {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, verr.Code, verr.Message, nil)
	}

	if candidate.Configuration == "" {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "configuration must be set before starting", nil)
	}

	var runTestType, runTestCategory, runRemark string
	extraParams := map[string]any{}

	switch actionName {
	case remote.ActionStartTest:
		if candidate.TestType == "" {
			m.mu.Unlock()
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "test_type must be set before start_test", nil)
		}
		if len(caps.TestsByConfig) > 0 && !containsStr(caps.TestsByConfig[candidate.Configuration], candidate.TestType) {
			m.mu.Unlock()
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, fmt.Sprintf("test_type %q is not configured for %q", candidate.TestType, candidate.Configuration), nil)
		}
		if allowedCats, explicit := caps.HasExplicitCategories(candidate.Configuration, candidate.TestType); explicit {
			if len(allowedCats) > 0 && !containsStr(allowedCats, candidate.TestCategory) {
				m.mu.Unlock()
				return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, fmt.Sprintf("test_category %q is not valid for (%q, %q)", candidate.TestCategory, candidate.Configuration, candidate.TestType), nil)
			}
			if len(allowedCats) == 0 && candidate.TestCategory != "" {
				m.mu.Unlock()
				return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, fmt.Sprintf("test_type %q under %q does not accept test_category %q", candidate.TestType, candidate.Configuration, candidate.TestCategory), nil)
			}
		}
		runTestType = candidate.TestType
		runTestCategory = candidate.TestCategory
		runRemark = candidate.Remark
		extraParams["NominalPower"] = candidate.Power

	case remote.ActionRFUplink:
		if len(caps.UplinkConfigs) > 0 && !containsStr(caps.UplinkConfigs, candidate.Configuration) {
			m.mu.Unlock()
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, fmt.Sprintf("configuration %q does not support RFUplink", candidate.Configuration), nil)
		}
		runTestType = "RFUplink"
		switch {
		case candidate.FastUplink && candidate.Doppler:
			runTestCategory = "Fast-Doppler"
		case candidate.FastUplink:
			runTestCategory = "Fast"
		case candidate.Doppler:
			runTestCategory = "Full-Doppler"
		default:
			runTestCategory = "Full"
		}
		runRemark = candidate.Remark
		if runRemark == "" {
			runRemark = "Triggered via CORE"
		}
		extraParams["NominalPower"] = candidate.Power

	case remote.ActionRemoveRFUplink:
		if len(caps.UplinkConfigs) > 0 && !containsStr(caps.UplinkConfigs, candidate.Configuration) {
			m.mu.Unlock()
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, fmt.Sprintf("configuration %q does not support RFUplinkRemoval", candidate.Configuration), nil)
		}
		runTestType = "RFUplinkRemoval"
		runTestCategory = ""
		runRemark = candidate.Remark
		if runRemark == "" {
			runRemark = "Triggered via CORE"
		}
	}

	m.sessionSeq++
	sessID := fmt.Sprintf("REM-%d-%d", m.sessionSeq, time.Now().Unix())

	if !TryLockRemoteOperation(actionName, sessID) {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeBusy, "another operation is currently in progress", nil)
	}

	m.staged = candidate
	now := time.Now()
	startedAt := now.UTC().Format(time.RFC3339)
	m.state = remote.StateRUNNING
	m.activeAction = actionName
	m.sessionID = sessID
	m.currentTest = runTestType
	m.currentStep = "Initializing"
	m.progressPercent = 0
	m.startedAt = now
	m.elapsedMS = 0
	m.lastError = ""
	m.latestProgress = nil
	m.lastResult = nil
	m.lastUISafeResult = nil
	m.pendingAbort = false
	m.stopReason = ""
	m.activeHandle = nil

	commCh := make(chan executeTest.TestProgressResponse, 100)
	inputCh := make(chan string, 10)
	handle := m.runnerFactory(remoteRunRequest{
		Configuration: candidate.Configuration,
		TestType:      runTestType,
		TestCategory:  runTestCategory,
		Remark:        runRemark,
		ExtraParams:   extraParams,
	}, commCh, inputCh)
	m.activeHandle = handle
	if m.pendingAbort {
		m.pendingAbort = false
		go handle.Abort()
	}
	m.mu.Unlock()

	startedData := map[string]any{
		"session_id":    sessID,
		"active_action": actionName,
		"configuration": candidate.Configuration,
		"test_type":     runTestType,
		"test_category": runTestCategory,
		"state":         remote.StateRUNNING,
		"started_at":    startedAt,
	}

	NotifyServerStatusChanged()
	go m.runAsyncSession(sessID, actionName, candidate.Configuration, runTestType, runTestCategory, runRemark, now, handle, commCh)
	m.emitEvent(remote.EventTestStarted, startedData)

	return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, fmt.Sprintf("%s started", actionName), startedData)
}

func computeProgressPercent(p executeTest.SingleTestProgress) float64 {
	total := len(p.MeasurementSteps)
	if total == 0 {
		switch strings.ToLower(p.CurrentStep) {
		case "dbvalidation":
			return 5
		case "instrumentcheck":
			return 15
		case "pretesttm":
			return 25
		case "measurement":
			return 50
		case "posttesttm":
			return 85
		case "reportgeneration":
			return 95
		case "completed", "rollback":
			return 100
		default:
			return 0
		}
	}
	done := 0
	for _, st := range p.MeasurementStatus {
		if st != "" && !strings.EqualFold(st, "Running") && !strings.EqualFold(st, "Pending") {
			done++
		}
	}
	pct := 20.0 + (float64(done)/float64(total))*75.0
	if strings.EqualFold(p.CurrentStep, "Completed") {
		return 100.0
	}
	if pct > 98.0 {
		pct = 98.0
	}
	return pct
}

func (m *RemoteManager) runAsyncSession(
	sessID, actionName, cfg, testType, testCategory, remark string,
	startedAt time.Time,
	handle remoteRunningHandle,
	commCh chan executeTest.TestProgressResponse,
) {
	var lastUpdate *executeTest.TestProgressResponse
	var progressFailedMsg string
	drainDone := make(chan struct{})

	go func() {
		defer close(drainDone)
		for update := range commCh {
			cp := update
			lastUpdate = &cp
			broadcastToMonitors(update)

			if update.Progress.ErrorMessage != "" {
				progressFailedMsg = update.Progress.ErrorMessage
			} else if !update.OK && update.Message != "" {
				progressFailedMsg = update.Message
			}

			pct := computeProgressPercent(update.Progress)
			m.mu.Lock()
			if m.sessionID == sessID {
				m.latestProgress = &cp
				m.currentStep = update.Progress.CurrentStep
				m.progressPercent = pct
				m.elapsedMS = time.Since(startedAt).Milliseconds()
			}
			m.mu.Unlock()

			NotifyServerStatusChanged()
			m.emitEvent(remote.EventTestProgress, map[string]any{
				"session_id":         sessID,
				"configuration":      cfg,
				"test_type":          testType,
				"test_category":      testCategory,
				"current_step":       update.Progress.CurrentStep,
				"progress_percent":   pct,
				"measurement_steps":  update.Progress.MeasurementSteps,
				"measurement_status": update.Progress.MeasurementStatus,
				"error_message":      update.Progress.ErrorMessage,
			})
		}
	}()

	handle.RunTests()
	<-drainDone

	elapsed := time.Since(startedAt).Milliseconds()
	errMsg := handle.GetLastError()

	var isFailure bool
	var stopReason string
	m.mu.Lock()
	stopReason = m.stopReason
	m.mu.Unlock()

	if stopReason != "" {
		isFailure = true
		if errMsg == "" {
			errMsg = fmt.Sprintf("operation aborted (%s)", stopReason)
		}
	} else if errMsg != "" {
		isFailure = true
	} else if lastUpdate != nil {
		if !lastUpdate.OK && lastUpdate.Message != "" {
			isFailure = true
			errMsg = lastUpdate.Message
		} else if progressFailedMsg != "" {
			isFailure = true
			errMsg = progressFailedMsg
		} else if len(lastUpdate.TestStatus) > 0 {
			for _, ts := range lastUpdate.TestStatus {
				if strings.Contains(strings.ToLower(ts.TestStatus), "fail") || strings.Contains(strings.ToLower(ts.TestStatus), "abort") {
					isFailure = true
					if errMsg == "" {
						errMsg = fmt.Sprintf("test %s %s", ts.TestType, ts.TestStatus)
					}
				}
			}
		}
	}

	var testID int64
	var summaryData map[string]any
	if res, err := resultsDB.GetLatestResultForTest(cfg, testType, testCategory); err == nil {
		testID = res.TestID
		summaryData = buildResultSummaryMap(sessID, actionName, elapsed, res)
	}

	if isFailure {
		if errMsg == "" {
			errMsg = "test execution failed"
		}
		m.mu.Lock()
		m.cancelGraceTimerLocked()
		m.activeHandle = nil
		m.pendingAbort = false
		m.state = remote.StateFAILED
		m.lastError = errMsg
		m.testID = testID
		m.elapsedMS = elapsed
		if summaryData != nil {
			m.lastResult = summaryData
			m.lastUISafeResult = sanitizeResultForUI(summaryData)
		}
		m.mu.Unlock()

		UnlockRemoteOperation(sessID)
		NotifyServerStatusChanged()
		m.emitEvent(remote.EventTestFailed, map[string]any{
			"session_id":    sessID,
			"test_id":       testID,
			"active_action": actionName,
			"configuration": cfg,
			"test_type":     testType,
			"test_category": testCategory,
			"error":         errMsg,
		})
		return
	}

	if summaryData == nil {
		summaryData = buildFallbackSummaryMap(sessID, actionName, cfg, testType, testCategory, remark, elapsed, lastUpdate)
	}

	m.mu.Lock()
	m.cancelGraceTimerLocked()
	m.activeHandle = nil
	m.pendingAbort = false
	m.state = remote.StateCOMPLETED
	m.testID = testID
	m.lastError = ""
	m.elapsedMS = elapsed
	m.progressPercent = 100
	m.currentStep = "Completed"
	m.lastResult = summaryData
	m.lastUISafeResult = sanitizeResultForUI(summaryData)
	m.mu.Unlock()

	UnlockRemoteOperation(sessID)
	NotifyServerStatusChanged()
	m.emitEvent(remote.EventResultsReady, summaryData)
}

func (m *RemoteManager) actionStopTest(req remote.Envelope) remote.Envelope {
	m.mu.Lock()
	if m.state != remote.StateRUNNING {
		st := m.state
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidState, fmt.Sprintf("stop_test is only permitted when state is RUNNING (current: %s)", st), nil)
	}
	m.state = remote.StatePROCESSING
	m.stopReason = "remote_stop"
	handle := m.activeHandle
	if handle == nil {
		m.pendingAbort = true
	}
	data := map[string]any{
		"session_id":    m.sessionID,
		"active_action": m.activeAction,
		"state":         remote.StatePROCESSING,
	}
	m.mu.Unlock()

	if handle != nil {
		go handle.Abort()
	}
	NotifyServerStatusChanged()
	return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, "Stop initiated", data)
}

func (m *RemoteManager) actionRouteTSM(req remote.Envelope) remote.Envelope {
	caps := m.getCaps()

	m.mu.Lock()
	if m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING {
		st := m.state
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidState, fmt.Sprintf("cannot route_tsm while remote state is %s", st), nil)
	}
	candidate, verr := m.applyOptionalActionArgs(m.staged, req.Args, []string{"tsm", "tsm_path"}, caps)
	if verr != nil {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, verr.Code, verr.Message, nil)
	}
	if candidate.TSM == "" || strings.TrimSpace(candidate.TSMPath) == "" {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "tsm and tsm_path must be set before route_tsm", nil)
	}
	m.sessionSeq++
	sessID := fmt.Sprintf("TSM-%d-%d", m.sessionSeq, time.Now().Unix())
	if !TryLockRemoteOperation(remote.ActionRouteTSM, sessID) {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeBusy, "another operation is currently in progress", nil)
	}
	m.staged = candidate
	m.mu.Unlock()
	defer UnlockRemoteOperation(sessID)

	ok, msg := m.tsmRouteFn(candidate.TSM, candidate.TSMPath)
	if !ok {
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInternalError, msg, map[string]any{
			"tsm":            candidate.TSM,
			"tsm_path":       candidate.TSMPath,
			"status":         "FAILED",
			"driver_message": msg,
		})
	}
	res := map[string]any{
		"tsm":            candidate.TSM,
		"tsm_path":       candidate.TSMPath,
		"status":         "OK",
		"driver_message": msg,
	}
	m.mu.Lock()
	m.activeAction = remote.ActionRouteTSM
	m.lastResult = res
	m.lastUISafeResult = sanitizeResultForUI(res)
	m.mu.Unlock()
	NotifyServerStatusChanged()
	return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, "TSM routed successfully", res)
}

func (m *RemoteManager) actionSetTSMAttn(req remote.Envelope) remote.Envelope {
	caps := m.getCaps()

	m.mu.Lock()
	if m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING {
		st := m.state
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidState, fmt.Sprintf("cannot set_tsm_attn while remote state is %s", st), nil)
	}
	candidate, verr := m.applyOptionalActionArgs(m.staged, req.Args, []string{"tsm", "attn_no", "attn_value"}, caps)
	if verr != nil {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, verr.Code, verr.Message, nil)
	}
	if candidate.TSM == "" {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "tsm must be set before set_tsm_attn", nil)
	}
	m.sessionSeq++
	sessID := fmt.Sprintf("ATTN-%d-%d", m.sessionSeq, time.Now().Unix())
	if !TryLockRemoteOperation(remote.ActionSetTSMAttn, sessID) {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeBusy, "another operation is currently in progress", nil)
	}
	m.staged = candidate
	m.mu.Unlock()
	defer UnlockRemoteOperation(sessID)

	ok, msg := m.tsmAttnFn(candidate.TSM, candidate.AttnNo, candidate.AttnValue)
	if !ok {
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInternalError, msg, map[string]any{
			"tsm":            candidate.TSM,
			"attn_no":        candidate.AttnNo,
			"attn_value":     candidate.AttnValue,
			"status":         "FAILED",
			"driver_message": msg,
		})
	}
	res := map[string]any{
		"tsm":            candidate.TSM,
		"attn_no":        candidate.AttnNo,
		"attn_value":     candidate.AttnValue,
		"status":         "OK",
		"driver_message": msg,
	}
	m.mu.Lock()
	m.activeAction = remote.ActionSetTSMAttn
	m.lastResult = res
	m.lastUISafeResult = sanitizeResultForUI(res)
	m.mu.Unlock()
	NotifyServerStatusChanged()
	return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, "TSM attenuator set successfully", res)
}

func (m *RemoteManager) actionSpectrumDump(req remote.Envelope) remote.Envelope {
	caps := m.getCaps()

	m.mu.Lock()
	if m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING {
		st := m.state
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidState, fmt.Sprintf("cannot spectrum_dump while remote state is %s", st), nil)
	}
	candidate, verr := m.applyOptionalActionArgs(m.staged, req.Args, []string{"sa"}, caps)
	if verr != nil {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, verr.Code, verr.Message, nil)
	}
	if candidate.SA == "" {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "sa must be set before spectrum_dump", nil)
	}
	m.sessionSeq++
	sessID := fmt.Sprintf("SA-%d-%d", m.sessionSeq, time.Now().Unix())
	if !TryLockRemoteOperation(remote.ActionSpectrumDump, sessID) {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeBusy, "another operation is currently in progress", nil)
	}
	m.staged = candidate
	m.mu.Unlock()
	defer UnlockRemoteOperation(sessID)

	ok, b64, errMsg := m.spectrumFn(candidate.SA)
	if !ok {
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInternalError, errMsg, nil)
	}
	res := map[string]any{
		"sa":           candidate.SA,
		"format":       "png",
		"encoding":     "base64",
		"image_base64": b64,
	}
	m.mu.Lock()
	m.activeAction = remote.ActionSpectrumDump
	m.lastResult = res
	m.lastUISafeResult = sanitizeResultForUI(res)
	m.mu.Unlock()
	NotifyServerStatusChanged()
	return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, "Spectrum dump captured", res)
}

func (m *RemoteManager) actionScreenshot(req remote.Envelope) remote.Envelope {
	caps := m.getCaps()

	m.mu.Lock()
	if m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING {
		st := m.state
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidState, fmt.Sprintf("cannot screenshot while remote state is %s", st), nil)
	}
	candidate, verr := m.applyOptionalActionArgs(m.staged, req.Args, []string{"vsa", "profile"}, caps)
	if verr != nil {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, verr.Code, verr.Message, nil)
	}
	if candidate.VSA == "" {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "vsa must be set before screenshot", nil)
	}
	m.sessionSeq++
	sessID := fmt.Sprintf("VSA-%d-%d", m.sessionSeq, time.Now().Unix())
	if !TryLockRemoteOperation(remote.ActionScreenshot, sessID) {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeBusy, "another operation is currently in progress", nil)
	}
	m.staged = candidate
	m.mu.Unlock()
	defer UnlockRemoteOperation(sessID)

	ok, b64, errMsg := m.screenshotFn(candidate.VSA, candidate.Profile)
	if !ok {
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInternalError, errMsg, nil)
	}
	res := map[string]any{
		"vsa":          candidate.VSA,
		"profile":      candidate.Profile,
		"format":       "png",
		"encoding":     "base64",
		"image_base64": b64,
	}
	m.mu.Lock()
	m.activeAction = remote.ActionScreenshot
	m.lastResult = res
	m.lastUISafeResult = sanitizeResultForUI(res)
	m.mu.Unlock()
	NotifyServerStatusChanged()
	return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, "VSA screenshot captured", res)
}

func (m *RemoteManager) actionCheckData(req remote.Envelope) remote.Envelope {
	m.mu.Lock()
	if m.state == remote.StateRUNNING || m.state == remote.StatePROCESSING {
		m.mu.Unlock()
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInProgress, "operation is still running/processing", nil)
	}
	lastRes := m.lastResult
	lastSessID := m.sessionID
	lastAction := m.activeAction
	lastElapsed := m.elapsedMS
	m.mu.Unlock()

	var args struct {
		TestID        *int64  `json:"test_id"`
		Configuration *string `json:"configuration"`
		TestType      *string `json:"test_type"`
		TestCategory  *string `json:"test_category"`
	}
	if trimmed := strings.TrimSpace(string(req.Args)); trimmed != "" && trimmed != "null" && trimmed != "{}" {
		var rawMap map[string]json.RawMessage
		if err := json.Unmarshal(req.Args, &rawMap); err != nil || rawMap == nil {
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidPacket, "check_data args must be a JSON object", nil)
		}
		for k := range rawMap {
			if k != "test_id" && k != "configuration" && k != "test_type" && k != "test_category" {
				return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeUnknownParam, fmt.Sprintf("unknown check_data arg %q", k), nil)
			}
		}
		if err := json.Unmarshal(req.Args, &args); err != nil {
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "invalid check_data argument types", nil)
		}
		if args.TestID != nil && *args.TestID < 1 {
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "test_id must be >= 1", nil)
		}
	}

	if args.TestID != nil {
		res, err := resultsDB.GetResultByID(*args.TestID)
		if err != nil {
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeNotFound, fmt.Sprintf("no result found for test_id %d", *args.TestID), nil)
		}
		summary := buildResultSummaryMap("", "", 0, res)
		msg, _ := summary["summary"].(string)
		if msg == "" {
			msg = "Result retrieved"
		}
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, msg, summary)
	}

	if args.Configuration != nil || args.TestType != nil {
		if args.Configuration == nil || *args.Configuration == "" || args.TestType == nil || *args.TestType == "" {
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeInvalidParam, "both configuration and test_type must be specified together", nil)
		}
		cat := ""
		if args.TestCategory != nil {
			cat = *args.TestCategory
		}
		res, err := resultsDB.GetLatestResultForTest(*args.Configuration, *args.TestType, cat)
		if err != nil {
			return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeNotFound, "no matching test result found", nil)
		}
		summary := buildResultSummaryMap("", "", 0, res)
		msg, _ := summary["summary"].(string)
		if msg == "" {
			msg = "Result retrieved"
		}
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, msg, summary)
	}

	if lastRes != nil {
		msg, _ := lastRes["summary"].(string)
		if msg == "" {
			msg = "Latest remote result retrieved"
		}
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, msg, lastRes)
	}

	if res, err := resultsDB.GetLatestResult(); err == nil {
		summary := buildResultSummaryMap(lastSessID, lastAction, lastElapsed, res)
		msg, _ := summary["summary"].(string)
		if msg == "" {
			msg = "Latest result retrieved"
		}
		return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, true, remote.CodeOK, msg, summary)
	}

	return remote.NewResponseEnvelope(req.RequestID, remote.TypeAction, false, remote.CodeNotFound, "no completed remote result available", nil)
}

func sanitizeResultForUI(in map[string]any) map[string]any {
	if in == nil {
		return nil
	}
	out := make(map[string]any, len(in))
	for k, v := range in {
		if k == "image_base64" {
			out["has_image"] = true
			continue
		}
		out[k] = v
	}
	return out
}

func buildResultSummaryMap(sessID, actionName string, elapsedMS int64, res resultsDB.Result) map[string]any {
	tables := []map[string]any{}
	preReqTM := []map[string]string{}
	logTM := []map[string]string{}
	testInfo := []map[string]string{}
	warnings := 0
	errorsCount := 0
	reportOK := true
	remark := res.Remark.String

	if rep, err := resultsDB.ParseResultReport(res); err == nil {
		reportOK = rep.OK
		if rep.Remarks != "" {
			remark = rep.Remarks
		}
		keys := rep.Order
		if len(keys) == 0 {
			for k := range rep.Results {
				keys = append(keys, k)
			}
		}
		for _, tableName := range keys {
			tbl, exists := rep.Results[tableName]
			if !exists {
				continue
			}
			rowsOut := make([][]map[string]any, 0, len(tbl.Data))
			for _, row := range tbl.Data {
				rowOut := make([]map[string]any, 0, len(row))
				for _, cell := range row {
					if cell.Error {
						errorsCount++
					}
					if cell.Warning {
						warnings++
					}
					rowOut = append(rowOut, map[string]any{
						"value":   cell.Value,
						"error":   cell.Error,
						"warning": cell.Warning,
						"success": cell.Success,
					})
				}
				rowsOut = append(rowsOut, rowOut)
			}
			tables = append(tables, map[string]any{
				"name":   tableName,
				"header": tbl.Header,
				"rows":   rowsOut,
			})
		}
		for _, tm := range rep.PreReqTM {
			preReqTM = append(preReqTM, map[string]string{"mnemonic": tm.Mnemonic, "value": tm.Value})
		}
		for _, tm := range rep.LogTM {
			logTM = append(logTM, map[string]string{"mnemonic": tm.Mnemonic, "value": tm.Value})
		}
		for _, info := range rep.TestInformation {
			testInfo = append(testInfo, map[string]string{"parameter": info.Parameter, "value": info.Value})
		}
	}

	status := "OK"
	if !reportOK || errorsCount > 0 {
		status = "ERROR"
	} else if warnings > 0 {
		status = "WARNING"
	}
	summaryStr := fmt.Sprintf("%s (%d warnings, %d errors)", status, warnings, errorsCount)

	return map[string]any{
		"session_id":    sessID,
		"test_id":       res.TestID,
		"active_action": actionName,
		"configuration": res.ConfigName,
		"test_type":     res.TestType,
		"test_category": res.TestCategory.String,
		"status":        status,
		"summary":       summaryStr,
		"warnings":      warnings,
		"errors":        errorsCount,
		"remark":        remark,
		"date":          res.Date,
		"time":          res.Time,
		"tables":        tables,
		"pre_req_tm":    preReqTM,
		"log_tm":        logTM,
		"test_info":     testInfo,
		"pdf_path":      res.FilePath,
		"csv_path":      res.CSVFilePath.String,
		"duration_ms":   elapsedMS,
	}
}

func buildFallbackSummaryMap(
	sessID, actionName, cfg, testType, testCategory, remark string,
	elapsedMS int64,
	lastUpdate *executeTest.TestProgressResponse,
) map[string]any {
	tables := []map[string]any{}
	warnings := 0
	errorsCount := 0
	if lastUpdate != nil {
		for _, tr := range lastUpdate.Summary {
			for idx, name := range tr.Name {
				if idx >= len(tr.Result) {
					continue
				}
				tbl := tr.Result[idx]
				rowsOut := make([][]map[string]any, 0, len(tbl.Data))
				for _, row := range tbl.Data {
					rowOut := make([]map[string]any, 0, len(row))
					for _, cell := range row {
						if cell.Error {
							errorsCount++
						}
						if cell.Warning {
							warnings++
						}
						rowOut = append(rowOut, map[string]any{
							"value":   cell.Value,
							"error":   cell.Error,
							"warning": cell.Warning,
							"success": cell.Success,
						})
					}
					rowsOut = append(rowsOut, rowOut)
				}
				tables = append(tables, map[string]any{
					"name":   name,
					"header": tbl.Header,
					"rows":   rowsOut,
				})
			}
		}
	}
	status := "OK"
	if errorsCount > 0 {
		status = "ERROR"
	} else if warnings > 0 {
		status = "WARNING"
	}
	return map[string]any{
		"session_id":    sessID,
		"test_id":       int64(0),
		"active_action": actionName,
		"configuration": cfg,
		"test_type":     testType,
		"test_category": testCategory,
		"status":        status,
		"summary":       fmt.Sprintf("%s (%d warnings, %d errors)", status, warnings, errorsCount),
		"warnings":      warnings,
		"errors":        errorsCount,
		"remark":        remark,
		"tables":        tables,
		"pre_req_tm":    []map[string]string{},
		"log_tm":        []map[string]string{},
		"test_info":     []map[string]string{},
		"pdf_path":      "",
		"csv_path":      "",
		"duration_ms":   elapsedMS,
	}
}

