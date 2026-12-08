package server

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"prismServer/executeTest"
	"prismServer/remote"
	"prismServer/utils"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

type fakeRemoteRunner struct {
	req      remoteRunRequest
	comm     chan executeTest.TestProgressResponse
	stopCh   chan struct{}
	stopOnce sync.Once
	mode     string // "pass", "fail", "wait_abort"
	aborted  bool
	lastErr  string
	mu       sync.Mutex
}

func (f *fakeRemoteRunner) RunTests() {
	defer close(f.comm)
	prog := executeTest.SingleTestProgress{
		TestName:          f.req.TestType,
		TestCategory:      f.req.TestCategory,
		Configuration:     f.req.Configuration,
		CurrentStep:       "Measurement",
		MeasurementSteps:  []string{"Step 1", "Step 2"},
		MeasurementValues: []string{"1.2", ""},
		MeasurementStatus: []string{"Success", "Running"},
	}
	f.comm <- executeTest.TestProgressResponse{
		TestStatus: []executeTest.TestStatus{{TestType: f.req.TestType, TestCategory: f.req.TestCategory, Config: f.req.Configuration, TestStatus: "InProgress"}},
		Progress:   prog,
		OK:         true,
	}

	switch f.mode {
	case "wait_abort":
		select {
		case <-f.stopCh:
			f.mu.Lock()
			f.aborted = true
			f.lastErr = "aborted cleanly"
			f.mu.Unlock()
			prog.CurrentStep = "Completed"
			prog.ErrorMessage = "aborted cleanly"
			f.comm <- executeTest.TestProgressResponse{
				TestStatus: []executeTest.TestStatus{{TestType: f.req.TestType, TestCategory: f.req.TestCategory, Config: f.req.Configuration, TestStatus: "Aborted"}},
				Progress:   prog,
				OK:         false,
				Message:    "aborted cleanly",
			}
		case <-time.After(5 * time.Second):
		}
	case "fail":
		f.mu.Lock()
		f.lastErr = "simulated measurement error"
		f.mu.Unlock()
		prog.ErrorMessage = "simulated measurement error"
		f.comm <- executeTest.TestProgressResponse{
			TestStatus: []executeTest.TestStatus{{TestType: f.req.TestType, TestCategory: f.req.TestCategory, Config: f.req.Configuration, TestStatus: "Failure"}},
			Progress:   prog,
			OK:         false,
			Message:    "simulated measurement error",
		}
	default:
		prog.CurrentStep = "Completed"
		prog.MeasurementValues = []string{"1.2", "3.4"}
		prog.MeasurementStatus = []string{"Success", "Success"}
		f.comm <- executeTest.TestProgressResponse{
			TestStatus: []executeTest.TestStatus{{TestType: f.req.TestType, TestCategory: f.req.TestCategory, Config: f.req.Configuration, TestStatus: "Success"}},
			Progress:   prog,
			OK:         true,
		}
	}
}

func (f *fakeRemoteRunner) Abort() {
	f.stopOnce.Do(func() {
		close(f.stopCh)
	})
}

func (f *fakeRemoteRunner) GetLastError() string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.lastErr
}

func setupTestRemoteEnv(t *testing.T, runMode string) (*httptest.Server, func()) {
	t.Helper()
	origRemoteCfg := utils.Config.Remote
	utils.Config.Remote = utils.DefaultRemoteConfig()
	utils.Config.SatelliteName = "TestSat"
	utils.Config.SystemName = "PRISM-Test"

	UnlockOperation()
	coreRemote = newRemoteManager()
	coreRemote.capsLoader = func() remote.CapabilityData {
		return remote.CapabilityData{
			Satellite:       "TestSat",
			SystemName:      "PRISM-Test",
			TestPhase:       "TVAC",
			SoftwareVersion: "v1.0.0-test",
			Configurations:  []string{"CfgTx", "CfgRx"},
			ConfigTypes:     map[string]string{"CfgTx": "Tx", "CfgRx": "Rx"},
			UplinkConfigs:   []string{"CfgRx"},
			TSMs:            []string{"TSM1"},
			SAs:             []string{"SA1"},
			VSAs:            []string{"VSA1"},
			AllTestTypes:    []string{"Gain", "Harmonics"},
			TestsByConfig: map[string][]string{
				"CfgTx": {"Harmonics"},
				"CfgRx": {"Gain"},
			},
			CategoriesByTest: map[string][]string{
				"Gain": {"High"},
			},
			CategoriesByConfigTest: map[string]map[string][]string{
				"CfgTx": {"Harmonics": {}},
				"CfgRx": {"Gain": {"High"}},
			},
		}
	}
	coreRemote.runnerFactory = func(req remoteRunRequest, comm chan executeTest.TestProgressResponse, input chan string) remoteRunningHandle {
		return &fakeRemoteRunner{
			req:    req,
			comm:   comm,
			stopCh: make(chan struct{}),
			mode:   runMode,
		}
	}
	coreRemote.tsmRouteFn = func(tsmName, path string) (bool, string) {
		return true, "Routed " + tsmName + " -> " + path
	}
	coreRemote.tsmAttnFn = func(tsmName string, attnNo int, attnVal float64) (bool, string) {
		return true, "Attn set"
	}
	coreRemote.spectrumFn = func(saName string) (bool, string, string) {
		return true, "QUJD", ""
	}
	coreRemote.screenshotFn = func(vsaName, profile string) (bool, string, string) {
		return true, "WFla", ""
	}

	srv := httptest.NewServer(GetRouter())
	cleanup := func() {
		srv.Close()
		UnlockOperation()
		coreRemote = newRemoteManager()
		utils.Config.Remote = origRemoteCfg
	}
	return srv, cleanup
}

func wsURL(srv *httptest.Server, path string) string {
	return "ws" + strings.TrimPrefix(srv.URL, "http") + path
}

func dialRemoteWS(t *testing.T, srv *httptest.Server, query string) *websocket.Conn {
	t.Helper()
	conn, resp, err := websocket.DefaultDialer.Dial(wsURL(srv, "/ws/remote"+query), nil)
	if err != nil {
		var body []byte
		if resp != nil && resp.Body != nil {
			body, _ = io.ReadAll(resp.Body)
		}
		t.Fatalf("failed WS dial: %v (body=%s)", err, string(body))
	}
	return conn
}

func readEnvelope(t *testing.T, conn *websocket.Conn) remote.Envelope {
	t.Helper()
	_ = conn.SetReadDeadline(time.Now().Add(3 * time.Second))
	var env remote.Envelope
	if err := conn.ReadJSON(&env); err != nil {
		t.Fatalf("failed reading envelope: %v", err)
	}
	return env
}

func waitForResponse(t *testing.T, conn *websocket.Conn, reqID string) (remote.Envelope, []remote.Envelope) {
	t.Helper()
	var events []remote.Envelope
	for {
		env := readEnvelope(t, conn)
		if env.Kind == remote.KindEvent {
			events = append(events, env)
			continue
		}
		if env.Kind == remote.KindResponse && env.RequestID == reqID {
			return env, events
		}
	}
}

func TestUpgradeRejectionsAndAlreadyConnected(t *testing.T) {
	srv, cleanup := setupTestRemoteEnv(t, "pass")
	defer cleanup()

	// 1. Disabled -> 403 REMOTE_DISABLED
	utils.Config.Remote.Enabled = false
	_, resp, err := websocket.DefaultDialer.Dial(wsURL(srv, "/ws/remote"), nil)
	if err == nil || resp == nil || resp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 when disabled, got err=%v resp=%v", err, resp)
	}
	var payload map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&payload)
	if payload["code"] != "REMOTE_DISABLED" {
		t.Fatalf("expected REMOTE_DISABLED code, got %v", payload)
	}

	// 2. IP not allowed -> 403 IP_NOT_ALLOWED
	utils.Config.Remote.Enabled = true
	utils.Config.Remote.AllowedIPs = []string{"10.99.99.99"}
	_, resp, err = websocket.DefaultDialer.Dial(wsURL(srv, "/ws/remote"), nil)
	if err == nil || resp == nil || resp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 when IP not allowed, got err=%v resp=%v", err, resp)
	}
	payload = map[string]any{}
	_ = json.NewDecoder(resp.Body).Decode(&payload)
	if payload["code"] != "IP_NOT_ALLOWED" {
		t.Fatalf("expected IP_NOT_ALLOWED code, got %v", payload)
	}

	// 3. Valid connect, second controller -> 409 ALREADY_CONNECTED
	utils.Config.Remote.AllowedIPs = []string{"127.0.0.1", "::1"}
	conn1 := dialRemoteWS(t, srv, "")
	defer conn1.Close()
	connEvt := readEnvelope(t, conn1)
	if connEvt.Kind != remote.KindEvent || connEvt.Event != remote.EventConnected {
		t.Fatalf("expected initial connected event, got %+v", connEvt)
	}

	_, resp, err = websocket.DefaultDialer.Dial(wsURL(srv, "/ws/remote"), nil)
	if err == nil || resp == nil || resp.StatusCode != http.StatusConflict {
		t.Fatalf("expected 409 ALREADY_CONNECTED, got err=%v resp=%v", err, resp)
	}
	payload = map[string]any{}
	_ = json.NewDecoder(resp.Body).Decode(&payload)
	if payload["code"] != "ALREADY_CONNECTED" {
		t.Fatalf("expected ALREADY_CONNECTED code, got %v", payload)
	}
}

func TestEventsDisabledMode(t *testing.T) {
	srv, cleanup := setupTestRemoteEnv(t, "pass")
	defer cleanup()

	conn := dialRemoteWS(t, srv, "?events=false")
	defer conn.Close()

	// Should receive response directly with NO initial connected event
	if err := conn.WriteJSON(map[string]any{
		"version":    "1.0",
		"kind":       "request",
		"request_id": "req-desc",
		"type":       "action",
		"action":     "describe",
	}); err != nil {
		t.Fatal(err)
	}
	env := readEnvelope(t, conn)
	if env.Kind != remote.KindResponse || env.RequestID != "req-desc" || env.Code != remote.CodeOK {
		t.Fatalf("expected immediate describe response with events=false, got %+v", env)
	}
}

func TestEndToEndStartTestCommitBeforeEmitAndCheckData(t *testing.T) {
	srv, cleanup := setupTestRemoteEnv(t, "pass")
	defer cleanup()

	conn := dialRemoteWS(t, srv, "")
	defer conn.Close()
	_ = readEnvelope(t, conn) // connected

	// SET parameters
	_ = conn.WriteJSON(map[string]any{
		"version":    "1.0",
		"kind":       "request",
		"request_id": "r1",
		"type":       "set",
		"params": map[string]any{
			"configuration": "CfgRx",
			"test_type":     "Gain",
			"test_category": "High",
			"remark":        "CORE test pass",
		},
	})
	resp, _ := waitForResponse(t, conn, "r1")
	if !*resp.OK || resp.Code != remote.CodeOK {
		t.Fatalf("SET failed: %+v", resp)
	}

	// Verify UI snapshot shows staged state
	ui := coreRemote.GetUIState()
	if !ui.Connected || ui.Phase != "STAGED" || ui.StagedParams.Configuration != "CfgRx" {
		t.Fatalf("unexpected UI staged state: %+v", ui)
	}

	// Start test
	_ = conn.WriteJSON(map[string]any{
		"version":    "1.0",
		"kind":       "request",
		"request_id": "r2",
		"type":       "action",
		"action":     "start_test",
	})
	resp, _ = waitForResponse(t, conn, "r2")
	if !*resp.OK {
		t.Fatalf("start_test failed: %+v", resp)
	}

	// Collect events until results_ready arrives
	var gotResultsReady bool
	for !gotResultsReady {
		env := readEnvelope(t, conn)
		if env.Kind == remote.KindEvent && env.Event == remote.EventResultsReady {
			gotResultsReady = true
		}
	}

	// Verify commit-before-emit: immediately after results_ready, check_data and SET are race-free!
	_ = conn.WriteJSON(map[string]any{
		"version":    "1.0",
		"kind":       "request",
		"request_id": "r3",
		"type":       "action",
		"action":     "check_data",
	})
	resp, _ = waitForResponse(t, conn, "r3")
	if !*resp.OK || resp.Code != remote.CodeOK {
		t.Fatalf("expected immediate check_data OK after results_ready, got %+v", resp)
	}
	if IsLockedByRemote() {
		t.Fatal("GlobalLock should already be unlocked before results_ready is emitted")
	}

	// SET should transition COMPLETED -> IDLE cleanly
	_ = conn.WriteJSON(map[string]any{
		"version":    "1.0",
		"kind":       "request",
		"request_id": "r4",
		"type":       "set",
		"params":     map[string]any{"remark": "Next pass"},
	})
	resp, _ = waitForResponse(t, conn, "r4")
	if !*resp.OK {
		t.Fatalf("SET after completion failed: %+v", resp)
	}
}

func TestMutualExclusionAndLocal409Conflict(t *testing.T) {
	srv, cleanup := setupTestRemoteEnv(t, "wait_abort")
	defer cleanup()

	// 1. Local operation running -> CORE start_test gets BUSY, but describe still succeeds!
	if !TryLockLocalOperation("local-test") {
		t.Fatal("failed acquiring local lock")
	}
	conn := dialRemoteWS(t, srv, "")
	defer conn.Close()
	_ = readEnvelope(t, conn) // connected

	// describe while local_busy: true
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "d1", "type": "action", "action": "describe",
	})
	resp, _ := waitForResponse(t, conn, "d1")
	if !*resp.OK {
		t.Fatalf("describe must succeed when local_busy is true, got %+v", resp)
	}

	// start_test while local lock held -> BUSY
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "s1", "type": "action", "action": "start_test",
		"args": map[string]any{"configuration": "CfgTx", "test_type": "Harmonics"},
	})
	resp, _ = waitForResponse(t, conn, "s1")
	if *resp.OK || resp.Code != remote.CodeBusy {
		t.Fatalf("expected BUSY when local operation active, got %+v", resp)
	}

	// stop_test cannot abort a local operation -> INVALID_STATE
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "st1", "type": "action", "action": "stop_test",
	})
	resp, _ = waitForResponse(t, conn, "st1")
	if *resp.OK || resp.Code != remote.CodeInvalidState {
		t.Fatalf("expected INVALID_STATE on stop_test during local run, got %+v", resp)
	}
	UnlockOperation()

	// 2. Remote operation RUNNING -> Local HTTP hardware actions return 409 Conflict
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "s2", "type": "action", "action": "start_test",
		"args": map[string]any{"configuration": "CfgTx", "test_type": "Harmonics"},
	})
	resp, _ = waitForResponse(t, conn, "s2")
	if !*resp.OK {
		t.Fatalf("start_test failed: %+v", resp)
	}

	httpRes, err := http.Post(srv.URL+"/setTSMRoute", "application/json", bytes.NewBufferString(`{"TSMSelected":"TSM1","Mnemonic":"P1"}`))
	if err != nil {
		t.Fatal(err)
	}
	httpRes.Body.Close()
	if httpRes.StatusCode != http.StatusConflict {
		t.Fatalf("expected 409 Conflict on /setTSMRoute while remote running, got %d", httpRes.StatusCode)
	}

	// check_data while RUNNING -> IN_PROGRESS
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "cd1", "type": "action", "action": "check_data",
	})
	resp, _ = waitForResponse(t, conn, "cd1")
	if *resp.OK || resp.Code != remote.CodeInProgress {
		t.Fatalf("expected IN_PROGRESS on check_data while running, got %+v", resp)
	}

	// Non-blocking stop_test -> PROCESSING immediately -> test_failed event
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "st2", "type": "action", "action": "stop_test",
	})
	resp, _ = waitForResponse(t, conn, "st2")
	if !*resp.OK {
		t.Fatalf("stop_test failed: %+v", resp)
	}
	var gotFailed bool
	for !gotFailed {
		ev := readEnvelope(t, conn)
		if ev.Kind == remote.KindEvent && ev.Event == remote.EventTestFailed {
			gotFailed = true
		}
	}
}

func TestDisconnectGraceReconnectAndExpiry(t *testing.T) {
	srv, cleanup := setupTestRemoteEnv(t, "wait_abort")
	defer cleanup()
	utils.Config.Remote.DisconnectGraceSec = 1

	conn := dialRemoteWS(t, srv, "")
	_ = readEnvelope(t, conn) // connected

	// Start long test
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "g1", "type": "action", "action": "start_test",
		"args": map[string]any{"configuration": "CfgTx", "test_type": "Harmonics"},
	})
	resp, _ := waitForResponse(t, conn, "g1")
	if !*resp.OK {
		t.Fatalf("start_test failed: %+v", resp)
	}

	// Drop connection unexpectedly -> grace countdown starts
	_ = conn.Close()
	time.Sleep(150 * time.Millisecond)

	// Reconnect within grace window -> should cancel grace timer cleanly
	conn2 := dialRemoteWS(t, srv, "")
	defer conn2.Close()
	connEvt := readEnvelope(t, conn2)
	if connEvt.Event != remote.EventConnected {
		t.Fatalf("expected connected event on reconnect, got %+v", connEvt)
	}
	if ui := coreRemote.GetUIState(); ui.GraceRemainingSec != 0 || ui.State != remote.StateRUNNING {
		t.Fatalf("expected grace cancelled and still RUNNING after reconnect, got %+v", ui)
	}

	// Now drop again and wait > DisconnectGraceSec -> auto-aborts
	_ = conn2.Close()
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if !IsLockedByRemote() && coreRemote.GetUIState().State == remote.StateFAILED {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatalf("expected auto-abort after grace expiry, state=%+v locked=%v", coreRemote.GetUIState(), IsLockedByRemote())
}

func TestHardwareAndUplinkActions(t *testing.T) {
	srv, cleanup := setupTestRemoteEnv(t, "pass")
	defer cleanup()

	conn := dialRemoteWS(t, srv, "?events=false")
	defer conn.Close()

	// route_tsm
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "h1", "type": "action", "action": "route_tsm",
		"args": map[string]any{"tsm": "TSM1", "tsm_path": "PathA"},
	})
	resp, _ := waitForResponse(t, conn, "h1")
	if !*resp.OK || resp.Code != remote.CodeOK {
		t.Fatalf("route_tsm failed: %+v", resp)
	}

	// spectrum_dump
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "h2", "type": "action", "action": "spectrum_dump",
		"args": map[string]any{"sa": "SA1"},
	})
	resp, _ = waitForResponse(t, conn, "h2")
	if !*resp.OK || !strings.Contains(string(resp.Data), "QUJD") {
		t.Fatalf("spectrum_dump failed: %+v", resp)
	}

	// screenshot
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "h3", "type": "action", "action": "screenshot",
		"args": map[string]any{"vsa": "VSA1", "profile": "Magnitude"},
	})
	resp, _ = waitForResponse(t, conn, "h3")
	if !*resp.OK || !strings.Contains(string(resp.Data), "WFla") {
		t.Fatalf("screenshot failed: %+v", resp)
	}

	// rf_uplink rejects non-uplink config
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "h4", "type": "action", "action": "rf_uplink",
		"args": map[string]any{"configuration": "CfgTx"},
	})
	resp, _ = waitForResponse(t, conn, "h4")
	if *resp.OK || resp.Code != remote.CodeInvalidParam {
		t.Fatalf("expected INVALID_PARAM for non-uplink config, got %+v", resp)
	}

	// rf_uplink succeeds for CfgRx with Fast-Doppler category
	_ = conn.WriteJSON(map[string]any{
		"version": "1.0", "kind": "request", "request_id": "h5", "type": "action", "action": "rf_uplink",
		"args": map[string]any{"configuration": "CfgRx", "doppler": true, "fast_uplink": true, "power": -65.0},
	})
	resp, _ = waitForResponse(t, conn, "h5")
	if !*resp.OK || !strings.Contains(string(resp.Data), "Fast-Doppler") {
		t.Fatalf("expected rf_uplink Fast-Doppler, got %+v", resp)
	}
}
